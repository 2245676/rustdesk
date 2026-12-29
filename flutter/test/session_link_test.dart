import 'package:flutter_hbb/mobile/session_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('frame costs expire on idle and old submissions cannot cross a reconnect', () {
    final link = SessionLink()
      ..channelReady()
      ..loggedIn()
      ..firstImage()
      ..imageSubmitted(1)
      ..imagePrepared(1, 0, copyUs: 4100)
      ..rasterSample(3200)
      ..updateProfile({'speed': '2kB/s', 'decode_us': '12700',
        'decode_hardware': 'true', 'decode_size': '3840×2160'});
    expect(link.decoder, '硬件解码');
    expect(link.decodedSize, '3840×2160');
    expect(link.copyTime, '4.1');
    expect(link.submittedMs, greaterThanOrEqualTo(link.frameMs!));
    expect(link.decodeTime, '12.7');
    expect(link.imagesReady, 1);
    expect(link.prepareTime, isNot('—'));
    expect(link.rasterTime, '3.2');
    link.updateProfile({'delay': '32'});
    expect(link.decodeTime, '12.7');
    link.updateProfile({'speed': '0B/s'});
    expect(link.decodeTime, '—');
    expect(link.copyTime, '—');
    expect(link.decoder, '硬件解码');
    expect(link.imagesReady, 0);
    expect(link.prepareTime, '—');
    expect(link.rasterTime, '—');
    link.reconnect();
    expect(link.decoder, '—');
    expect(link.decodedSize, isEmpty);
    link.loggedIn();
    link.firstImage();
    link.imageSubmitted(1);
    link.imagePrepared(1, 0);
    link.updateProfile({'speed': '2kB/s'});
    expect(link.imagesReady, 0);
    expect(link.submittedMs, isNull);
  });

  test('only a broken video session accelerates the first retry', () {
    final link = SessionLink();
    Duration retry(int n, [String error = 'Reset by the peer']) =>
        link.retryDelay(n, 'Connection Error', error);
    expect(retry(1).inMilliseconds, 1000);
    link.channelReady();
    link.loggedIn();
    link.firstImage();
    expect(retry(1).inMilliseconds, 250);
    expect(retry(1, 'Remote desktop is offline').inMilliseconds, 1000);
    expect(retry(2).inMilliseconds, 2000);
    link.reconnect();
    expect(link.frameMs, isNull);
    expect(link.attempts, 2);
    expect(retry(1).inMilliseconds, 1000);
  });

  test('only real RTT samples contribute to per-connection jitter', () {
    final link = SessionLink();
    link.sample('0');
    expect(link.delay, isNull);
    link.sample('80');
    expect(link.jitter, isNull);
    link.sample('');
    link.sample('120');
    link.sample('100');
    expect(link.jitter, 30);
    for (var i = 0; i < 20; i++) {
      link.sample('50');
    }
    expect(link.jitter, 0);
    link.reconnect();
    expect(link.delay, isNull);
    expect(link.jitter, isNull);
  });
}
