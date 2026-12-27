import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/mobile/widgets/floating_keys.dart';
import 'package:flutter_hbb/mobile/pages/floating_keys_page.dart';

void main() {
  test(
      'default is off, layouts round trip separately by orientation and profile',
      () {
    final layouts = FloatingLayouts();
    expect(layouts.enabled, isFalse);
    final ref = FloatingActionKey.reference('text', '文本', '不可导出的正文');
    layouts
        .keys(Orientation.portrait)
        .add(FloatingKeySpec(ref, .2, .4)..size = 72);
    final saved = layouts.encode();
    expect(saved, isNot(contains('不可导出的正文')));
    final copy = FloatingLayouts.decode(saved);
    expect(copy.keys(Orientation.portrait).single.size, 72);
    expect(copy.keys(Orientation.landscape), isEmpty);
    copy.slot = 1;
    expect(copy.keys(Orientation.portrait), isEmpty);
    expect(FloatingLayouts.decode('invalid').enabled, isFalse);
  });

  testWidgets('editor adds and moves a button without sending input',
      (tester) async {
    var calls = 0;
    final actions = {
      'a': FloatingActionKey('左', Icons.arrow_left, () => calls++)
    };
    FloatingLayouts? saved;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async {
                      saved = await Navigator.of(context).push<FloatingLayouts>(
                          MaterialPageRoute(
                              builder: (_) => FloatingKeysPage(
                                  layouts: FloatingLayouts(),
                                  actions: actions)));
                    },
                    child: const Text('编辑'))))));
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加按键'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('左'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('左'), const Offset(150, 50));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();
    expect(saved!.enabled, isTrue);
    expect(saved!.keys(Orientation.landscape).single.x, greaterThan(.1));
    expect(calls, 0);
  });

  testWidgets('button consumes only its own touch and releases on cancellation',
      (tester) async {
    var canvas = 0;
    final events = <bool>[];
    final spec = FloatingKeySpec('a', .3, .4)..mode = FloatingMode.hold;
    await tester.pumpWidget(MaterialApp(
        home: Stack(fit: StackFit.expand, children: [
      GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => canvas++),
      FloatingKeyLayer(keys: [
        spec
      ], actions: {
        'a': FloatingActionKey('左', Icons.arrow_left, () {}, hold: events.add)
      }),
    ])));
    final gesture = await tester.startGesture(tester.getCenter(find.text('左')));
    expect(events, [true]);
    await gesture.cancel();
    await tester.pump();
    expect(events, [true, false]);
    await tester.tap(find.text('左'));
    expect(canvas, 0);
    await tester.tapAt(const Offset(15, 15));
    expect(canvas, 1);
  });
}
