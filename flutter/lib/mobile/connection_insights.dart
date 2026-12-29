import 'dart:convert';

import 'package:uuid/uuid.dart';
import 'link_tools.dart';

enum SmartScene {
  office('办公', '文字清晰 · 24 FPS'),
  game('游戏', '操作响应 · 30 FPS'),
  video('视频', '动态画质 · 30 FPS'),
  weak('弱网', '降低负载 · 18 FPS'),
  saver('省流量', '节省带宽 · 12 FPS');

  const SmartScene(this.label, this.detail);
  final String label, detail;

  static SmartScene? parse(String value) {
    final parts = value.split(':');
    if (parts.length == 4 &&
        (!['h264', 'h265', '-'].contains(parts[2]) ||
            !['direct', 'relay', '-'].contains(parts[3]))) return null;
    final mode = parts.length == 4 && parts.first == 'auto' ? parts[1] : value;
    for (final s in values) {
      if (mode == s.name) return s;
    }
    return null;
  }
}

String restoreScene(String current, String previous) =>
    current.startsWith('auto:') &&
            SmartScene.values.any((s) => s.name == previous)
        ? previous
        : '';

List<String> routeAdvice(
        {required bool forced,
        required bool webSocket,
        required bool webRtc,
        required bool disableUdp,
        required LinkSummary summary,
        bool? direct}) =>
    [
      if (forced) '这台设备已开启强制中继，连接时会跳过直连尝试。智能优化不会更改此项。',
      if (!forced && webSocket && !webRtc)
        '已开启 WebSocket，但 WebRTC 关闭。请检查两端 WebRTC 设置和服务器支持。',
      if (disableUdp) '普通 UDP 已禁用，传统 UDP 打洞受限。',
      if (!forced &&
          (direct == false ||
              (summary.ready.length >= 2 && summary.directRate == 0)))
        '出现中继连接。可能与双方 NAT、代理或网络限制有关。可在网络诊断中心核对服务器端口。',
      if (summary.drops > 0) '记录到 ${summary.drops} 次连接中断，请结合网络切换时间和抖动检查链路。',
      if (summary.rows.length >= 2 && summary.ready.isEmpty)
        '尚无成功出画面记录。若非主动取消，请检查对端在线状态、服务器地址和公钥。'
    ];

class LinkSummary {
  LinkSummary(this.rows);
  final List<LinkRecord> rows;
  late final ready = rows.where((r) => r.connected).toList();
  int get drops => ready.where((r) => r.interrupted).length;
  int? get directRate => ready.isEmpty
      ? null
      : (100 * ready.where((r) => r.direct!).length / ready.length).round();
  int? get delay => mean(ready.map((r) => r.delay).whereType<int>());
  int? get fps => mean(ready.map((r) => r.fps).whereType<int>());
  int? get jitter => mean(ready.map((r) => r.jitter).whereType<int>());
  int? get first => mean(ready.map((r) => r.frame!));
  String get report => [
        'XNRemote · ${rows.length} 次尝试 · ${ready.length} 次出画面',
        '直连 ${directRate ?? "—"}% · 中断 $drops 次 · 首帧 ${first ?? "—"} ms',
        '会话均值 · 延迟 ${delay ?? "—"} ms · 抖动 ${jitter ?? "—"} ms · ${fps ?? "—"} FPS',
        for (final row in rows) '${row.label} · ${row.description}'
      ].join('\n');
}

String deviceKey(String server, String id) => const Uuid().v5(
    Uuid.NAMESPACE_URL, base64Encode(utf8.encode(jsonEncode([server, id]))));

int? mean(Iterable<int> numbers) {
  var count = 0, total = 0;
  for (final n in numbers) {
    count++;
    total += n;
  }
  return count == 0 ? null : (total / count).round();
}

class LinkRecord {
  LinkRecord(
      {required this.device,
      this.network = NetworkKind.unknown,
      this.received,
      this.quotaLimited = false,
      required this.at,
      required this.seconds,
      required this.direct,
      required this.transport,
      required this.frame,
      required this.delay,
      required this.jitter,
      required this.fps,
      required this.codec,
      required this.scene,
      required this.quality,
      required this.interrupted,
      required this.samples});
  final String device, transport, codec, quality;
  final NetworkKind network;
  final int? received;
  final bool quotaLimited;
  final DateTime at;
  final int seconds, samples;
  final int? delay, jitter, fps, frame;
  final bool? direct;
  final bool interrupted;
  final SmartScene? scene;

  bool get connected => frame != null && direct != null;
  String get route => !connected
      ? '未出画面'
      : direct!
          ? '直连'
          : '中继';
  String get qualityLabel =>
      scene?.label ??
      const {
        'balanced': '均衡',
        'best': '高画质',
        'low': '低画质',
        'custom': '自定义',
        'latency': '低延迟',
      }[quality] ??
      '默认';
  String get label => '设备 ${device.substring(0, 6).toUpperCase()}';
  String get description =>
      '${at.toLocal().toString().substring(0, 16)} · $seconds 秒 · $route'
      '\n${network.label} · 接收 ${received == null ? "—" : volume(received!)}'
      '${interrupted ? " · 中断" : ""}\n$transport · $codec · $qualityLabel · ${fps ?? "—"} FPS'
      '\n延迟 ${delay ?? "—"} ms · 抖动 ${jitter ?? "—"} ms · 首帧 ${frame ?? "—"} ms';

  Map<String, dynamic> toJson() => {
        'device': device,
        'network': network.name,
        'received': received,
        'quotaLimited': quotaLimited,
        'at': at.millisecondsSinceEpoch,
        'seconds': seconds,
        'direct': direct,
        'transport': transport,
        'frame': frame,
        'delay': delay,
        'jitter': jitter,
        'fps': fps,
        'codec': codec,
        'scene': scene?.name,
        'quality': quality,
        'interrupted': interrupted,
        'samples': samples,
      };

  static List<LinkRecord> decode(String raw) {
    if (raw.isEmpty) return [];
    final records = <LinkRecord>[];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return [];
      for (final row in list.take(100)) {
        if (row is! Map) continue;
        try {
          final key = row['device'];
          if (key is! String || !RegExp(r'^[0-9a-f-]{36}$').hasMatch(key)) {
            continue;
          }
          records.add(LinkRecord(
              device: key,
              network: NetworkKind.parse(row['network']),
              received: row['received'] as int?,
              quotaLimited: row['quotaLimited'] == true,
              at: DateTime.fromMillisecondsSinceEpoch(row['at']),
              seconds: row['seconds'],
              direct: row['direct'],
              transport: safeTransport(row['transport']),
              frame: row['frame'],
              delay: row['delay'],
              jitter: row['jitter'],
              fps: row['fps'],
              codec: safeCodec(row['codec']),
              scene: SmartScene.parse(row['scene'] ?? ''),
              quality: row['quality'],
              interrupted: row['interrupted'],
              samples: row['samples']));
        } catch (_) {
          // A damaged row must not prevent reading the other sessions.
          continue;
        }
      }
    } on FormatException {
      return [];
    }
    return records;
  }
}

String safeCodec(String? value) {
  final codec = value?.toUpperCase().replaceAll('.', '');
  return const ['H264', 'H265', 'VP8', 'VP9', 'AV1'].contains(codec)
      ? codec!
      : '—';
}

String safeTransport(String? value) => const [
      'WebRTC',
      'WebRTC/IPv6',
      'TCP',
      'UDP',
      'IPv6',
      'KCP',
      'WebSocket',
      'Relay'
    ].contains(value)
        ? value!
        : '—';

class LinkTrace {
  NetworkKind network = NetworkKind.unknown;
  int? received, lastFps;
  bool quotaLimited = false;
  LinkTrace(this.device, this.scene);
  final String device;
  SmartScene? scene;
  bool? direct;
  String transport = '—', codec = '—', quality = '';
  int _count = 0,
      _sum = 0,
      _previous = 0,
      _variation = 0,
      _frames = 0,
      _ticks = 0;
  bool interrupted = false;

  void rtt(int value) {
    if (_count > 0) _variation += (value - _previous).abs();
    _previous = value;
    _sum += value;
    _count++;
  }

  void video(String? format, String? frameMap, int display) {
    lastFps = null;
    if (format != null && format.isNotEmpty) codec = safeCodec(format);
    if (frameMap == null || frameMap.isEmpty) return;
    try {
      final fps = jsonDecode(frameMap);
      if (fps is! Map) return;
      final value = fps[display.toString()] ??
          (fps.length == 1 ? fps.values.first : null);
      if (value is int && value >= 0 && value <= 1000) {
        lastFps = value;
        _frames += value;
        _ticks++;
      }
    } on FormatException {
      return;
    }
  }

  LinkRecord finish(int elapsedMs, int? frameMs) => LinkRecord(
      device: device,
      network: network,
      received: received,
      quotaLimited: quotaLimited,
      at: DateTime.now(),
      seconds: elapsedMs ~/ 1000,
      direct: direct,
      transport: transport,
      frame: frameMs,
      delay: _count == 0 ? null : (_sum / _count).round(),
      jitter: _count < 2 ? null : (_variation / (_count - 1)).round(),
      fps: _ticks == 0 ? null : (_frames / _ticks).round(),
      codec: codec,
      scene: scene,
      quality: quality,
      interrupted: interrupted,
      samples: _count);
}

class Recommendation {
  Recommendation(this.mode, this.reason, {this.codec = '-', this.route = '-'});
  final SmartScene mode;
  final String reason, codec, route;
  String get value => 'auto:${mode.name}:$codec:$route';

  static Recommendation forPeer(List<LinkRecord> history, String device,
      {int? liveDelay, int? liveJitter, NetworkKind? network}) {
    final recent = history.where((r) => r.device == device &&
        r.network != NetworkKind.mixed && !r.quotaLimited &&
        (network == null || r.network == network)).take(12).toList();
    final valid = recent
        .where((r) =>
            r.connected && r.samples >= 3 && r.seconds >= 5 && r.delay != null)
        .toList();
    if ((liveDelay ?? 0) >= 220 ||
        (liveJitter ?? 0) >= 65 ||
        recent.take(3).where((r) => r.interrupted).length >= 2) {
      return Recommendation(SmartScene.weak, '检测到明显延迟、抖动或近期反复断线，建议先降低带宽需求。');
    }
    if (valid.isEmpty) {
      return Recommendation(SmartScene.office, '暂无足够样本，先以办公模式兼顾文字清晰度和流量。');
    }
    if ((mean(valid.take(3).map((r) => r.delay!)) ?? 0) >= 220 ||
        (mean(valid.take(3).map((r) => r.jitter).whereType<int>()) ?? 0) >=
            65) {
      return Recommendation(SmartScene.weak, '近期平均延迟或抖动较高，优先降低画面负载。');
    }
    final stable = valid.where((r) => !r.interrupted).toList();
    if (stable.isEmpty) {
      return Recommendation(SmartScene.weak, '近期连接均有中断，建议降低画面负载。');
    }
    int cost(LinkRecord r) => r.delay! + (r.jitter ?? 0) * 2 + r.frame! ~/ 50;
    stable.sort((a, b) => cost(a).compareTo(cost(b)));
    final best = stable.first;
    final codec = best.codec.toLowerCase();
    final mode = best.scene ??
        ((best.fps ?? 0) >= 26 && best.delay! < 100
            ? SmartScene.game
            : SmartScene.office);
    final similar = stable.where((r) => r.direct == best.direct).length;
    return Recommendation(mode,
        '参考最近 ${valid.length} 条有效记录，较稳定的组合为 ${best.route} · ${best.codec} · ${best.qualityLabel}，平均延迟 ${best.delay} ms。',
        codec: ['h264', 'h265'].contains(codec) ? codec : '-',
        route: similar >= 2 ? (best.direct! ? 'direct' : 'relay') : '-');
  }
}
