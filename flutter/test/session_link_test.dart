import 'package:flutter_hbb/mobile/session_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
