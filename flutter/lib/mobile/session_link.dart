import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'adaptive_resolution.dart';
import 'connection_insights.dart';
import 'collaboration.dart';
import 'link_tools.dart';

class SessionLink {
  SessionLink({this.peer = '', String device = '', this.setting = '', this.record})
      : trace = LinkTrace(device, SmartScene.parse(setting));

  final String peer;
  final clips = SessionClips();
  final meter = LiveMeter();
  void Function(int, Rescue)? onTick;
  VoidCallback? onFlush;
  void interaction() {
    if (meter.recover && frameMs != null) meter.watch.input(_clock.elapsedMilliseconds);
  }

  void networkChanged(NetworkKind kind) {
    if (_finished || kind == NetworkKind.unknown || meter.network == kind) return;
    meter.network = kind;
    trace.network = trace.network == NetworkKind.unknown ? kind : NetworkKind.mixed;
  }
  final void Function(LinkRecord)? record;
  LinkTrace trace;
  String setting;
  bool _finished = false;

  void finish() {
    if (_finished) return;
    _finished = true;
    onFlush?.call();
    record?.call(trace.finish(_clock.elapsedMilliseconds, frameMs));
  }

  final precision = ValueNotifier(false);
  final resolution = AdaptiveResolution();
  int? latencyFps;
  VoidCallback? onProfile;

  void updateProfile(Map<String, dynamic> event, {int display = 0}) {
    if (event['speed']?.toString().isEmpty != false) return;
    if (_finished) return;
    trace.video(event['codec_format'], event['fps'], display);
    final decoded = int.tryParse(event['decode_us']?.toString() ?? '');
    decodeUs = decoded != null && decoded > 0 ? decoded : null;
    final hardware = event['decode_hardware']?.toString();
    if (decodeUs != null && (hardware == 'true' || hardware == 'false')) {
      decoder = hardware == 'true' ? '硬件解码' : '软件解码';
      decodedSize = event['decode_size']?.toString() ?? '';
    }
    copyUs = _lastCopyUs;
    _lastCopyUs = null;
    prepareUs = _lastPrepareUs;
    _lastPrepareUs = null;
    imagesReady = _imageCount;
    _imageCount = 0;
    rasterUs = _lastRasterUs;
    _lastRasterUs = null;
    final received = int.tryParse(event['received_bytes'] ?? '');
    if (received != null && received >= 0) {
      final rescue = meter.recover && loginMs != null
          ? meter.watch.tick(_clock.elapsedMilliseconds,
              first: frameMs != null,
              video: frameMs != null && (trace.lastFps ?? 0) > 0,
              bytes: received,
              foreground: WidgetsBinding.instance.lifecycleState ==
                  AppLifecycleState.resumed)
          : Rescue.none;
      onTick?.call(received, rescue);
      meter.sample(delay, trace.lastFps, received, event['speed']);
      trace.received = meter.bytes;
    }
    latencyFps = int.tryParse(event['latency_fps'] ?? '');
    trace.scene = latencyFps == null ? null : SmartScene.parse(setting);
    if (meter.saving && latencyFps == 12) {
      trace.scene = SmartScene.saver;
      trace.quotaLimited = true;
    }
    if (latencyFps == null && trace.quality == 'latency') trace.quality = 'balanced';
    if (latencyFps != null && trace.scene == null) trace.quality = 'latency';
    if (resolution.enabled || resolution.active) onProfile?.call();
  }
  final _clock = Stopwatch()..start();
  int? channelMs, loginMs, frameMs;
  int? submittedMs, decodeUs, rasterUs, _lastRasterUs;
  int? prepareUs, _lastPrepareUs;
  int? copyUs, _lastCopyUs;
  String decoder = '—', decodedSize = '';
  int imagesReady = 0, _imageCount = 0;

  int get imageClock => _clock.elapsedMicroseconds;

  void imagePrepared(int attempt, int startedUs, {int? copyUs}) {
    if (_finished || attempt != attempts) return;
    _lastCopyUs = copyUs;
    _lastPrepareUs = imageClock - startedUs;
    _imageCount++;
  }

  void rasterSample(int us) {
    if (!_finished && us > 0 && frameMs != null) _lastRasterUs = us;
  }

  void imageSubmitted(int attempt) {
    if (!_finished && attempt == attempts && frameMs != null) {
      submittedMs ??= _clock.elapsedMilliseconds;
    }
  }

  String get decodeTime => _time(decodeUs);
  String get prepareTime => _time(prepareUs);
  String get copyTime => _time(copyUs);
  String get rasterTime => _time(rasterUs);
  int? get loginDuration {
    final start = channelMs, end = loginMs;
    return start == null || end == null || end < start ? null : end - start;
  }

  String _time(int? us) => us == null ? '—' : (us / 1000).toStringAsFixed(1);
  int attempts = 1;
  final _samples = <int>[];
  int? _lastSampleMs;

  void reconnect() {
    finish();
    submittedMs = decodeUs = rasterUs = _lastRasterUs = null;
    prepareUs = _lastPrepareUs = null;
    copyUs = _lastCopyUs = null;
    decoder = '—';
    decodedSize = '';
    imagesReady = _imageCount = 0;
    meter.reset();
    trace = LinkTrace(trace.device, SmartScene.parse(setting))..network = meter.network;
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
