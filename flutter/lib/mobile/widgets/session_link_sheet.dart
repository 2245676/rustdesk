import 'package:flutter/material.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../models/platform_model.dart';
import '../network_diagnostics.dart';

Future<void> showSessionLink(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _LinkSheet(),
    );

class _LinkSheet extends StatefulWidget {
  const _LinkSheet();

  @override
  State<_LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends State<_LinkSheet> {
  bool _busy = false;
  String? _result;

  Future<void> _probe() async {
    setState(() {
      _busy = true;
      _result = null;
    });
    try {
      final socks = await bind.mainGetSocks();
      if (!mounted) return;
      final server =
          bind.mainGetOptionSync(key: 'custom-rendezvous-server').trim();
      if (socks.isNotEmpty && socks.first.isNotEmpty ||
          bind.mainGetOptionSync(key: kOptionDisableUdp) == 'Y') {
        _result = '已设置代理或禁用 UDP，跳过探测';
      } else if (server.isEmpty) {
        _result = '仅探测已配置的自建 ID 服务器';
      } else {
        _result = await probeSessionUdp(server, () => mounted);
      }
    } catch (_) {
      _result = '探测失败，请用网络诊断中心检查服务器地址和网络';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _ms(int? ms) => ms == null ? '—' : '$ms ms';
  String _span(int? end, int? start) =>
      _ms(end == null || start == null || end < start ? null : end - start);

  Widget _line(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Expanded(child: Text(label)),
        Flexible(child: Text(value, textAlign: TextAlign.end)),
      ]));

  @override
  Widget build(BuildContext context) {
    final monitor = gFFI.qualityMonitorModel;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: AnimatedBuilder(
          animation: monitor,
          builder: (context, _) {
            final model = gFFI.ffiModel;
            final link = model.androidSessionLink;
            if (link == null) return const Text('会话已结束');
            final data = monitor.data;
            final ready = link.frameMs != null;
            final route = model.direct == true ? '直连' : '中继';
            final stream = model.cachedPeerData.streamType;
            return Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(
                    child: Text('连接分析',
                        style: Theme.of(context).textTheme.titleLarge)),
                IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context)),
              ]),
              _line(
                  '当前路径', link.channelMs == null ? '连接中' : '$route · $stream'),
              _line('往返延迟', _ms(link.delay)),
              _line('延迟抖动（最近 20 次以内）', _ms(link.jitter)),
              _line('接收速度', ready ? data.speed ?? '—' : '—'),
              _line(
                  '编码 / 帧率',
                  ready
                      ? '${data.codecFormat ?? '—'} · ${data.fps ?? '—'} FPS'
                      : '—'),
              const Divider(),
              _line('第 ${link.attempts} 次连接 · 首帧总耗时', _ms(link.frameMs)),
              _line('建立通道', _ms(link.channelMs)),
              _line('登录（含等待确认）', _span(link.loginMs, link.channelMs)),
              _line('登录后等待首帧', _span(link.frameMs, link.loginMs)),
              const Divider(),
              const Text('均衡模式下，持续高延迟或抖动时会降低帧率上限，网络恢复后自动放宽。'),
              TextButton(
                  onPressed: _busy ? null : _probe,
                  child: Text(_busy ? '探测中…' : '探测 ID 服务器 UDP（5 次）')),
              if (_result != null) Text(_result!),
              Text('探测超时仅反映到 ID 服务器的 UDP 响应，无法代表远控会话丢包率。',
                  style: Theme.of(context).textTheme.bodySmall),
            ]);
          },
        ),
      ),
    );
  }
}
