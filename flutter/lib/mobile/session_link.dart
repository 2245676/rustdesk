import 'package:flutter/foundation.dart';
import 'adaptive_resolution.dart';
import 'connection_insights.dart';

class SessionLink {
  SessionLink({this.peer = '', String device = '', this.setting = '', this.record})
      : trace = LinkTrace(device, SmartScene.parse(setting));

  final String peer;
  final void Function(LinkRecord)? record;
  LinkTrace trace;
  String setting;
  bool _finished = false;

  void finish() {
    if (_finished) return;
    _finished = true;
    record?.call(trace.finish(_clock.elapsedMilliseconds, frameMs));
  }

  final precision = ValueNotifier(false);
  final resolution = AdaptiveResolution();
  int? latencyFps;
  VoidCallback? onProfile;

  void updateProfile(Map<String, dynamic> event, {int display = 0}) {
    trace.video(event['codec_format'], event['fps'], display);
    if (event['speed']?.toString().isEmpty != false) return;
    latencyFps = int.tryParse(event['latency_fps'] ?? '');
    trace.scene = latencyFps == null ? null : SmartScene.parse(setting);
    if (latencyFps == null && trace.quality == 'latency') trace.quality = 'balanced';
    if (latencyFps != null && trace.scene == null) trace.quality = 'latency';
    if (resolution.enabled || resolution.active) onProfile?.call();
  }
  final _clock = Stopwatch()..start();
  int? channelMs, loginMs, frameMs;
  int attempts = 1;
  final _samples = <int>[];
  int? _lastSampleMs;

  void reconnect() {
    finish();
    trace = LinkTrace(trace.device, SmartScene.parse(setting));
    _finished = false;
    latencyFps = null;
    resolution.reset();
    attempts++;
    _clock.reset();
    channelMs = loginMs = frameMs = _lastSampleMs = null;
    _samples.clear();
  }

  void channelReady({bool? direct, String stream = ''}) {
    channelMs ??= _clock.elapsedMilliseconds;
    trace.direct = direct;
    trace.transport = safeTransport(stream);
  }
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
    trace.rtt(ms);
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
