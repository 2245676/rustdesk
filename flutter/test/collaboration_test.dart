import 'dart:convert';

import 'package:flutter_hbb/mobile/collaboration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'file names stay inside the selected destination and respect Windows limits',
      () {
    expect(shareNameAllowed('家人 旅行 01.jpg', windows: true), isTrue);
    for (final name in [
      '',
      '..',
      '../a',
      'a/b',
      r'..\example',
      'a\nb',
      '   '
    ]) {
      expect(shareNameAllowed(name, windows: false), isFalse);
    }
    for (final name in [
      'NUL',
      'CON.txt',
      'com2.PNG',
      'D:photo',
      'name.',
      'b '
    ]) {
      expect(shareNameAllowed(name, windows: true), isFalse);
    }
    expect(receiptName(r'C:\private\photo.jpg'), 'photo.jpg');
    expect(receiptName('/storage/private/a.txt'), 'a.txt');
  });

  test(
      'history is bounded, handles damaged records and separates cancelled and skipped files',
      () {
    final data = TransferReceipt(
        'img.jpg', false, 2048, DateTime(2026, 12, 1), 'skipped');
    final record = TransferReceipt.load(jsonEncode([
      {'result': 'unknown'},
      ...List.filled(105, data)
    ]));
    expect(record.length, 100);
    expect(record.first.result, 'skipped');
    expect(TransferReceipt.load('{'), isEmpty);
    expect(
        TransferReceipt.labels['cancel'], isNot(TransferReceipt.labels['ok']));
  });

  test(
      'clipboard items stay session-local, preserve line breaks and do not duplicate',
      () {
    final a = SessionClips();
    for (int i = 0; i < 23; i++) {
      addRecent(a.recent, 'text $i', 20);
    }
    addRecent(a.recent, 'text 9', 20);
    expect(a.recent.first, 'text 9');
    expect(a.recent.length, 20);
    expect(a.recent.toSet().length, 20);
    expect(addRecent(a.recent, '  ', 20), isFalse);
    expect(addRecent(a.recent, 'x' * 4097, 20), isFalse);
    expect(addRecent(a.recent, '一句\n两句', 20), isTrue);
    expect(storedLines(jsonEncode(a.recent), 30, 4096).first, '一句\n两句');
    expect(SessionClips().recent, isEmpty);
  });
}
