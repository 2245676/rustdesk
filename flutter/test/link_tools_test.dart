import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/common/remote_text.dart';
import 'package:flutter_hbb/mobile/connection_insights.dart';
import 'package:flutter_hbb/mobile/link_tools.dart';
import 'package:flutter_hbb/mobile/profile_backup.dart';
import 'package:flutter_hbb/mobile/session_link.dart';
import 'package:flutter_hbb/mobile/widgets/floating_keys.dart';
import 'package:flutter_hbb/mobile/widgets/performance_overlay.dart';
import 'package:flutter_hbb/mobile/widgets/touch_tools.dart';

void main() {
  testWidgets('monitor clears the keyboard, magnifier and performance panel',
      (tester) async {
    final link = SessionLink()..meter.setPanel(true);
    for (final size in [const Size(320, 568), const Size(640, 254)]) {
      await tester.pumpWidget(MaterialApp(home: Center(child: SizedBox(
          width: size.width, height: size.height, child: Stack(children: [
            const FloatingKeyViewport(
              toolbar: SizedBox(height: 110, child: Text('辅助键盘')),
              layer: MobileMonitor(lower: true, child: SizedBox(key: ValueKey('readings'), height: 140,
                  child: Text('质量监测')))),
            const CursorLens(point: Offset(60, 230), factor: 2),
            LinkOverlay(link: link, labels: RemoteText.simplified, monitorVisible: true)
          ])))));
      final monitor = tester.getRect(find.byKey(const ValueKey('readings')));
      expect(monitor.top, greaterThan(tester.getRect(find.text('辅助键盘')).bottom));
      expect(monitor.overlaps(tester.getRect(find.byType(RawMagnifier))), isFalse);
      await tester.drag(find.textContaining('帧/秒'), Offset(size.width, size.height));
      await tester.pump();
      expect(monitor.overlaps(tester.getRect(find.byIcon(Icons.close))), isFalse);
      expect(tester.takeException(), isNull);
    }
  });

  final device = deviceKey('test.invalid', 'test');
  test(
      'different transports learn separate choices, mixed connections cannot train either one',
      () {
    LinkRecord make(NetworkKind n, int ms) {
      final trace = LinkTrace(device, SmartScene.video)
        ..network = n
        ..direct = true
        ..rtt(ms)
        ..rtt(ms)
        ..rtt(ms)
        ..video('H265', '{"1":28}', 1);
      return trace.finish(12000, 500);
    }

    final rows = [
      make(NetworkKind.mixed, 1),
      make(NetworkKind.mobile, 330),
      make(NetworkKind.wifi, 35)
    ];
    SmartScene forKind(NetworkKind n) =>
        Recommendation.forPeer(rows, device, network: n).mode;
    expect(forKind(NetworkKind.mobile), SmartScene.weak);
    expect(forKind(NetworkKind.wifi), SmartScene.video);
    expect(forKind(NetworkKind.vpn), SmartScene.office);
    final limited = LinkRecord.decode(
        jsonEncode([rows.last.toJson()..['quotaLimited'] = true]));
    expect(
        Recommendation.forPeer(limited, device, network: NetworkKind.wifi).mode,
        SmartScene.office);
    final legacy = rows.last.toJson()
      ..remove('network')
      ..remove('received');
    final restored = LinkRecord.decode(jsonEncode([legacy, ...rows]));
    expect(restored.first.network, NetworkKind.unknown);
    expect(restored.first.received, isNull);
    expect(restored.last.network, NetworkKind.wifi);
  });

  test(
      'uses raw byte counts, ignores delay-only events, preserves reconnect boundaries',
      () {
    final rows = <LinkRecord>[];
    final link = SessionLink(device: device, record: rows.add)
      ..networkChanged(NetworkKind.wifi)
      ..channelReady(direct: true)
      ..loggedIn()
      ..firstImage();
    final book = UsageBook();
    link.onTick = (n, _) => book.add(DateTime(2026, 12, 30), n);
    for (int i = 0; i < 34; i++) {
      link.updateProfile(
          {'speed': '0.01kB/s', 'received_bytes': '100', 'fps': '{"0":24}'});
      link.updateProfile({'speed': '', 'received_bytes': ''});
    }
    expect(link.meter.points.length, 30);
    expect(link.meter.points.last.fps, 24);
    link
      ..networkChanged(NetworkKind.mobile)
      ..reconnect();
    expect(link.meter.bytes, 0);
    link
      ..updateProfile({'speed': '1kB/s', 'received_bytes': '1024'})
      ..finish()
      ..finish();
    expect(rows.first.network, NetworkKind.mixed);
    expect(rows.first.received, 3400);
    expect(rows.last.network, NetworkKind.mobile);
    expect(rows.last.received, 1024);
    expect(book.today(DateTime(2026, 12, 30)), 4424);
  });

  test(
      'monthly cap warns once, survives reload and expires at the next local month',
      () {
    final a = DateTime(2026, 12, 30),
        b = DateTime(2026, 12, 31),
        c = DateTime(2027, 1, 1);
    final book = UsageBook()
      ..auto = true
      ..limit = 2
      ..add(a, mib);
    expect(book.warn(a), false);
    book.add(b, mib);
    expect(book.warn(b), true);
    final stored = UsageBook.decode(book.encode());
    expect(stored.warn(b), false);
    expect(stored.deadline(b), c.millisecondsSinceEpoch.toString());
    expect(stored.today(b), mib);
    expect(stored.total(b), 2 * mib);
    expect(stored.total(c), 0);
    expect(stored.deadline(c), '');
    stored.add(c, 3 * mib);
    expect(stored.warn(c), true);
    stored.limit = 0;
    expect(stored.deadline(c), '');
  });

  test(
      'missing first image, active freeze and total silence trigger bounded refresh',
      () {
    final watch = VideoWatch();
    Rescue tick(int s, {bool frame = true, bool video = false, int n = 1024}) =>
        watch.tick(s * 1000, first: frame, video: video, bytes: n);
    expect(tick(1, frame: false), Rescue.none);
    expect(tick(7, frame: false), Rescue.refresh);
    expect(tick(13, frame: false), Rescue.suggest);
    expect(tick(14, video: true), Rescue.none);
    for (int i = 15; i < 60; i++) {
      expect(tick(i), Rescue.none);
    }
    watch.input(60000);
    expect(tick(66), Rescue.refresh);
    expect(tick(67), Rescue.none);
    expect(tick(70, video: true), Rescue.none);
    expect(tick(80), Rescue.none);
    expect(tick(86, n: 0), Rescue.refresh);
  });

  test('background ticks preserve pending refresh and reconnect advice', () {
    final watch = VideoWatch()..input(0);
    Rescue tick(int s, {bool foreground = true, bool video = false}) =>
        watch.tick(s * 1000,
            first: true, video: video, bytes: 1024, foreground: foreground);
    expect(tick(6, foreground: false), Rescue.none);
    expect(tick(13), Rescue.refresh);
    expect(tick(19, foreground: false), Rescue.none);
    expect(tick(20), Rescue.suggest);
    expect(tick(21, foreground: false, video: true), Rescue.none);
    watch.input(21000);
    expect(tick(27), Rescue.none);
    expect(tick(28), Rescue.refresh);
  });

  Map<String, dynamic> backup() {
    final layouts = FloatingLayouts()..enabled = true;
    layouts.keys(Orientation.landscape).add(FloatingKeySpec(
        FloatingActionKey.reference('key', 'Tab', 'Tab'), .25, .75));
    return {
      'format': 'xnremote-profile-1',
      'shortcuts': [
        {
          'name': 'Tab',
          'type': 'key',
          'value': 'Tab',
          'visible': true,
          'icon': 'keyboard'
        }
      ],
      'floating': jsonDecode(layouts.encode()),
      for (final key in SettingsProfile.globalFlags) key: 'Y',
      'xn-scene': 'auto:office:h265:direct',
      'xn-before-auto': 'game',
      'xn-low-latency': 'Y'
    };
  }

  test('profile roundtrip and rollback preserve unrelated device settings',
      () async {
    final profile = SettingsProfile.parse(jsonEncode(backup()));
    final store = <String, String>{'other': 'unchanged', 'xn-scene': 'office'};
    String read(String k) => store[k] ?? '';
    Future<void> write(String k, String v) async {
      if (v.isEmpty) {
        store.remove(k);
      } else {
        store[k] = v;
      }
    }

    await expectLater(
        profile.restore('layout', read, (k, v) async {
          if (k == 'xn-scene' && v.startsWith('auto:')) {
            throw StateError('storage');
          }
          await write(k, v);
        }),
        throwsFormatException);
    expect(store, {'other': 'unchanged', 'xn-scene': 'office'});
    await profile.restore('layout', read, write);
    expect(store['other'], 'unchanged');
    expect(store['xn-scene'], 'auto:office:h265:direct');
    expect(
        FloatingLayouts.decode(store['layout']!)
            .keys(Orientation.landscape)
            .single
            .y,
        .75);
    expect(jsonDecode(store['xn-custom-shortcuts-v2']!), backup()['shortcuts']);
    expect(jsonDecode(profile.encode()), backup());
  });

  test('invalid or unexpected profile fields are rejected before writing', () {
    for (final raw in [
      backup()..['key'] = 'denied',
      backup()..['xn-scene'] = 'other',
      backup()..['shortcuts'] = [{}],
      backup()..['floating']['slot'] = 9,
      backup()..['format'] = 'xnremote-profile-2'
    ]) {
      expect(
          () => SettingsProfile.parse(jsonEncode(raw)), throwsFormatException);
    }
  });

  testWidgets(
      'overlay on compact phone folds, moves, closes, and lets touches outside reach the desktop',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final link = SessionLink()
      ..networkChanged(NetworkKind.wifi)
      ..channelReady(direct: true)
      ..sample('50')
      ..updateProfile({
        'speed': '2kB/s',
        'received_bytes': '2048',
        'fps': '{"0":28}',
        'codec_format': 'H264'
      });
    int taps = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Stack(fit: StackFit.expand, children: [
      GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps++),
      LinkOverlay(link: link, labels: RemoteText.simplified)
    ]))));
    expect(find.byIcon(Icons.close), findsNothing);
    link.meter.setPanel(true);
    await tester.pump();
    expect(find.textContaining('Wi-Fi · 直连 · H264'), findsOneWidget);
    expect(find.textContaining('解码 — · 渲染 —'), findsOneWidget);
    link.loggedIn();
    link.firstImage();
    link.rasterSample(4800);
    link.updateProfile({
      'speed': '2kB/s', 'received_bytes': '0', 'decode_us': '7600', 'fps': '{"0":28}'
    });
    await tester.pump();
    expect(find.textContaining('解码 7.6 · 渲染 4.8'), findsOneWidget);
    expect(find.textContaining('2千字节/秒'), findsOneWidget);
    final line = find.textContaining('50 毫秒   28 帧/秒');
    final initial = tester.getCenter(line);
    await tester.drag(line, const Offset(45, 140));
    await tester.pump();
    expect(tester.getCenter(line).dy, greaterThan(initial.dy));
    await tester.tap(line);
    await tester.pump();
    expect(find.textContaining('Wi-Fi'), findsNothing);
    expect(taps, 0);
    await tester.tapAt(const Offset(290, 530));
    await tester.pump();
    expect(taps, 1);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(find.byIcon(Icons.close), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
