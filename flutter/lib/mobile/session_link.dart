import 'package:flutter/foundation.dart';
import 'adaptive_resolution.dart';

class SessionLink {
  final precision = ValueNotifier(false);
  final resolution = AdaptiveResolution();
  int? latencyFps;
  VoidCallback? onProfile;

  void updateProfile(Map<String, dynamic> event) {
    if (event['speed']?.toString().isEmpty != false) return;
    latencyFps = int.tryParse(event['latency_fps'] ?? '');
    if (resolution.enabled || resolution.active) onProfile?.call();
  }
  final _clock = Stopwatch()..start();
  int? channelMs, loginMs, frameMs;
  int attempts = 1;
  final _samples = <int>[];
  int? _lastSampleMs;

  void reconnect() {
    latencyFps = null;
    resolution.reset();
    attempts++;
    _clock.reset();
    channelMs = loginMs = frameMs = _lastSampleMs = null;
    _samples.clear();
  }

  void channelReady() => channelMs ??= _clock.elapsedMilliseconds;
  void loggedIn() => loginMs ??= _clock.elapsedMilliseconds;
  void firstImage() {
    if (loginMs != null) frameMs ??= _clock.elapsedMilliseconds;
  }

  Duration retryDelay(int seconds, String title, String text) {
    if (frameMs != null &&
        seconds == 1 &&
        title == 'Connection Error' &&
        text != 'Remote desktop is offline') {
      return const Duration(milliseconds: 250);
    }
    return Duration(seconds: seconds);
  }

  void sample(String? value) {
    final ms = int.tryParse(value ?? '');
    if (ms == null || ms <= 0) return;
    if (stale) _samples.clear();
    if (_samples.length == 20) _samples.removeAt(0);
    _samples.add(ms);
    _lastSampleMs = _clock.elapsedMilliseconds;
  }

  bool get stale =>
      _lastSampleMs == null ||
      _clock.elapsedMilliseconds - _lastSampleMs! > 5000;

  int? get delay => stale ? null : _samples.last;
  int? get jitter {
    if (stale || _samples.length < 2) return null;
    var sum = 0;
    for (var i = 1; i < _samples.length; i++) {
      sum += (_samples[i] - _samples[i - 1]).abs();
    }
    return (sum / (_samples.length - 1)).round();
  }
}
