import 'dart:io';
import 'package:flutter_hbb/mobile/network_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

DiagnosticConfig config(
        {String id = '',
        String api = 'https://example.invalid',
        bool proxy = false,
        String relay = '',
        String wsPort = ''}) =>
    DiagnosticConfig(
        id: id,
        relay: relay,
        api: api,
        ws: false,
        wsPort: wsPort,
        webrtc: false,
        registration: 1,
        key: 'private-test-value',
        proxy: proxy);

void main() {
  test('matches configured domain and numeric WebSocket routes', () {
    final c = config(wsPort: '8443');
    expect(
        c
            .websocket(
                DiagnosticConfig.endpoint('example.invalid:30000', 21116),
                isRelay: false)
            .toString(),
        'wss://example.invalid:8443/ws/id');
    expect(
        c
            .websocket(DiagnosticConfig.endpoint('[::1]:30001', 21117),
                isRelay: true)
            .toString(),
        'ws://[::1]:30003');
    expect(DiagnosticConfig.endpoint('example.invalid', 21116).port, 21116);
    expect(() => DiagnosticConfig.endpoint('invalid:99999', 21116),
        throwsFormatException);
  });

  test('skips direct probes with proxy and redacts configuration', () async {
    final rows = await config(id: 'private-host', proxy: true).run();
    expect(rows.last.name, '代理已配置');
    expect(rows.map((e) => e.report).join(), isNot(contains('private')));
    expect(rows.any((e) => e.ms != null), isFalse);
  });

  test('probes real loopback TCP, UDP NAT, WebSocket and HTTP endpoints',
      () async {
    final local = InternetAddress.loopbackIPv4;
    final server = await HttpServer.bind(local, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen(null, onDone: () => ws.close());
      } else {
        await req.response.close();
      }
    });
    final udp = await RawDatagramSocket.bind(local, server.port);
    addTearDown(udp.close);
    udp.listen((e) {
      if (e != RawSocketEvent.read) return;
      final packet = udp.receive()!;
      expect(packet.data, [0xa2, 1, 0]);
      udp.send([0xaa, 1, 2, 8, 42], packet.address, packet.port);
    });
    final host = '127.0.0.1:${server.port}';
    final rows =
        await config(id: host, api: 'http://$host', relay: 'ws://$host').run();
    final successful = rows.where((e) => e.ms != null).map((e) => e.name);
    expect(
        successful,
        containsAll([
          'ID TCP · ${server.port}',
          'ID UDP · ${server.port}',
          '中继 WS',
          'API · HTTP(S)'
        ]));
  });
}
