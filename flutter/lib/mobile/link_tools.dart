import 'dart:convert';
import 'package:flutter/foundation.dart';

enum NetworkKind {
  wifi('Wi-Fi'),
  mobile('移动数据'),
  vpn('VPN'),
  wired('有线'),
  unknown('未知网络'),
  mixed('网络切换');

  const NetworkKind(this.label);
  final String label;
  static NetworkKind parse(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => unknown);
}

const mib = 1024 * 1024;

String volume(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < mib) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  if (bytes < 1024 * mib) return '${(bytes / mib).toStringAsFixed(1)} MiB';
  return '${(bytes / (1024 * mib)).toStringAsFixed(2)} GiB';
}

class UsageBook {
  final _days = <String, int>{};
  int limit = 0;
  bool auto = false;
  String notified = '';

  UsageBook();
  static String _day(DateTime time) =>
      time.toLocal().toIso8601String().substring(0, 10);
  static String month(DateTime time) => _day(time).substring(0, 7);
  int today(DateTime now) => _days[_day(now)] ?? 0;
  int total(DateTime now) {
    final prefix = month(now);
    return _days.entries
        .where((e) => e.key.startsWith(prefix))
        .fold<int>(0, (n, e) => n + e.value);
  }

  List<MapEntry<String, int>> get days =>
      _days.entries.toList()..sort((a, b) => b.key.compareTo(a.key));

  void add(DateTime time, int bytes) {
    if (bytes <= 0) return;
    _days[_day(time)] = today(time) + bytes;
    if (_days.length > 62) _days.remove(days.last.key);
  }

  bool reached(DateTime time) => limit > 0 && total(time) >= limit * mib;
  String deadline(DateTime now) => auto && reached(now)
      ? DateTime(now.year, now.month + 1).millisecondsSinceEpoch.toString()
      : '';
  bool warn(DateTime now) {
    if (!reached(now) || notified == month(now)) return false;
    notified = month(now);
    return true;
  }

  String encode() => jsonEncode(
      {'days': _days, 'limit': limit, 'auto': auto, 'notified': notified});
  static UsageBook decode(String raw) {
    if (raw.isEmpty) return UsageBook();
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final b = UsageBook()
        ..limit = (j['limit'] as int).clamp(0, 1000000)
        ..auto = j['auto'] == true
        ..notified = j['notified'] as String;
      for (final e in (j['days'] as Map<String, dynamic>).entries.take(62)) {
        if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(e.key) &&
            e.value is int &&
            e.value >= 0) {
          b._days[e.key] = e.value;
        }
      }
      return b;
    } catch (_) {
      debugPrint('XNRemote: invalid traffic summary');
      return UsageBook();
    }
  }
}

enum Rescue { none, refresh, suggest }

class VideoWatch {
  int? _waiting, _lastAction;
  int _silence = 0;
  bool _tried = false, _suggested = false;

  void input(int ms) => _waiting ??= ms;

  Rescue tick(int ms,
      {required bool first,
      required bool video,
      required int bytes,
      bool foreground = true}) {
    if (video) {
      _waiting = null;
      _tried = _suggested = false;
    }
    _silence = bytes > 0 ? ms : _silence;
    if (!first || ms - _silence >= 6000) _waiting ??= first ? _silence : ms;
    if (!foreground || _waiting == null || video) return Rescue.none;
    final waited = ms - _waiting!;
    if (!_tried &&
        waited >= 6000 &&
        (_lastAction == null || ms - _lastAction! >= 15000)) {
      _lastAction = ms;
      _tried = true;
      return Rescue.refresh;
    }
    if (_tried && !_suggested && ms - _lastAction! >= 6000) {
      _suggested = true;
      return Rescue.suggest;
    }
    return Rescue.none;
  }
}

typedef LinkPoint = ({int? delay, int? fps});

class LiveMeter extends ChangeNotifier {
  final points = <LinkPoint>[];
  VideoWatch watch = VideoWatch();
  bool show = false, recover = false, saving = false;
  int bytes = 0;
  String speed = '—', notice = '';
  NetworkKind network = NetworkKind.unknown;
  void setPanel(bool value) {
    show = value;
    notifyListeners();
  }

  void sample(int? delay, int? fps, int received, String rate) {
    if (points.length == 30) points.removeAt(0);
    points.add((delay: delay, fps: fps));
    bytes += received;
    speed = rate;
    notifyListeners();
  }

  void reset() {
    points.clear();
    watch = VideoWatch();
    bytes = 0;
    speed = '—';
    notice = '';
    notifyListeners();
  }
}
