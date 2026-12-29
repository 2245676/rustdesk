import 'package:flutter/material.dart';
import '../../common/remote_text.dart';
import 'package:flutter/services.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../models/platform_model.dart';
import '../connection_insights.dart';
import '../link_service.dart';
import '../link_tools.dart';
import '../session_link.dart';
import '../smart_store.dart';
import '../widgets/scene_panel.dart';
import '../widgets/profile_transfer.dart';
import 'network_diagnostics_page.dart';

class SmartConnectionPage extends StatefulWidget {
  const SmartConnectionPage({super.key, this.peer, this.link});
  final String? peer;
  final SessionLink? link;

  @override
  State<SmartConnectionPage> createState() => _SmartConnectionPageState();
}

class _SmartConnectionPageState extends State<SmartConnectionPage> {
  late final String? _device =
      widget.peer == null ? null : SmartStore.key(widget.peer!);
  late String _current =
      widget.peer == null ? '' : SmartStore.setting(widget.peer!);
  bool _busy = false;
  NetworkKind _network = NetworkKind.unknown;

  @override
  void initState() {
    super.initState();
    if (widget.peer != null && widget.link == null) {
      LinkService.network().then((value) {
        if (mounted) setState(() => _network = value);
      });
    }
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
          context: context,
          builder: (ctx) =>
              AlertDialog(title: Text(title), content: Text(body), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('确认'))
              ])) ??
      false;

  Future<void> _run(Future<void> Function() action, String done) async {
    if (_busy || !mounted) return;
    setState(() => _busy = true);
    var message = done;
    try {
      await action();
    } catch (_) {
      message = '操作未完成，请检查会话状态后重试';
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  Future<void> _relay(bool forced) async {
    if (!await _confirm(
        forced ? '允许尝试直连？' : '启用强制中继？',
        forced
            ? '仅更改这台设备下次连接的设置。直连时双方可能看到彼此的网络地址，失败仍可回退中继。'
            : '这台设备将跳过直连尝试，可能增加延迟和中继流量。')) return;
    await _run(() async {
      final id = widget.peer!;
      bind.mainSetPeerOptionSync(
          id: id,
          key: kOptionForceAlwaysRelay,
          value: bool2option(kOptionForceAlwaysRelay, !forced));
      if (SmartStore.forced(id) == forced) throw StateError('Unchanged');
    }, '设置已保存，下次连接生效');
  }

  Widget _diagnosis(LinkSummary summary) {
    final forced = SmartStore.forced(widget.peer!);
    final tips = routeAdvice(
        forced: forced,
        webSocket: mainGetBoolOptionSync(kOptionAllowWebSocket),
        webRtc: mainGetLocalBoolOptionSync(kOptionEnableWebrtc),
        disableUdp: bind.mainGetOptionSync(key: kOptionDisableUdp) == 'Y',
        summary: summary,
        direct: widget.link?.trace.direct);
    final networkAllowed = !bind.isDisableSettings() &&
        bind.mainGetBuildinOption(key: kOptionHideNetworkSetting) != 'Y' &&
        bind.mainGetBuildinOption(key: kOptionHideServerSetting) != 'Y';
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('路径诊断', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(tips.isEmpty
                      ? '暂未发现明显的路径配置问题。实际直连需要双方网络支持。'
                      : tips.join('\n')),
                  if (widget.link != null && forced)
                    const Text('如需改动，请断开后在设备菜单中操作。'),
                  Wrap(spacing: 6, children: [
                    if (networkAllowed)
                      TextButton(
                          onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      const NetworkDiagnosticsPage())),
                          child: const Text('网络诊断中心')),
                    if (widget.link == null &&
                        !bind.isDisableSettings() &&
                        !isOptionFixed(kOptionForceAlwaysRelay))
                      TextButton(
                          onPressed: _busy ? null : () => _relay(forced),
                          child: Text(forced ? '允许尝试直连' : '启用强制中继'))
                  ])
                ])));
  }

  Widget _performance(LinkSummary summary) {
    final labels = RemoteText.current;
    final colors = Theme.of(context).colorScheme;
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('性能报告 · ${summary.rows.length} 次尝试',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              if (summary.rows.isEmpty)
                const Text('结束连接后，这里会显示首帧耗时、帧率、延迟和路径。')
              else ...[
                Wrap(spacing: 12, runSpacing: 8, children: [
                  for (final item in [
                    ('直连率', summary.directRate, '%'),
                    ('平均延迟', summary.delay, ' ms'),
                    ('平均帧率', summary.fps, ' FPS'),
                    ('平均抖动', summary.jitter, ' ms'),
                    ('首帧均值', summary.first, ' ms'),
                    ('连接中断', summary.drops, ' 次')
                  ])
                    SizedBox(
                        width: 112,
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.$1,
                                  style: Theme.of(context).textTheme.bodySmall),
                              Text(
                                  item.$2 == null
                                      ? '—'
                                      : labels.metrics('${item.$2}${item.$3}'),
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleLarge
                                      ?.copyWith(color: colors.primary)),
                            ]))
                ]),
                const SizedBox(height: 10),
                Text(
                    '已出画面 ${summary.ready.length} 次 · 未出画面 ${summary.rows.length - summary.ready.length} 次（含取消）\n直连率和各项均值只统计已出画面且有相应数据的会话。'),
              ],
              const SizedBox(height: 8),
              const Text('本机最多保存最近 100 次尝试，设备以代号显示。清除记录会重置历史推荐依据，保留已选方案。'),
              if (summary.rows.isNotEmpty)
                Wrap(children: [
                  TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _run(
                              () => Clipboard.setData(
                                  ClipboardData(text: labels.metrics(summary.report))),
                              '已复制脱敏报告'),
                      icon: const Icon(Icons.copy, size: 18),
                      label: const Text('复制报告')),
                  TextButton(
                      onPressed: _busy
                          ? null
                          : () async {
                              if (await _confirm(
                                  '清除连接记录？',
                                  _device == null
                                      ? '将删除本机全部性能记录。'
                                      : '将仅删除这台设备的性能记录。')) {
                                await _run(
                                    () => SmartStore.clear(_device), '记录已清除');
                              }
                            },
                      child: const Text('清除记录'))
                ])
            ])));
  }

  @override
  Widget build(BuildContext context) {
    final labels = RemoteText.current;
    final rows = SmartStore.history
        .where((r) => _device == null || r.device == _device)
        .toList();
    final summary = LinkSummary(rows);
    final link = widget.link;
    final network = link?.meter.network ?? _network;
    return Scaffold(
        appBar: AppBar(title: Text(widget.peer == null ? '连接历史与性能报告' : '智能连接')),
        body: SafeArea(
            child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                itemCount: 1 + rows.length,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_device != null) ...[
                            Text('当前环境 · ${network.label}   推荐仅参考同类网络'),
                            ScenePanel(
                                labels: labels,
                                current: _current,
                                quality: link?.trace.quality,
                                recommendation: Recommendation.forPeer(
                                    rows, _device!,
                                    network: network,
                                    liveDelay: link?.delay,
                                    liveJitter: link?.jitter),
                                choose: _busy || bind.isDisableSettings()
                                    ? null
                                    : (value) => _run(() async {
                                          _current = await SmartStore.apply(
                                              widget.peer!, link, value);
                                        }, '已保存，仅对此设备生效')),
                            _diagnosis(summary),
                            if (link == null && !bind.isDisableSettings())
                              ProfileTransfer(peer: widget.peer!, onRestored: () =>
                                  setState(() => _current = SmartStore.setting(widget.peer!))),
                          ] else
                            const Padding(
                                padding: EdgeInsets.all(10),
                                child: Text(
                                    '从设备菜单或远控中的「连接分析」进入智能连接，可单独设置场景和查看建议。')),
                          _performance(summary),
                        ]);
                  }
                  final row = rows[index - 1];
                  return Card(
                      child: ListTile(
                          title: Text(row.label),
                          subtitle: Text(labels.metrics(row.description,
                              keepTogether: true)),
                          trailing: Icon(row.interrupted
                              ? Icons.link_off
                              : row.connected
                                  ? Icons.check_circle_outline
                                  : Icons.remove_circle_outline)));
                })));
  }
}
