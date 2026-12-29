import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'touch_tools.dart';

class PrecisionPad extends StatefulWidget {
  const PrecisionPad(
      {super.key,
      this.tools,
      this.middle,
      required this.child,
      required this.move,
      required this.left,
      required this.right,
      required this.drag,
      required this.zoom,
      required this.scroll});
  final Widget child;
  final TouchTools? tools;
  final VoidCallback? middle;
  final void Function(Offset, Offset) move;
  final VoidCallback left, right;
  final ValueChanged<bool> drag;
  final void Function(double, Offset, Offset) zoom;
  final ValueChanged<int> scroll;

  @override
  State<PrecisionPad> createState() => _PrecisionPadState();
}

class _PrecisionPadState extends State<PrecisionPad>
    with WidgetsBindingObserver {
  final _points = <int, Offset>{};
  Timer? _hold;
  Timer? _coast;
  Duration? _lastScroll;
  int _scrollRun = 0;
  Offset _origin = Offset.zero;
  Duration? _lastTap;
  Offset _lastPosition = Offset.zero;
  bool _second = false, _moving = false, _drag = false, _consumed = false;
  int _peak = 0;
  double _scroll = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _release() {
    _hold?.cancel();
    if (_drag) widget.drag(false);
    _drag = false;
  }

  void _cancel() {
    _coast?.cancel();
    _release();
    _lastTap = null;
    _points.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancel();
    super.dispose();
  }

  void _down(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.touch && e.kind != PointerDeviceKind.stylus) {
      return;
    }
    final pos = e.localPosition;
    // Some injected touches are mirrored at the exact same coordinates.
    if (_points.values.contains(pos)) return;
    if (_points.isEmpty) {
      final stopping = _coast?.isActive == true;
      _coast?.cancel();
      _lastScroll = null;
      _scrollRun = 0;
      _origin = pos;
      _peak = 1;
      _moving = _consumed = false;
      if (stopping) _consumed = true;
      _scroll = 0;
      _second = _lastTap != null &&
          e.timeStamp - _lastTap! <= kDoubleTapTimeout &&
          (pos - _lastPosition).distance <= kDoubleTapSlop;
      _hold = Timer(kLongPressTimeout, () {
        if (stopping) return;
        _consumed = true;
        if (_second) {
          _drag = true;
          widget.drag(true);
        } else {
          widget.right();
        }
      });
    } else {
      _release();
      if (_moving) _consumed = true;
      if (_points.length + 1 > _peak) _peak = _points.length + 1;
    }
    _lastTap = null;
    _points[e.pointer] = pos;
  }

  void _move(PointerMoveEvent e) {
    final prev = _points[e.pointer];
    if (prev == null) return;
    final pos = e.localPosition;
    _points[e.pointer] = pos;
    if (_points.length != _peak) return;
    var delta = pos - prev;
    if (_peak == 1) {
      if (_consumed && !_drag) return;
      if (!_moving) {
        delta = pos - _origin;
        if (delta.distance < 3) return;
        _moving = true;
        _hold?.cancel();
        if (_second && !_drag) {
          _drag = true;
          widget.drag(true);
        }
      }
      final gain =
          _drag ? 0.65 : (0.42 + delta.distance * 0.075).clamp(0.42, 1.25);
      final tools = widget.tools;
      final speed = tools?.linear == true ? 1.0 : gain.toDouble();
      widget.move(delta * speed * (tools?.sensitivity ?? 1.0), pos);
    } else if (_peak == 2) {
      final other = _points.entries.firstWhere((p) => p.key != e.pointer).value;
      final before = (prev - other).distance;
      final after = (pos - other).distance;
      if (before < 8 || after < 8) return;
      if (!_moving && delta.distance < 1) {
        _points[e.pointer] = prev;
        return;
      }
      _moving = true;
      widget.zoom(after / before, (pos + other) / 2, delta / 2);
    } else if (_peak == 3) {
      _scroll += delta.dy / 3;
      while (_scroll.abs() >= 8) {
        final direction = _scroll.sign.toInt();
        widget.scroll(widget.tools?.reverse == true ? -direction : direction);
        if (widget.tools?.inertia == true) {
          final recent = _lastScroll != null &&
              e.timeStamp - _lastScroll! < const Duration(milliseconds: 100);
          _scrollRun = recent && _scrollRun.sign == direction
              ? _scrollRun + direction : direction;
          _lastScroll = e.timeStamp;
        }
        _scroll -= direction * 8;
      }
    }
  }

  void _up(PointerUpEvent e) {
    if (_points.remove(e.pointer) == null) return;
    _release();
    if (_points.isEmpty && _peak == 3 && widget.tools?.inertia == true &&
        _scrollRun.abs() >= 3 && _lastScroll != null &&
        e.timeStamp - _lastScroll! < const Duration(milliseconds: 120)) {
      final count = _scrollRun.abs().clamp(1, 5);
      final direction = widget.tools?.reverse == true ? -_scrollRun.sign : _scrollRun.sign;
      _coast = Timer.periodic(const Duration(milliseconds: 55), (timer) {
        if (!mounted || widget.tools?.inertia != true || ModalRoute.of(context)?.isCurrent == false) {
          timer.cancel();
          return;
        }
        widget.scroll(direction);
        if (timer.tick >= count) timer.cancel();
      });
    }
    if (_points.isNotEmpty || _moving || _consumed) return;
    if (_peak == 2) {
      if (widget.tools?.middle == true && widget.middle != null) {
        widget.middle!();
      } else {
        widget.right();
      }
    } else if (_peak == 1) {
      // Dispatch immediately. The host sees two clicks at its own double-click cadence.
      widget.left();
      if (!_second) {
        _lastTap = e.timeStamp;
        _lastPosition = e.localPosition;
      }
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: (e) {
          if (_points.containsKey(e.pointer)) _cancel();
        },
        child: widget.child,
      );
}
