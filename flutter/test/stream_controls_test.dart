import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/mobile/adaptive_resolution.dart';
import 'package:flutter_hbb/mobile/widgets/precision_pad.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'automatic display changes require sustained pressure and restore the original size',
      () {
    final mode = AdaptiveResolution()..enabled = true;
    const original = (1920, 1080);
    const smaller = (1280, 720);
    DisplaySize? step(int fps, DisplaySize current) =>
        mode.update(0, current, fps, [original, (1280, 1024), smaller]);
    for (var i = 0; i < 4; i++) {
      expect(step(15, original), isNull);
    }
    expect(step(15, original), smaller);
    for (var i = 0; i < 9; i++) {
      expect(step(30, smaller), isNull);
    }
    expect(step(30, smaller), original);
  });

  final events = <String>[];
  Widget pad() => PrecisionPad(
        left: () => events.add('left'),
        right: () => events.add('right'),
        drag: (down) => events.add(down ? 'down' : 'up'),
        move: (d, _) => events.add('move'),
        zoom: (r, _, __) => events.add('zoom'),
        scroll: (d) => events.add('scroll'),
        child: const SizedBox.expand(),
      );
  const p = Offset(150, 150);

  testWidgets('sequential taps are left clicks, interrupted drag releases once',
      (tester) async {
    events.clear();
    await tester.pumpWidget(pad());
    await tester.tapAt(p);
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tapAt(p);
    expect(events, ['left', 'left']);
    await tester.tapAt(p);
    final finger = await tester.startGesture(p);
    await finger.moveBy(const Offset(15, 0));
    await finger.cancel();
    expect(events.skip(2), ['left', 'down', 'move', 'up']);
  });

  testWidgets(
      'duplicate input, two-finger tap, pinch and three-finger scroll stay separate',
      (tester) async {
    events.clear();
    await tester.pumpWidget(pad());
    final finger = await tester.startGesture(p);
    final mirror = await tester.startGesture(p);
    await finger.up();
    await mirror.up();
    expect(events, ['left']);
    final a = await tester.startGesture(p);
    final b = await tester.startGesture(p + const Offset(80, 0));
    await a.up();
    await b.up();
    expect(events.last, 'right');
    events.clear();
    final c = await tester.startGesture(p);
    final d = await tester.startGesture(p + const Offset(80, 0));
    await d.moveBy(const Offset(16, 0));
    final e = await tester.startGesture(p + const Offset(120, 0));
    await e.moveBy(const Offset(0, 26));
    await e.up();
    await c.up();
    await d.up();
    expect(events, ['zoom', 'scroll']);
  });
}
