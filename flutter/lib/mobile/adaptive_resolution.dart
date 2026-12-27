typedef DisplaySize = (int, int);

class AdaptiveResolution {
  bool enabled = false;
  int? _display;
  DisplaySize? _original, _requested;
  int _slow = 0, _clear = 0;

  bool get active => _original != null;

  void reset() {
    enabled = false;
    _display = null;
    _original = _requested = null;
    _slow = _clear = 0;
  }

  DisplaySize? update(int display, DisplaySize current, int? fps,
      Iterable<DisplaySize> available) {
    if (_display != null && display != _display) {
      reset();
      return null;
    }
    if (active) {
      // Never overwrite a manual change or retry a rejected size every second.
      if (current != _requested && current != _original) {
        reset();
        return null;
      }
      _clear = fps == 30 ? _clear + 1 : 0;
      if (!enabled || fps == null || _clear >= 10) {
        final restore = current == _requested ? _original : null;
        _original = _requested = null;
        _display = null;
        _clear = 0;
        return restore;
      }
      return null;
    }
    _slow = enabled && fps == 15 ? _slow + 1 : 0;
    if (_slow != 5) return null;
    final (w, h) = current;
    if (w <= 0 || h <= 0) return null;
    DisplaySize? best;
    for (final size in available) {
      final (x, y) = size;
      if (x < 960 ||
          y < 540 ||
          x >= w ||
          y >= h ||
          x * y > w * h * 0.75 ||
          (x * h / (y * w) - 1).abs() > 0.02) continue;
      if (best == null || (y - 720).abs() < (best.$2 - 720).abs()) best = size;
    }
    if (best == null) return null;
    _display = display;
    _original = current;
    _requested = best;
    _slow = 0;
    return best;
  }
}
