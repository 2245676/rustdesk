import 'dart:async';

import 'package:flutter_hbb/mobile/android_frame_delivery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('copy frees the slot early and only the newest waiting frame is shown',
      () async {
    final released = <int>[];
    final delivery = AndroidFrameDelivery(released.add);
    final decoded = Completer<void>();
    final shown = <int>[];
    final rendering = delivery.submit(0, (copied) async {
      copied();
      await decoded.future;
      shown.add(1);
    });
    expect(released, [0]);
    await delivery.submit(0, (_) async => shown.add(2));
    await delivery.submit(0, (_) async => shown.add(3));
    expect(shown, isEmpty);
    decoded.complete();
    await rendering;
    expect(shown, [1, 3]);
    expect(released, [0, 0]);
  });

  test('switching displays returns the superseded unread slot', () async {
    final released = <int>[];
    final delivery = AndroidFrameDelivery(released.add);
    final decoded = Completer<void>();
    final shown = <int>[];
    final rendering = delivery.submit(0, (copied) {
      copied();
      return decoded.future;
    });
    await delivery.submit(0, (_) async => shown.add(0));
    await delivery.submit(1, (_) async => shown.add(1));
    decoded.complete();
    await rendering;
    expect(shown, [1]);
    expect(released, [0, 0, 1]);
  });

  test('failed copy and failed decode each release exactly once', () async {
    final released = <int>[];
    final delivery = AndroidFrameDelivery(released.add);
    await delivery.submit(0, (_) async => throw StateError('copy'));
    await delivery.submit(1, (copied) async {
      copied();
      throw StateError('decode');
    });
    await delivery.submit(2, (_) async {});
    expect(released, [0, 1, 2]);
  });
}
