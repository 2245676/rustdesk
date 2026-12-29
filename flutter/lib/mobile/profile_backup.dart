import 'dart:convert';

import 'connection_insights.dart';
import 'widgets/floating_keys.dart';

class SettingsProfile {
  SettingsProfile._(this.data);
  final Map<String, dynamic> data;
  static const globalFlags = [
    'xn-custom-show-chat',
    'xn-custom-hide-keyboard-task-bar',
    'xn-custom-hide-keyboard-toolbar',
    'xn-custom-shortcuts-two-rows'
  ];
  static const peerFlags = ['xn-scene', 'xn-before-auto', 'xn-low-latency'];
  static const keys = [
    'format',
    'shortcuts',
    'floating',
    ...globalFlags,
    ...peerFlags
  ];

  static void _check(bool ok) {
    if (!ok) throw const FormatException('Invalid XNRemote profile');
  }

  factory SettingsProfile.parse(String raw) {
    try {
      _check(utf8.encode(raw).length <= 512 * 1024);
      final data = jsonDecode(raw) as Map<String, dynamic>;
      _check(data['format'] == 'xnremote-profile-1' &&
          data.length == keys.length &&
          keys.every(data.containsKey));
      for (final key in globalFlags) {
        _check(['', 'Y', 'N'].contains(data[key]));
      }
      _check(['', 'Y', 'N'].contains(data['xn-low-latency']));
      for (final key in ['xn-scene', 'xn-before-auto']) {
        final value = data[key] as String;
        _check(value.isEmpty || SmartScene.parse(value) != null);
      }
      final shortcuts = data['shortcuts'] as List;
      _check(shortcuts.length <= 500);
      for (final item in shortcuts) {
        _check(item is Map &&
            item.length == 5 &&
            item['visible'] is bool &&
            ['key', 'combination', 'macro', 'text'].contains(item['type']) &&
            item['icon'] is String &&
            item['name'] is String &&
            item['name'].isNotEmpty &&
            item['value'] is String &&
            item['value'].isNotEmpty);
      }
      final floating = data['floating'] as Map;
      _check(floating.length == 3 &&
          floating['enabled'] is bool &&
          [0, 1, 2].contains(floating['slot']) &&
          floating['slot'] is int);
      for (final entry in (floating['layouts'] as Map).entries) {
        _check(RegExp(r'^[0-2]-(portrait|landscape)$').hasMatch(entry.key));
        final buttons = entry.value as List;
        _check(buttons.length <= 64);
        for (final b in buttons) {
          _check(b is Map &&
              b.length == 7 &&
              RegExp(r'^[0-9a-f-]{36}$').hasMatch(b['ref']));
          final spec = FloatingKeySpec.fromJson(b as Map<String, dynamic>);
          _check(spec.toJson().entries.every((e) => b[e.key] == e.value));
        }
      }
      return SettingsProfile._(data);
    } catch (_) {
      throw const FormatException('备份格式、版本或内容无效，未写入设置');
    }
  }
  String get summary {
    final list = data['shortcuts'] as List;
    final sensitive =
        list.where((e) => ['text', 'macro'].contains(e['type'])).length;
    final scene = SmartScene.parse(data['xn-scene'])?.label ?? '原设置';
    final layouts = data['floating']['layouts'] as Map;
    return '全局快捷键 ${list.length} 个（文本或宏 $sensitive 个），悬浮布局 ${layouts.length} 组，场景 $scene。';
  }

  String encode() => jsonEncode(data);

  Future<void> restore(String layoutKey, String Function(String) read,
      Future<void> Function(String, String) write) async {
    final changes = <String, String>{
      'xn-custom-shortcuts-v2': jsonEncode(data['shortcuts']),
      layoutKey: jsonEncode(data['floating']),
      for (final k in [...globalFlags, ...peerFlags]) k: data[k],
    };
    final previous = {for (final k in changes.keys) k: read(k)};
    final applied = <String>[];
    try {
      for (final e in changes.entries) {
        if (previous[e.key] == e.value) continue;
        applied.add(e.key);
        await write(e.key, e.value);
        if (read(e.key) != e.value) throw StateError('Readback failed');
      }
    } catch (_) {
      var ok = true;
      for (final k in applied.reversed) {
        try {
          await write(k, previous[k]!);
          if (read(k) != previous[k]) ok = false;
        } catch (_) {
          ok = false;
        }
      }
      throw FormatException(ok ? '导入失败，已恢复原配置' : '恢复未完整完成，请核对配置');
    }
  }
}
