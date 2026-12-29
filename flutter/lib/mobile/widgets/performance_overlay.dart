import 'dart:math' as math;
import 'dart:ui' show FrameTiming;
import 'package:flutter/material.dart';
import '../../common/remote_text.dart';
import '../link_tools.dart';
import '../session_link.dart';

// Keep the monitor below the keyboard row and reserve its bottom corner while
// either of the two tools that normally use the top corners is open.
const _monitorSpace = 160.0;

class MobileMonitor extends StatelessWidget {
  const MobileMonitor({super.key, required this.child, required this.lower});
  final Widget child;
  final bool lower;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, box) {
        final height = lower ? math.min(_monitorSpace, box.maxHeight / 2)
            : _monitorSpace;
        return IgnorePointer(
            child: Align(
                alignment: lower ? Alignment.bottomRight : Alignment.topRight,
                child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: height),
                    child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: SizedBox(width: 200, child: child))))));
      });
}

class LinkOverlay extends StatefulWidget {
  const LinkOverlay({super.key, required this.link, required this.labels,
      this.monitorVisible = false});
  final bool monitorVisible;
  final SessionLink link;
  final RemoteText labels;
  @override
  State<LinkOverlay> createState() => _LinkOverlayState();
}

class _LinkOverlayState extends State<LinkOverlay> {
  Alignment anchor = const Alignment(-.92, -.85);
  bool compact = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addTimingsCallback(_timings);
  }

  void _timings(List<FrameTiming> timings) {
    if (timings.isNotEmpty) {
      widget.link.rasterSample(timings.last.rasterDuration.inMicroseconds);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeTimingsCallback(_timings);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final meter = link.meter;
    return AnimatedBuilder(
        animation: meter,
        builder: (context, _) {
          if (!meter.show) return const SizedBox.shrink();
          final fps = meter.points.lastOrNull?.fps;
          final path = link.trace.direct == null
              ? '连接中'
              : link.trace.direct!
                  ? '直连'
                  : '中继';
          final panel = LayoutBuilder(builder: (context, box) {
            final width = math.min(box.maxWidth, compact ? 164.0 : 222.0);
            final small = compact || box.maxHeight < 144;
            return Align(
                alignment: anchor,
                child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (e) => setState(() {
                          final x = anchor.x +
                              2 *
                                  e.delta.dx /
                                  math.max(1, box.maxWidth - width);
                          final y = anchor.y +
                              2 *
                                  e.delta.dy /
                                  math.max(
                                      1, box.maxHeight - (small ? 36 : 164));
                          anchor = Alignment(x.clamp(-1, 1).toDouble(),
                              y.clamp(-1, 1).toDouble());
                        }),
                    onTap: () => setState(() => compact = !compact),
                    child: Material(
                        color: const Color(0xe1192334),
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                            width: width,
                            child: Padding(
                                padding: const EdgeInsets.fromLTRB(10, 5, 6, 7),
                                child: DefaultTextStyle(
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white,
                                        height: 1.5),
                                    child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: SizedBox(
                                            width: small ? 148 : 205,
                                            child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(children: [
                                                    Expanded(
                                                        child: FittedBox(
                                                          alignment: Alignment.centerLeft,
                                                          fit: BoxFit.scaleDown,
                                                          child: Text(
                                                            widget.labels.metrics(
                                                                '${link.delay ?? "—"} ms   ${fps ?? "—"} FPS'),
                                                            style: const TextStyle(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold),
                                                            maxLines: 1))),
                                                    GestureDetector(
                                                        behavior:
                                                            HitTestBehavior
                                                                .opaque,
                                                        onTap: () => meter
                                                            .setPanel(false),
                                                        child: const Padding(
                                                            padding:
                                                                EdgeInsets.all(
                                                                    5),
                                                            child: Icon(
                                                                Icons.close,
                                                                size: 16,
                                                                color: Colors
                                                                    .white)))
                                                  ]),
                                                  if (!small) ...[
                                                    FittedBox(
                                                        fit: BoxFit.scaleDown,
                                                        child: Text(
                                                            '解码 ${link.decodeTime} · 渲染 ${link.rasterTime} · 准备 ${link.prepareTime} ${widget.labels.ms}')),
                                                    FittedBox(
                                                        fit: BoxFit.scaleDown,
                                                        child: Text(widget.labels.metrics(
                                                            '建链 ${link.channelMs ?? "—"} · 登录 ${link.loginDuration ?? "—"} · 首帧 ${link.frameMs ?? "—"} ms'))),
                                                    Text(
                                                        '${meter.network.label} · $path · ${link.trace.codec}',
                                                        maxLines: 1),
                                                    FittedBox(
                                                      fit: BoxFit.scaleDown,
                                                      child: Text(
                                                        '↓ ${widget.labels.speedValue(meter.speed)} · ${widget.labels.metrics(volume(meter.bytes))}',
                                                        maxLines: 1)),
                                                    const SizedBox(height: 5),
                                                    CustomPaint(
                                                        size:
                                                            const Size(198, 32),
                                                        painter: _Trend(List.of(
                                                            meter.points))),
                                                    const Row(children: [
                                                      Text('延迟  ',
                                                          style: TextStyle(
                                                              color: Color(
                                                                  0xff63d9ff))),
                                                      Text('帧率  ',
                                                          style: TextStyle(
                                                              color: Color(
                                                                  0xff95eaae))),
                                                      Text('最近 30 次采样'),
                                                    ]),
                                                    if (meter.saving)
                                                      const Text(
                                                          '已达流量阈值 · 均衡画质限流'),
                                                    if (meter.notice.isNotEmpty)
                                                      Text(meter.notice,
                                                          maxLines: 2)
                                                  ]
                                                ])))))))));
          });
          if (!widget.monitorVisible) return SafeArea(child: panel);
          return SafeArea(child: LayoutBuilder(builder: (context, area) {
            final inset = area.maxWidth >= 442
                ? const EdgeInsets.only(right: 216)
                : EdgeInsets.only(bottom: math.min(_monitorSpace, area.maxHeight / 2));
            return Padding(padding: inset, child: panel);
          }));
        });
  }
}

class _Trend extends CustomPainter {
  _Trend(this.values);
  final List<LinkPoint> values;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()..color = Colors.white24;
    for (final y in [0.0, size.height / 2, size.height]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), pen);
    }
    void plot(int? Function(LinkPoint) getValue, Color color, int top) {
      pen
        ..color = color
        ..strokeWidth = 1.8;
      Offset? last;
      for (int i = 0; i < values.length; i++) {
        final value = getValue(values[i]);
        if (value == null) {
          last = null;
          continue;
        }
        final point = Offset(size.width * (30 - values.length + i) / 29,
            size.height * (1 - value.clamp(0, top) / top));
        if (last != null) canvas.drawLine(last, point, pen);
        last = point;
      }
    }

    plot((p) => p.delay, const Color(0xff63d9ff), 300);
    plot((p) => p.fps, const Color(0xff95eaae), 60);
  }

  @override
  bool shouldRepaint(_Trend oldDelegate) => true;
}
