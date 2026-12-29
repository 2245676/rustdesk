import 'dart:convert';

import '../utils/download_paths.dart';

List<String> storedLines(String raw, int capacity, int maxLength) {
  if (raw.isEmpty) return [];
  try {
    final items = jsonDecode(raw);
    if (items is List) {
      return items
          .whereType<String>()
          .where((s) => s.trim().isNotEmpty && s.length <= maxLength)
          .toSet()
          .take(capacity)
          .toList();
    }
  } on FormatException {
    return [];
  }
  return [];
}

bool addRecent(List<String> items, String text, int max) {
  if (text.trim().isEmpty || text.length > 4096 || text.contains('\x00')) {
    return false;
  }
  items.remove(text);
  items.insert(0, text);
  if (items.length > max) items.removeRange(max, items.length);
  return true;
}

class SessionClips {
  final recent = <String>[];
}

bool shareNameAllowed(String name, {required bool windows}) {
  if (!DownloadPaths.validName(name, windows: windows) ||
      name.trim().isEmpty ||
      name.contains(RegExp(r'[\\\x00-\x1f]')) ||
      utf8.encode(name).length > 255) return false;
  if (windows &&
      RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
              caseSensitive: false)
          .hasMatch(name)) {
    return false;
  }
  return true;
}

class TransferReceipt {
  const TransferReceipt(
      this.name, this.incoming, this.size, this.time, this.result);
  final String name, result;
  final int size;
  final DateTime time;
  final bool incoming;

  static const labels = {
    'ok': '完成',
    'error': '失败',
    'cancel': '已取消',
    'skipped': '已跳过',
    'left': '会话结束时未完成'
  };

  Map<String, dynamic> toJson() => {
        'name': name,
        'incoming': incoming,
        'size': size,
        'time': time.millisecondsSinceEpoch,
        'result': result
      };

  static List<TransferReceipt> load(String raw) {
    if (raw.isEmpty) return [];
    final list = <TransferReceipt>[];
    try {
      final data = jsonDecode(raw);
      if (data is! List) return [];
      for (final row in data) {
        if (list.length == 100) break;
        if (row is! Map ||
            row['name'] is! String ||
            row['incoming'] is! bool ||
            row['time'] is! int ||
            row['size'] is! int ||
            !labels.containsKey(row['result'])) continue;
        if (row['size'] < 0 ||
            row['time'] < 0 ||
            row['time'] > 8640000000000000) continue;
        list.add(TransferReceipt(row['name'], row['incoming'], row['size'],
            DateTime.fromMillisecondsSinceEpoch(row['time']), row['result']));
      }
    } on FormatException {
      return [];
    }
    return list;
  }
}

String receiptName(String path) => path.split(RegExp(r'[/\\]')).last;
