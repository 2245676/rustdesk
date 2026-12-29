import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _timeout = Duration(seconds: 5);

enum CheckState { ok, warning, failed, info }

List<String> diagnosticAdvice(List<NetworkCheck> rows) {
  final tips = <String>{};
  final wsOk = rows.any((r) => r.name.startsWith('ID ') &&
      r.name.endsWith('握手') && r.state == CheckState.ok);
  for (final row in rows) {
    final name = row.name;
    if (name == '代理已配置') {
      tips.add('使用代理时已跳过直连探测，请先确认代理能访问服务器。');
    } else if (name == 'ID UDP') {
      tips.add('普通 UDP 已禁用，传统打洞会受限。WebRTC 使用独立通道。');
    } else if (name.startsWith('ID UDP ·') && row.state != CheckState.ok) {
      tips.add(wsOk
          ? 'ID WebSocket 握手成功。UDP 未响应不代表中继不可用，也不能据此判定会话丢包。'
          : 'ID 服务器未回应 UDP 探测，请核对 NAT 测试支持、UDP 端口转发和防火墙。');
    } else if (row.state == CheckState.failed || row.state == CheckState.warning) {
      if (name.endsWith('DNS')) {
        tips.add('优先检查服务器域名和 DNS。解析失败时端口测试也可能失败。');
      } else if (name == '服务器公钥') {
        tips.add('公钥格式异常，请与服务器提供的公钥逐字核对，不要填写私钥。');
      } else if (name.contains(' TCP ·')) {
        tips.add('$name 不可达，请核对服务监听、TCP 端口映射和防火墙。');
      } else if (name.endsWith('握手')) {
        tips.add('$name 失败，请核对反向代理的 WebSocket 转发、路径与证书。');
      } else if (name == 'API') {
        tips.add('API 异常可能影响登录，远控连通性请另看 ID 和中继检测。');
      } else {
        tips.add('$name · ${row.detail}');
      }
    }
  }
  if (tips.isEmpty) tips.add('当前检查未定位到故障。若持续中继，请从设备菜单进入智能连接，检查强制中继及历史路径。');
  return tips.toList();
}

class NetworkCheck {
  const NetworkCheck(this.name, this.detail, this.state, [this.ms]);
  final String name;
  final String detail;
  final CheckState state;
  final int? ms;
  String get report =>
      ms == null ? '$name · $detail' : '$name · $detail ($ms ms)';
}

class DiagnosticConfig {
  const DiagnosticConfig({
    required this.id,
    required this.relay,
    required this.api,
    required this.ws,
    required this.wsPort,
    required this.webrtc,
    required this.proxy,
    required this.registration,
    required this.sharing,
    required this.disableUdp,
    required this.key,
  });

  final String id, relay, api, wsPort, key;
  final bool ws, webrtc, proxy, sharing, disableUdp;
  final int registration;

  static Uri endpoint(String address, int defaultPort) {
    final raw = address.trim();
    final literal = InternetAddress.tryParse(raw);
    final uri = literal != null
        ? Uri(scheme: 'tcp', host: literal.address, port: defaultPort)
        : Uri.parse(raw.contains('://') ? raw : 'tcp://$raw');
    if (!['tcp', 'ws', 'wss'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasQuery ||
        (uri.scheme == 'tcp' && uri.path.isNotEmpty) ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      throw const FormatException();
    }
    if (uri.hasPort) return uri;
    return uri.replace(
        port: uri.scheme == 'tcp'
            ? defaultPort
            : (uri.scheme == 'wss' ? 443 : 80));
  }

  // Mirrors hbb_common/src/websocket.rs::check_ws for configured servers.
  Uri websocket(Uri server, {required bool isRelay}) {
    if (server.scheme != 'tcp') return server;
    if (InternetAddress.tryParse(server.host) != null) {
      if (server.port > 65533) throw const FormatException();
      return Uri(scheme: 'ws', host: server.host, port: server.port + 2);
    }
    final port = wsPort.isEmpty ? null : int.parse(wsPort);
    if (port != null && (port < 1 || port > 65535)) {
      throw const FormatException();
    }
    return Uri(
        scheme: api.startsWith('https') ? 'wss' : 'ws',
        host: server.host,
        port: port,
        path: isRelay ? '/ws/relay' : '/ws/id');
  }

  NetworkCheck _keyCheck() {
    if (key.isEmpty) {
      return const NetworkCheck('服务器公钥', '未自定义，按客户端默认设置连接', CheckState.info);
    }
    try {
      if (base64Decode(key).length == 32) {
        return const NetworkCheck('服务器公钥', '格式正常，未验证与服务端是否匹配', CheckState.info);
      }
    } on FormatException {
      return const NetworkCheck('服务器公钥', '编码无效，请核对公钥', CheckState.warning);
    }
    return const NetworkCheck('服务器公钥', '请核对公钥长度及复制内容', CheckState.warning);
  }

  Future<List<NetworkCheck>> run() async {
    final results = [
      if (!sharing)
        const NetworkCheck('本机被控服务', '未启动。主动控制其他设备无需开启屏幕共享。', CheckState.info)
      else
        NetworkCheck(
            '本机被控 · ID 注册',
            registration > 0
                ? '已就绪'
                : (registration == 0 ? '正在注册，请稍后重新检测' : '未就绪，请核对 ID 设置和服务状态'),
            registration > 0 ? CheckState.ok : CheckState.warning),
      NetworkCheck(
          '主动连接设置',
          'WebSocket ${ws ? "开启" : "关闭"} · WebRTC ${webrtc ? "开启" : "关闭"}',
          CheckState.info),
      _keyCheck(),
    ];
    if (proxy) {
      results.add(const NetworkCheck(
          '代理已配置', '已跳过直连探测，避免绕过代理。请检查代理服务。', CheckState.info));
      return results;
    }
    final jobs = <Future<NetworkCheck>>[];
    void checkServer(String label, String raw, int port, bool isRelay) {
      if (raw.trim().isEmpty) {
        results.add(NetworkCheck(label,
            isRelay ? '自动分配，未探测指定中继' : '使用默认服务器，未探测指定 ID 地址', CheckState.info));
        return;
      }
      try {
        final server = endpoint(raw, port);
        if (InternetAddress.tryParse(server.host) == null) {
          jobs.add(_probe('$label DNS', () async {
            if ((await InternetAddress.lookup(server.host)).isEmpty) {
              throw const SocketException('DNS');
            }
            return '解析成功';
          }, '无法解析，请检查域名和 DNS'));
        }
        if (server.scheme == 'tcp') {
          jobs.add(_probe('$label TCP · ${server.port}', () async {
            final socket = await Socket.connect(server.host, server.port,
                timeout: _timeout);
            socket.destroy();
            return '端口可达';
          }, ws ? '普通端口不可达，WebSocket 使用独立通道' : '检查端口、服务或防火墙',
              failure: ws ? CheckState.info : CheckState.failed));
          if (!isRelay && disableUdp) {
            results.add(
                const NetworkCheck('ID UDP', '设置中已禁用，跳过探测', CheckState.info));
          } else if (!isRelay) {
            jobs.add(_probe('ID UDP · ${server.port}', () => _udp(server),
                ws ? '未收到 NAT 响应，WebSocket 不依赖此端口' : '未收到 NAT 响应，可能受限或服务端不支持',
                failure: ws ? CheckState.info : CheckState.warning));
          }
        }
        if (ws || server.scheme != 'tcp') {
          final address = websocket(server, isRelay: isRelay);
          jobs.add(_probe('$label ${address.scheme.toUpperCase()} 握手',
              () => _http(address), '检查 WebSocket 端口和反向代理路径'));
        }
      } on FormatException {
        results.add(NetworkCheck(label, '地址或端口格式错误，请检查设置', CheckState.failed));
      }
    }

    checkServer('ID', id, 21116, false);
    checkServer('中继', relay, 21117, true);
    if (api.isNotEmpty) {
      jobs.add(_probe('API · HTTP(S)', () {
        final url = Uri.parse(api);
        if (!['https', 'http'].contains(url.scheme) ||
            url.host.isEmpty ||
            url.userInfo.isNotEmpty ||
            url.hasQuery ||
            url.hasFragment ||
            url.port < 1 ||
            url.port > 65535) throw const FormatException();
        return _http(url);
      }, '检查 API 地址和服务状态', failure: CheckState.warning));
    } else {
      results.add(const NetworkCheck('API', '未指定地址，跳过独立检测', CheckState.info));
    }
    results.addAll(await Future.wait(jobs));
    return results;
  }
}

Future<NetworkCheck> _probe(
    String label, Future<String> Function() run, String tip,
    {CheckState failure = CheckState.failed}) async {
  final watch = Stopwatch()..start();
  try {
    final detail = await run().timeout(_timeout);
    return NetworkCheck(
        label, detail, CheckState.ok, watch.elapsedMilliseconds);
  } on TimeoutException {
    return NetworkCheck(label, '超时，$tip', failure);
  } on TlsException {
    return NetworkCheck(label, 'TLS 握手失败，请核对证书、域名和设备时间', failure);
  } on FormatException {
    return NetworkCheck(label, '地址或端口格式错误', failure);
  } on Exception {
    return NetworkCheck(label, tip, failure);
  }
}

Future<String> _http(Uri uri) async {
  final client = HttpClient()..connectionTimeout = _timeout;
  try {
    if (uri.scheme == 'ws' || uri.scheme == 'wss') {
      final socket =
          await WebSocket.connect(uri.toString(), customClient: client)
              .timeout(_timeout);
      socket.listen(null, onError: (Object _) => socket.close());
      // The peer's close response is not part of the opening handshake.
      unawaited(socket.close().then<void>((_) {}, onError: (Object _) {
        client.close(force: true);
      }));
      return '握手成功';
    }
    final request = await client.headUrl(uri).timeout(_timeout);
    request.followRedirects = false;
    final response = await request.close().timeout(_timeout);
    if (response.statusCode >= 500) throw const HttpException('Server error');
    return '收到 HTTP ${response.statusCode}，仅验证服务可达';
  } finally {
    client.close(force: true);
  }
}

Future<String> probeSessionUdp(String address, bool Function() active) async {
  final server = DiagnosticConfig.endpoint(address, 21116);
  if (server.scheme != 'tcp') return '当前服务器未指定原生 UDP 端口';
  final host =
      (await InternetAddress.lookup(server.host).timeout(_timeout)).first;
  var missed = 0;
  for (var i = 0; i < 5; i++) {
    if (!active()) return '已取消';
    try {
      await _udp(server, resolved: host, timeout: const Duration(milliseconds: 1200));
    } on TimeoutException {
      missed++;
    }
    if (i < 4) await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  return 'ID 服务器 UDP 未响应 $missed/5（${missed * 20}%）';
}

Future<String> _udp(Uri server,
    {InternetAddress? resolved, Duration timeout = _timeout}) async {
  final host = resolved ??
      (await InternetAddress.lookup(server.host).timeout(_timeout)).first;
  final socket = await RawDatagramSocket.bind(
      host.type == InternetAddressType.IPv6
          ? InternetAddress.anyIPv6
          : InternetAddress.anyIPv4,
      0);
  try {
    // RendezvousMessage.test_nat_request (field 20), empty TestNatRequest.
    socket.send(const [0xa2, 0x01, 0], host, server.port);
    await socket.firstWhere((event) {
      if (event != RawSocketEvent.read) return false;
      final reply = socket.receive();
      if (reply == null || reply.address != host || reply.port != server.port) {
        return false;
      }
      final data = reply.data;
      // TestNatResponse (field 21) begins with its observed port (field 1).
      if (data.length < 5 || data[0] != 0xaa || data[1] != 1) return false;
      final start = data[2] < 128 ? 3 : 4;
      final length = start == 3 ? data[2] : (data[2] & 127) + (data[3] << 7);
      return length >= 2 &&
          length == data.length - start &&
          data[start] == 8 &&
          data[start + 1] != 0;
    }).timeout(timeout);
    return '收到 NAT 响应，不代表已与对端直连';
  } finally {
    socket.close();
  }
}
