import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/mobile/pages/floating_keys_page.dart';
import 'package:flutter_hbb/mobile/timed_shortcuts.dart';
import 'package:flutter_hbb/mobile/widgets/floating_keys.dart';
import 'package:flutter_hbb/mobile/widgets/key_presets.dart';
import 'package:flutter_hbb/mobile/widgets/peer_switch.dart';
import 'package:flutter_hbb/mobile/widgets/precision_pad.dart';
import 'package:flutter_hbb/mobile/widgets/touch_tools.dart';

void main() {
  test('Chinese keyboard separators preserve macro steps and delays', () {
    const value = 'F6； WAIT 1500； F7';
    expect(ShortcutPlan.timed(value), isTrue);
    expect(ShortcutPlan.parse(value).steps, [
      (key: 'F6', delay: 0),
      (key: 'F7', delay: 1500),
    ]);
  });

  test('all preset keys have stable references and fit both orientations', () {
    for (final preset in KeyPreset.values) {
      for (final orientation in Orientation.values) {
        final size = orientation == Orientation.landscape
            ? const Size(480, 212)
            : const Size(300, 360);
        final layout = preset.layout(orientation);
        final rects = <Rect>[];
        for (final spec in layout) {
          final rect = Rect.fromLTWH(spec.x * (size.width - spec.size),
              spec.y * (size.height - spec.size), spec.size, spec.size);
          expect(rects.any(rect.overlaps), isFalse);
          rects.add(rect);
        }
        final store = FloatingLayouts()..slot = 2;
        store.keys(orientation).addAll(layout);
        final saved = FloatingLayouts.decode(store.encode());
        expect(saved.count(2, orientation), 6);
        expect(saved.count(1, orientation), 0);
        expect(saved.keys(orientation).map((e) => e.ref),
            preset.buttons.map((b) => b.ref));
      }
    }
  });

  testWidgets(
      'template preview, undo, and save do not send keys or overwrite another layout',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FloatingLayouts();
    source
        .keys(Orientation.landscape)
        .addAll(KeyPreset.office.layout(Orientation.landscape));
    int sends = 0;
    final actions = {
      for (final p in KeyPreset.values)
        for (final b in p.buttons)
          b.ref: FloatingActionKey(b.name, b.icon, () => sends++)
    };
    FloatingLayouts? result;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (ctx) => TextButton(
                    onPressed: () async {
                      result = await Navigator.push(
                          ctx,
                          MaterialPageRoute<FloatingLayouts>(
                              builder: (_) => FloatingKeysPage(
                                  layouts: source, actions: actions)));
                    },
                    child: const Text('编辑'))))));
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('编辑'));
    await tap(find.byTooltip('模板库'));
    await tap(find.text('办公'));
    expect(find.text('粘贴'), findsOneWidget);
    await tap(find.widgetWithText(SnackBarAction, '撤销模板'));
    expect(find.text('使用模板'), findsOneWidget);
    await tap(find.text('使用模板'));
    await tap(find.text('游戏'));
    expect(find.text('W'), findsOneWidget);
    await tap(find.byTooltip('保存'));
    expect(source.count(0, Orientation.portrait), 0);
    expect(result!.keys(Orientation.portrait).first.mode, FloatingMode.hold);
    expect(result!.count(0, Orientation.landscape), 6);
    expect(sends, 0);
  });

  testWidgets('switching layouts releases simultaneous game holds once',
      (tester) async {
    final events = <String>[];
    final actions = {
      for (final preset in KeyPreset.values)
        for (final b in preset.buttons)
          b.ref: FloatingActionKey(b.name, b.icon, () {},
              hold: (down) => events.add('${b.name} $down'))
    };
    Future<void> display(KeyPreset preset) => tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: FloatingKeyLayer(
                keys: preset.layout(Orientation.landscape),
                actions: actions))));
    await display(KeyPreset.game);
    final w = await tester.startGesture(tester.getCenter(find.text('W')));
    final a = await tester.startGesture(tester.getCenter(find.text('A')));
    expect(events, ['W true', 'A true']);
    await display(KeyPreset.office);
    await w.up();
    await a.up();
    expect(events, unorderedEquals(['W true', 'A true', 'W false', 'A false']));
  });

  testWidgets(
      'compact controls support zoom and restore original touch defaults',
      (tester) async {
    final tools = TouchTools();
    final precision = ValueNotifier(false);
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (ctx) => TextButton(
                    onPressed: () =>
                        showTouchTools(ctx, tools, precision, true),
                    child: const Text('设置'))))));
    for (final label in ['设置', '3 倍', '精细触控板', '匀速移动']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(tools.lens, 3);
    expect(precision.value, isTrue);
    expect(tools.linear, isTrue);
    await tester.ensureVisible(find.text('恢复默认'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(tools.lens, 0);
    expect(tools.linear, isFalse);
    expect(precision.value, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fast tap persists separately from the session switch and resets',
      (tester) async {
    var saved = false;
    final precision = ValueNotifier(false);
    TouchTools connect() => TouchTools()
      ..initFastTap(precision, saved, (v) async { saved = v; });
    var tools = connect();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Builder(builder: (ctx) => TextButton(
            onPressed: () => showTouchTools(ctx, tools, precision, true),
            child: const Text('设置'))))));
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('设置');
    await tap('为这台电脑开启快速单击');
    expect(precision.value, isTrue);
    await tap('精细触控板');
    expect(precision.value, isFalse);
    await tester.ensureVisible(find.byIcon(Icons.close));
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    tools = connect();
    expect(precision.value, isTrue);
    await tap('设置');
    await tap('恢复默认');
    expect(precision.value, isFalse);
    expect(saved, isFalse);
  });

  testWidgets('timed macro waits exactly and cancels on stop or session change',
      (tester) async {
    final runner = ShortcutRunner();
    final keys = <String>[];
    var allowed = true;
    void start() => runner.start('复制',
        ShortcutPlan.parse('CTRL+C; WAIT 300;CTRL+V'), () => allowed, keys.add);
    start();
    await tester.pump(const Duration(milliseconds: 299));
    expect(keys, ['CTRL+C']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(keys, ['CTRL+C', 'CTRL+V']);
    start();
    runner.stop();
    await tester.pump(const Duration(seconds: 1));
    start();
    allowed = false;
    await tester.pump(const Duration(seconds: 1));
    expect(keys, ['CTRL+C', 'CTRL+V', 'CTRL+C', 'CTRL+C']);
    expect(runner.progress.value, isNull);
    runner.dispose();
  });

  test('invalid or excessive macro waits fail before any input', () {
    for (final value in [
      'CTRL+A;WAIT 100',
      'WAIT 1;A',
      'A;WAIT 5001;B',
      'WAIT X;B',
      'WAIT 5000;WAIT 5000;WAIT 5000;WAIT 100;B',
      List.filled(33, 'A').join(';')
    ]) {
      expect(() => ShortcutPlan.parse(value), throwsFormatException);
    }
    expect(ShortcutPlan.timed('CTRL+A; CTRL+C'), isFalse);
  });

  testWidgets(
      'precision mode supports gain, middle tap and cancellable reverse inertia',
      (tester) async {
    final tools = TouchTools()
      ..linear = true
      ..sensitivity = 1.5
      ..middle = true
      ..inertia = true
      ..reverse = true;
    final events = <String>[];
    final moves = <Offset>[];
    await tester.pumpWidget(PrecisionPad(
        tools: tools,
        left: () => events.add('left'),
        right: () => events.add('right'),
        middle: () => events.add('middle'),
        drag: (_) {},
        move: (delta, _) => moves.add(delta),
        zoom: (_, __, ___) {},
        scroll: (d) => events.add('scroll $d'),
        child: const SizedBox.expand()));
    const p = Offset(200, 100);
    final finger = await tester.startGesture(p);
    await finger.moveBy(const Offset(10, 0));
    await finger.up();
    expect(moves.single, const Offset(15, 0));
    final a = await tester.startGesture(p);
    final b = await tester.startGesture(p + const Offset(40, 0));
    await a.up();
    await b.up();
    expect(events, ['middle']);
    final x = await tester.startGesture(p);
    final y = await tester.startGesture(p + const Offset(40, 0));
    final z = await tester.startGesture(p + const Offset(80, 0));
    await z.moveBy(const Offset(0, 96));
    await x.up();
    await y.up();
    await z.up();
    expect(events.where((s) => s == 'scroll -1').length, 4);
    await tester.pump(const Duration(milliseconds: 56));
    expect(events.length, 6);
    await tester.tapAt(p);
    await tester.pump(const Duration(milliseconds: 500));
    expect(events.length, 6);
    tools.dispose();
  });

  testWidgets(
      'cursor lens stays opposite the pointer and passes taps to the desktop',
      (tester) async {
    int taps = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Stack(fit: StackFit.expand, children: [
      GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps++),
      const CursorLens(point: Offset(24, 40), factor: 3),
    ]))));
    final lens = find.byType(RawMagnifier);
    expect(tester.getCenter(lens).dx, greaterThan(400));
    final widget = tester.widget<RawMagnifier>(lens);
    expect(widget.magnificationScale, 3);
    expect(
        tester.getCenter(lens) + widget.focalPointOffset, const Offset(24, 40));
    await tester.tapAt(tester.getCenter(lens));
    expect(taps, 1);
  });

  testWidgets(
      'switcher excludes current and duplicate peers and requires confirmation',
      (tester) async {
    String? result;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (ctx) => TextButton(
                    onPressed: () async {
                      result = await chooseRecentTarget(ctx, '1', [
                        (id: '1', label: 'current'),
                        (id: '2', label: 'other'),
                        (id: '2', label: 'duplicate')
                      ]);
                    },
                    child: const Text('选择'))))));
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('选择');
    expect(find.text('current'), findsNothing);
    expect(find.text('duplicate'), findsNothing);
    await tap('other');
    await tap('取消');
    expect(result, isNull);
    await tap('other');
    await tap('断开并连接');
    expect(result, '2');
  });
}
