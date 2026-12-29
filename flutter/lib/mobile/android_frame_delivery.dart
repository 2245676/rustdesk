import 'package:flutter/foundation.dart';

class AndroidFrameDelivery {
  AndroidFrameDelivery(this.release);

  final void Function(int display) release;
  bool _busy = false;
  ({int display, Future<void> Function(VoidCallback) read})? _pending;

  // Rust can replace unread pixels in place. Queue only the notification,
  // never a borrowed pointer or an extra full-size pixel buffer.
  Future<void> submit(int display, Future<void> Function(VoidCallback) read) async {
    final old = _pending;
    if (old != null && old.display != display) release(old.display);
    _pending = (display: display, read: read);
    if (_busy) return;
    _busy = true;
    try {
      while (_pending != null) {
        final frame = _pending!;
        _pending = null;
        var released = false;
        void releaseOnce() {
          if (released) return;
          released = true;
          release(frame.display);
        }

        try {
          await frame.read(releaseOnce);
        } catch (e) {
          debugPrint('onRgba error: $e');
        } finally {
          releaseOnce();
        }
      }
    } finally {
      _busy = false;
    }
  }
}
