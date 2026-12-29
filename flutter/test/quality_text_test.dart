import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hbb/common/remote_text.dart';
import 'package:flutter_hbb/common/widgets/overlay.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  String language = 'zh-cn';

  @override
  String mainGetLocalOption({required String key, dynamic hint}) =>
      key == 'lang' ? language : '';

  @override
  Future<bool?> sessionGetToggleOption(
          {required UuidValue sessionId,
          required String arg,
          dynamic hint}) async =>
      arg == 'show-quality-monitor';
}

class _Owner extends Fake implements FFI {}

void main() {
  test(
      'Chinese menu, transfer sizes and key previews keep machine values separate',
      () {
    const cn = RemoteText.simplified;
    expect(cn.beta, '测试版');
    expect(cn.metrics('87.89 KB'), '87.89 千字节');
    expect(cn.fileRate('3.00 MB'), '3.00 兆字节/秒');
    expect(cn.shortcut('VK_ENTER; WAIT 300; VK_LEFT'), '回车; WAIT 300; 向左');
    expect(RemoteText.traditional.shortcut('VK_RIGHT'), '向右');
    expect(RemoteText.original.shortcut('VK_UP'), 'VK_UP');
    expect(RemoteText.original.fileRate('2.00 KB'), '2.00 KB/s');
  });

  testWidgets('a first-frame measurement wraps as one unit on a narrow screen',
      (tester) async {
    const cn = RemoteText.simplified;
    final label = cn.metrics('首帧 2555 ms', keepTogether: true);
    await tester.pumpWidget(MaterialApp(
        home: Center(
            child: SizedBox(
                width: 116,
                child: Text(label, style: const TextStyle(fontSize: 14))))));
    final paragraph =
        tester.renderObject<RenderParagraph>(find.byType(RichText).last);
    final boxes = paragraph.getBoxesForSelection(TextSelection(
        baseOffset: label.indexOf('2555'), extentOffset: label.length));
    expect(boxes.map((box) => box.top).toSet(), hasLength(1));
    expect(cn.metrics('首帧 2555 ms'), '首帧 2555 毫秒');
  });

  test('remote keyboard names and usage are display-only translations', () {
    expect(RemoteText.simplified.keyLabel('Ctrl+C'), '复制');
    expect(RemoteText.simplified.keyLabel('Home'), '行首');
    expect(RemoteText.traditional.keyLabel('PgDn'), '下一頁');
    expect(RemoteText.simplified.keyLabel('F12'), 'F12');
    expect(RemoteText.original.keyLabel(' Alt '), ' Alt ');
    expect(RemoteText.simplified.metrics('接收 5.1 MiB · H264 · 30 FPS'),
        '接收 5.1 兆字节 · H264 · 30 帧/秒');
  });

  testWidgets('monitor follows the app language without changing measurements',
      (tester) async {
    final api = _Binding();
    platformFFI.setBindingForTesting(api);
    final model = QualityMonitorModel(WeakReference(_Owner()));
    await model.checkShowQualityMonitor(const Uuid().v4obj());
    model.data
      ..fps = '7'
      ..delay = '90'
      ..targetBitrate = '4355'
      ..speed = '137.12kB/s'
      ..codecFormat = 'H264'
      ..chroma = '4:2:0';
    Future<void> show(String language, List<String> expected) async {
      api.language = language;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Align(
                  alignment: Alignment.topLeft,
                  child: QualityMonitor(model)))));
      for (final value in [...expected, '7', 'H264', '4:2:0']) {
        expect(find.text(value), findsOneWidget, reason: value);
      }
      expect(tester.takeException(), isNull);
    }

    await show('zh-cn', [
      '速度',
      '帧率',
      '延迟',
      '目标码率',
      '编解码器',
      '色度采样',
      '137.12千字节/秒',
      '90毫秒',
      '4355千比特/秒'
    ]);
    await show('zh-tw',
        ['影格率', '延遲', '目標位元率', '編解碼器', '色度取樣', '137.12千位元組/秒', '4355千位元/秒']);
    await show('en', [
      'Speed',
      'FPS',
      'Delay',
      'Target Bitrate',
      'Codec',
      'Chroma',
      '137.12kB/s',
      '90ms',
      '4355kb'
    ]);
    expect(model.data.speed, '137.12kB/s');
  });

  test(
      'explicit locale wins over system language and reports use matching units',
      () {
    expect(RemoteText.resolve('', 'zh_CN').transport, '传输方式');
    expect(RemoteText.resolve('', 'zh-Hant-HK').transport, '傳輸方式');
    expect(RemoteText.resolve('en', 'zh_CN').metrics('50 ms · 30 FPS'),
        '50 ms · 30 FPS');
    expect(
        RemoteText.resolve('zh-cn', 'en_US')
            .metrics('50 ms · 30 FPS · 600 kbps'),
        '50 毫秒 · 30 帧/秒 · 600 千比特/秒');
  });
}
