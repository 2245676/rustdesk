import 'package:flutter/material.dart';
import '../../common/remote_text.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../models/platform_model.dart';
import '../network_diagnostics.dart';
import '../link_service.dart';
import '../link_tools.dart';
import '../pages/usage_page.dart';
import '../pages/smart_connection_page.dart';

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
  bool? _lowLatency;
  bool _saving = false;
  String? _quality;

  @override
  void initState() {
    super.initState();
    _loadMode();
  }

  Future<void> _loadMode() async {
    final id = gFFI.sessionId;
    final quality = await bind.sessionGetImageQuality(sessionId: id);
    final mode =
        await bind.sessionGetFlutterOption(sessionId: id, k: 'xn-low-latency');
    if (mounted) {
      setState(() {
        _quality = quality;
        _lowLatency = mode == 'Y';
      });
    }
  }

  Future<void> _setMode(bool value) async {
    setState(() => _saving = true);
    try {
      await bind.sessionSetFlutterOption(
          sessionId: gFFI.sessionId, k: 'xn-low-latency', v: value ? 'Y' : '');
      if (!mounted) return;
      _lowLatency = value;
      if (!value) {
        final link = gFFI.ffiModel.androidSessionLink;
        link?.resolution.enabled = false;
        link?.onProfile?.call();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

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

  Widget _line(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Expanded(child: Text(label)),
        Flexible(child: Text(value, textAlign: TextAlign.end)),
      ]));

  @override
  Widget build(BuildContext context) {
    final monitor = gFFI.qualityMonitorModel;
    final labels = RemoteText.current;
    String milliseconds(int? ms) => ms == null ? '—' : '$ms ${labels.ms}';
    String elapsed(int? end, int? start) =>
        milliseconds(end == null || start == null || end < start ? null : end - start);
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
              _line('网络环境', link.meter.network.label),
              _line('本次接收', labels.metrics(volume(link.meter.bytes))),
              _line('往返延迟', milliseconds(link.delay)),
              _line('延迟抖动（最近 20 次以内）', milliseconds(link.jitter)),
              _line('接收速度', ready ? labels.speedValue(data.speed ?? '—') : '—'),
              _line(
                  '目标码率',
                  ready && data.targetBitrate != null
                      ? labels.metrics('${data.targetBitrate} kbps')
                      : '—'),
              _line(
                  '编码 / 帧率',
                  ready
                      ? labels.metrics('${data.codecFormat ?? '—'} · ${data.fps ?? '—'} FPS')
                      : '—'),
              const Divider(),
              _line('第 ${link.attempts} 次连接 · 首帧总耗时', milliseconds(link.frameMs)),
              _line('建立通道', milliseconds(link.channelMs)),
              _line('登录（含等待确认）', milliseconds(link.loginDuration)),
              _line('登录后等待首帧', elapsed(link.frameMs, link.loginMs)),
              _line('首图回调至界面提交', elapsed(link.submittedMs, link.frameMs)),
              _line('最近解码方式 / 分辨率', '${link.decoder} ${link.decodedSize}'.trim()),
              _line('视频解码（含格式转换）', '${link.decodeTime} ${labels.ms}'),
              _line('画面准备（像素转图像）', '${link.prepareTime} ${labels.ms}'),
              _line('其中像素复制', '${link.copyTime} ${labels.ms}'),
              _line('本轮完成的图像', '${link.imagesReady} 帧'),
              _line('界面渲染（光栅化）', '${link.rasterTime} ${labels.ms}'),
              const Text('各段独立采样，约每秒更新。像素复制已计入画面准备。往返延迟与单向传输耗时不同，电脑采集和编码耗时需在电脑端测量。图像准备完成不代表屏幕已刷新。'),
              const Divider(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('实时性能面板'),
                subtitle: const Text('本次连接 · 拖动定位，轻点折叠或展开'),
                value: link.meter.show,
                onChanged: (v) => setState(() => link.meter.setPanel(v)),
              ),
              if (!bind.isDisableSettings()) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('智能异常恢复'),
                  subtitle: const Text('所有设备 · 等待画面过久先刷新，已收到过视频且连续 18 秒无响应时尝试重连'),
                  value: link.meter.recover,
                  onChanged: _saving ? null : (value) async {
                    setState(() => _saving = true);
                    try {
                      await LinkService.setRecovery(value);
                    } catch (_) {
                      showToast('无法保存恢复设置');
                    } finally {
                      if (mounted) setState(() => _saving = false);
                    }
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('流量统计与省流'),
                  subtitle: Text(link.meter.saving ? '已触发省流 · 仅均衡画质生效' : '查看日月用量和提醒值'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const UsagePage())),
                ),
              ],
              if (link.meter.notice.isNotEmpty) Text(link.meter.notice),
              Wrap(children: [
                TextButton(onPressed: link.loginMs == null ? null :
                    () => LinkService.refresh(link), child: const Text('刷新画面')),
                TextButton(onPressed: link.loginMs == null ? null : () {
                  Navigator.pop(context);
                  if (identical(model.androidSessionLink, link)) {
                    model.reconnect(gFFI.dialogManager, gFFI.sessionId, false);
                  }
                }, child: const Text('重新连接')),
              ]),
              if (!bind.isDisableSettings() && link.peer.isNotEmpty)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('智能连接'),
                  subtitle: const Text('一键优化、场景、路径诊断和历史报告'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => SmartConnectionPage(peer: link.peer, link: link)));
                    if (mounted) _loadMode();
                  },
                ),
              if (link.setting.isNotEmpty)
                const Text('场景在均衡画质下接管帧率和画质，恢复原设置后可调整低延迟开关。')
              else
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('智能画质 · 低延迟'),
                subtitle: Text(_quality != 'balanced'
                    ? '请先在显示设置中选择均衡画质，手动设置优先'
                    : link.latencyFps == null
                        ? '根据延迟和抖动调整码率与帧率，记住这台设备的选择'
                        : labels.metrics('自适应中 · 当前网络上限 ${link.latencyFps} FPS')),
                value: _lowLatency == true,
                onChanged: _saving ||
                        _lowLatency == null ||
                        (_quality != 'balanced' && _lowLatency != true)
                    ? null
                    : _setMode,
              ),
              if (link.setting.isEmpty && _lowLatency == true && _quality == 'balanced')
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('弱网自动调整远端分辨率'),
                  subtitle: const Text('仅本次连接。会改变电脑显示分辨率，网络恢复后还原。'),
                  value: link.resolution.enabled,
                  onChanged: model.keyboard && model.pi.resolutions.length > 1
                      ? (v) => setState(() {
                            link.resolution.enabled = v;
                            if (!v) link.onProfile?.call();
                          })
                      : null,
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('精细触控板'),
                subtitle: Text(model.touchMode ||
                        model.virtualMouseMode.showVirtualMouse ||
                        model.isPeerMobile ||
                        gFFI.inputModel.relativeMouseMode.value
                    ? '仅在普通鼠标模式下控制电脑时生效，请关闭虚拟鼠标和相对模式'
                    : '本次连接 · 慢移精调，双击后按住拖动，双指轻点右键、捏合缩放，三指滚动'),
                value: link.precision.value,
                onChanged: model.keyboard && !model.viewOnly
                    ? (v) => setState(() => link.precision.value = v)
                    : null,
              ),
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
