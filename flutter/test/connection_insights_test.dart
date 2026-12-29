import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/mobile/connection_insights.dart';
import 'package:flutter_hbb/mobile/network_diagnostics.dart';
import 'package:flutter_hbb/mobile/session_link.dart';
import 'package:flutter_hbb/mobile/widgets/scene_panel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final device = deviceKey('example.test', '123456789');
  final other = deviceKey('other.test', '123456789');
  LinkRecord record(
      {bool direct = true,
      int delay = 50,
      bool drop = false,
      String? key,
      SmartScene? mode = SmartScene.video}) {
    final trace = LinkTrace(key ?? device, mode)
      ..direct = direct
      ..interrupted = drop
      ..rtt(delay)
      ..rtt(delay)
      ..rtt(delay)
      ..video('H.265', '{"0":28}', 0);
    return trace.finish(10000, 470);
  }

  test(
      'reports each attempt once and separates interrupted video from cancelled retries',
      () {
    final rows = <LinkRecord>[];
    final link = SessionLink(device: device, record: rows.add)
      ..channelReady(direct: true, stream: 'WebRTC')
      ..loggedIn()
      ..firstImage()
      ..sample('40')
      ..sample('60')
      ..sample('0')
      ..updateProfile(
          {'speed': '1', 'fps': '{"0":3,"1":25}', 'codec_format': 'H264'},
          display: 1)
      ..updateProfile({'speed': '2', 'fps': '{"1":15}'}, display: 1);
    link.trace.interrupted = true;
    link.reconnect();
    link.reconnect();
    link
      ..channelReady(direct: false, stream: 'TCP')
      ..loggedIn()
      ..firstImage()
      ..sample('90')
      ..finish()
      ..finish();
    expect(rows.length, 3);
    expect(rows.first.jitter, 20);
    expect(rows.first.fps, 20);
    expect(rows[1].connected, isFalse);
    final summary = LinkSummary(LinkRecord.decode(jsonEncode(rows)));
    expect(summary.directRate, 50);
    expect(summary.drops, 1);
    expect(summary.delay, 70);
    expect(summary.fps, 20);
    expect(summary.report, contains('WebRTC'));
    expect(summary.report, isNot(contains('123456789')));
    expect(summary.report, isNot(contains('example.test')));
  });

  test(
      'only stable recent sessions for this device influence automatic preferences',
      () {
    expect(device, isNot(other));
    expect(Recommendation.forPeer([record(key: other)], device).mode,
        SmartScene.office);
    final records = [
      record(key: other, delay: 1),
      record(),
      record(delay: 90),
      record(direct: false, delay: 110)
    ];
    expect(Recommendation.forPeer(records, device).value,
        'auto:video:h265:direct');
    expect(Recommendation.forPeer(records, device, liveJitter: 80).mode,
        SmartScene.weak);
    expect(Recommendation.forPeer([record(delay: 350)], device).mode,
        SmartScene.weak);
    expect(
        Recommendation.forPeer(
                [record(drop: true), record(drop: true), ...records], device)
            .mode,
        SmartScene.weak);
    expect(
        Recommendation.forPeer(
                [record(direct: false), record(direct: false)], device)
            .route,
        'relay');
    expect(Recommendation.forPeer([record()], device).route, '-');
    expect(Recommendation.forPeer([record(mode: null)], device).mode,
        SmartScene.game);
  });

  test(
      'damaged history is bounded and unknown codec or transport is not exported',
      () {
    final raw = record().toJson()
      ..['codec'] = 'secret'
      ..['transport'] = 'example.test';
    final rows =
        LinkRecord.decode(jsonEncode([null, {}, ...List.filled(102, raw)]));
    expect(rows.length, 98);
    expect(LinkSummary(rows).report, isNot(contains('secret')));
    expect(LinkSummary(rows).report, isNot(contains('example.test')));
    expect(LinkRecord.decode('{'), isEmpty);
    expect(SmartScene.parse('auto:office:h265:bad'), isNull);
    expect(restoreScene('auto:office:h265:direct', 'game'), 'game');
    expect(restoreScene('auto:office:h265:direct', ''), '');
    expect(restoreScene('weak', 'game'), '');
  });

  test('diagnosis distinguishes forced relay, DNS, TCP and WebSocket fallback',
      () {
    expect(
        routeAdvice(
            forced: true,
            webSocket: true,
            webRtc: true,
            disableUdp: false,
            summary: LinkSummary([])).first,
        contains('强制中继'));
    final tips = diagnosticAdvice(const [
      NetworkCheck('ID WSS 握手', '', CheckState.ok),
      NetworkCheck('ID UDP · 21116', '', CheckState.info),
      NetworkCheck('中继 DNS', '', CheckState.failed),
      NetworkCheck('中继 TCP · 21117', '', CheckState.failed),
      NetworkCheck('服务器公钥', '', CheckState.warning),
    ]).join();
    for (final hint in ['握手成功', 'DNS', '21117', '公钥']) {
      expect(tips, contains(hint));
    }
    expect(
        diagnosticAdvice(const [NetworkCheck('代理已配置', '', CheckState.info)])
            .first,
        contains('代理'));
  });

  testWidgets(
      'compact phone can select all five scenes, enable memory and undo',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var current = '', before = '';
    final recommendation = Recommendation.forPeer([record()], device);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: StatefulBuilder(
                    builder: (_, setState) => ScenePanel(
                        current: current,
                        recommendation: recommendation,
                        quality: 'custom',
                        choose: (v) => setState(() {
                              if (v != null && v.startsWith('auto:')) {
                                before = current;
                              }
                              current = v ?? restoreScene(current, before);
                            })))))));
    Future<void> tap(String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    expect(find.textContaining('手动画质优先'), findsOneWidget);
    for (final scene in SmartScene.values) {
      await tap(scene.label);
      expect(current, scene.name);
    }
    await tap('一键优化');
    expect(current, recommendation.value);
    await tap('恢复优化前设置');
    expect(current, 'saver');
    await tap('恢复原设置');
    expect(current, '');
    expect(tester.takeException(), isNull);
  });
}
