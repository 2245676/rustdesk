import 'dart:math' as math;
import 'package:flutter/material.dart';

class TouchTools extends ChangeNotifier {
  double sensitivity = 1;
  bool linear = false, middle = false, inertia = false, reverse = false;
  int lens = 0;
  bool _fastTap = false, _saving = false, _saveFailed = false;
  Future<void> Function(bool)? _saveFastTap;

  void initFastTap(ValueNotifier<bool> precision, bool enabled,
      Future<void> Function(bool) save) {
    _saveFastTap = save;
    _fastTap = enabled;
    precision.value = enabled;
  }

  Future<void> _setFastTap(ValueNotifier<bool> precision, bool enabled) async {
    final save = _saveFastTap;
    if (save == null || _saving) return;
    _saving = true;
    _saveFailed = false;
    precision.value = enabled;
    notifyListeners();
    try {
      await save(enabled);
      _fastTap = enabled;
    } catch (_) {
      _saveFailed = true;
    } finally {
      _saving = false;
      if (hasListeners) notifyListeners();
    }
  }

  void change(VoidCallback update) {
    update();
    notifyListeners();
  }

  void reset() => change(() {
        sensitivity = 1;
        linear = middle = inertia = reverse = false;
        lens = 0;
      });
}

Future<void> showTouchTools(BuildContext context, TouchTools tools,
        ValueNotifier<bool> precision, bool available) =>
    showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
            child: AnimatedBuilder(
                animation: Listenable.merge([tools, precision]),
                builder: (_, __) => SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(children: [
                            Expanded(
                                child: Text('触控与放大',
                                    style: Theme.of(ctx).textTheme.titleLarge)),
                            TextButton(
                                onPressed: tools._saving ? null : () {
                                  if (tools._fastTap) {
                                    tools._setFastTap(precision, false);
                                  }
                                  precision.value = false;
                                  tools.reset();
                                },
                                child: const Text('恢复默认')),
                            IconButton(
                                onPressed: () => Navigator.pop(ctx),
                                icon: const Icon(Icons.close))
                          ]),
                          const Text('放大镜仅本次会话生效，跟随电脑光标，不改变远端分辨率'),
                          const SizedBox(height: 10),
                          Wrap(spacing: 10, children: [
                            for (final n in [0, 2, 3, 4])
                              ChoiceChip(
                                  label: Text(n == 0 ? '关闭放大' : '$n 倍'),
                                  selected: tools.lens == n,
                                  onSelected: (_) =>
                                      tools.change(() => tools.lens = n))
                          ]),
                          const Divider(height: 24),
                          if (tools._saveFastTap != null)
                            SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('为这台电脑开启快速单击'),
                                subtitle: const Text(
                                    '开启后，本次和后续连接默认使用精细触控板。普通鼠标模式下，抬手即在光标处单击。'),
                                value: tools._fastTap,
                                onChanged: !tools._saving && (available || tools._fastTap)
                                    ? (v) => tools._setFastTap(precision, v)
                                    : null),
                          if (tools._saveFailed)
                            const Text('快速单击偏好保存失败，修改仅本次生效'),
                          SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('精细触控板'),
                              subtitle: Text(available
                                  ? '仅本次连接 · 单指移动，双击按住拖动，双指捏合，三指滚动'
                                  : '需普通鼠标控制电脑，关闭相对模式和虚拟鼠标'),
                              value: precision.value,
                              onChanged: available || precision.value
                                  ? (v) => precision.value = v
                                  : null),
                          if (precision.value && available) ...[
                            Text(
                                '指针灵敏度  ${(tools.sensitivity * 100).round()}%'),
                            Slider(
                                value: tools.sensitivity,
                                min: .5,
                                max: 2,
                                divisions: 15,
                                onChanged: (v) =>
                                    tools.change(() => tools.sensitivity = v)),
                            SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('匀速移动'),
                                subtitle: const Text('关闭时慢移精调、快移加速'),
                                value: tools.linear,
                                onChanged: (v) =>
                                    tools.change(() => tools.linear = v)),
                            SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('双指轻点改为中键'),
                                subtitle: const Text('默认右键，单指长按仍为右键'),
                                value: tools.middle,
                                onChanged: (v) =>
                                    tools.change(() => tools.middle = v)),
                            SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('反转三指滚动方向'),
                                value: tools.reverse,
                                onChanged: (v) =>
                                    tools.change(() => tools.reverse = v)),
                            SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('惯性滚动'),
                                subtitle: const Text('快速三指滑动后短暂续滚，轻触可停'),
                                value: tools.inertia,
                                onChanged: (v) =>
                                    tools.change(() => tools.inertia = v)),
                          ]
                        ])))));

class CursorLens extends StatelessWidget {
  const CursorLens({super.key, required this.point, required this.factor});
  final Offset point;
  final int factor;
  @override
  Widget build(BuildContext context) =>
      IgnorePointer(child: LayoutBuilder(builder: (_, bounds) {
        final area = bounds.biggest;
        if (factor < 2 || !area.contains(point) || area.shortestSide < 96) {
          return const SizedBox.shrink();
        }
        final side = math.min(146.0, area.shortestSide * .44);
        final half = side / 2;
        final center = Offset(
            point.dx < area.width / 2 ? area.width - half - 10 : half + 10,
            half + 10);
        return Stack(children: [
          Positioned(
              left: center.dx - half,
              top: center.dy - half,
              child: RawMagnifier(
                  size: Size.square(side),
                  magnificationScale: factor.toDouble(),
                  focalPointOffset: point - center,
                  decoration: const MagnifierDecoration(
                      shape: CircleBorder(
                          side: BorderSide(color: Colors.white, width: 2)),
                      shadows: [
                        BoxShadow(blurRadius: 10, color: Colors.black45)
                      ]),
                  child: const Center(
                      child: Icon(Icons.add,
                          color: Color(0xff00bfff),
                          size: 16,
                          shadows: [
                        Shadow(color: Colors.black, blurRadius: 2)
                      ]))))
        ]);
      }));
}
