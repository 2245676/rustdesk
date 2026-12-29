import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

const floatingColors = [
  Color(0xff185adb),
  Color(0xff0f766e),
  Color(0xff7e3dc6),
  Color(0xffb34413),
  Color(0xff1e293b)
];

enum FloatingMode { tap, hold, repeat }

class FloatingActionKey {
  const FloatingActionKey(this.name, this.icon, this.press, {this.hold});
  final String name;
  final IconData icon;
  final VoidCallback press;
  final ValueChanged<bool>? hold;

  // A layout cannot inject commands or pick up a new action after a reorder.
  static String reference(String type, String name, String value) =>
      const Uuid().v5(Uuid.NAMESPACE_URL,
          base64Encode(utf8.encode(jsonEncode([type, name, value]))));
}

class FloatingKeySpec {
  FloatingKeySpec(this.ref, this.x, this.y);
  final String ref;
  double x, y;
  double size = 56;
  double opacity = .8;
  int color = 0;
  FloatingMode mode = FloatingMode.tap;

  Map<String, Object> toJson() => {
        'ref': ref,
        'x': x,
        'y': y,
        'size': size,
        'opacity': opacity,
        'color': color,
        'mode': mode.index,
      };

  factory FloatingKeySpec.fromJson(Map<String, dynamic> data) {
    double number(String key, double min, double max) =>
        (data[key] as num).clamp(min, max).toDouble();
    return FloatingKeySpec(
        data['ref'] as String, number('x', 0, 1), number('y', 0, 1))
      ..size = number('size', 44, 96)
      ..opacity = number('opacity', .25, 1)
      ..color = (data['color'] as int).clamp(0, floatingColors.length - 1)
      ..mode = FloatingMode.values[data['mode'] as int];
  }
}

class FloatingLayouts {
  bool enabled = false;
  int slot = 0;
  final _layouts = <String, List<FloatingKeySpec>>{};

  int count(int index, Orientation orientation) =>
      _layouts['$index-${orientation.name}']?.length ?? 0;

  List<FloatingKeySpec> keys(Orientation orientation) =>
      _layouts.putIfAbsent('$slot-${orientation.name}', () => []);

  String encode() =>
      jsonEncode({'enabled': enabled, 'slot': slot, 'layouts': _layouts});

  static FloatingLayouts decode(String raw) {
    if (raw.isEmpty) return FloatingLayouts();
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final value = FloatingLayouts()
        ..enabled = data['enabled'] as bool
        ..slot = (data['slot'] as int).clamp(0, 2);
      for (final entry in (data['layouts'] as Map<String, dynamic>).entries) {
        value._layouts[entry.key] = (entry.value as List)
            .map((e) => FloatingKeySpec.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      return value;
    } catch (e) {
      debugPrint('Invalid floating layout: ${e.runtimeType}');
      return FloatingLayouts();
    }
  }
}

// The Scaffold already excludes the bottom toolbar and the soft keyboard.
// Give the top key bar its actual wrapped height before positioning the keys.
class FloatingKeyViewport extends StatelessWidget {
  const FloatingKeyViewport(
      {super.key, required this.toolbar, required this.layer});
  final Widget toolbar;
  final Widget layer;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, box) {
        return Column(children: [
          ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight),
              child: toolbar),
          Expanded(child: layer),
        ]);
      });
}

class FloatingKeyLayer extends StatelessWidget {
  const FloatingKeyLayer(
      {super.key,
      required this.keys,
      required this.actions,
      this.onChange,
      this.onEdit});
  final List<FloatingKeySpec> keys;
  final Map<String, FloatingActionKey> actions;
  final VoidCallback? onChange;
  final ValueChanged<FloatingKeySpec>? onEdit;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (onEdit == null && box.biggest.shortestSide < 44) {
          return const SizedBox.shrink();
        }
        return Stack(fit: StackFit.expand, children: [
          for (final spec in keys)
            if (actions.containsKey(spec.ref)) _positioned(spec, box),
        ]);
      });

  Widget _positioned(FloatingKeySpec spec, BoxConstraints box) {
    final action = actions[spec.ref]!;
    final size = math.min(spec.size, box.biggest.shortestSide);
    final width = box.maxWidth - size;
    final height = box.maxHeight - size;
    final button = DecoratedBox(
      decoration: BoxDecoration(
        color: floatingColors[spec.color].withOpacity(spec.opacity),
        borderRadius: BorderRadius.circular(size * .3),
        border: Border.all(color: Colors.white60),
      ),
      child: Padding(
          padding: const EdgeInsets.all(4),
          child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(action.icon, color: Colors.white, size: size * .43),
                SizedBox(
                    width: size - 8,
                    child: Text(action.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: size * .21,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.none))),
              ]))),
    );
    return Positioned(
        key: ObjectKey(spec),
        left: spec.x * width,
        top: spec.y * height,
        width: size,
        height: size,
        child: Semantics(
            button: true,
            label: action.name,
            child: onEdit == null
                ? _LiveKey(action: action, mode: spec.mode, child: button)
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onEdit!(spec),
                    onPanUpdate: (event) {
                      if (width > 0) {
                        spec.x =
                            (spec.x + event.delta.dx / width).clamp(0.0, 1.0);
                      }
                      if (height > 0) {
                        spec.y =
                            (spec.y + event.delta.dy / height).clamp(0.0, 1.0);
                      }
                      onChange!();
                    },
                    child: button)));
  }
}

class _LiveKey extends StatefulWidget {
  const _LiveKey(
      {required this.action, required this.mode, required this.child});
  final FloatingActionKey action;
  final FloatingMode mode;
  final Widget child;

  @override
  State<_LiveKey> createState() => _LiveKeyState();
}

class _LiveKeyState extends State<_LiveKey> with WidgetsBindingObserver {
  int? _pointer;
  Timer? _repeat;
  ValueChanged<bool>? _release;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _stop() {
    _repeat?.cancel();
    _release?.call(false);
    _release = null;
    _pointer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _pointer != null) setState(_stop);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.mode == FloatingMode.tap || widget.action.hold == null) {
      return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.action.press,
          child: widget.child);
    }
    void end(PointerEvent event) {
      if (event.pointer == _pointer) setState(_stop);
    }

    return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (_pointer != null) return;
          setState(() => _pointer = event.pointer);
          if (widget.mode == FloatingMode.hold) {
            _release = widget.action.hold;
            _release!(true);
          } else {
            widget.action.press();
            _repeat = Timer.periodic(const Duration(milliseconds: 125),
                (_) => widget.action.press());
          }
        },
        onPointerCancel: end,
        onPointerUp: end,
        child: AnimatedScale(
            scale: _pointer == null ? 1 : .9,
            duration: const Duration(milliseconds: 80),
            child: widget.child));
  }
}
