import 'dart:convert';

import 'package:flutter/material.dart';
import '../../common/remote_text.dart';
import 'package:flutter/services.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../models/platform_model.dart';
import '../network_diagnostics.dart';

class NetworkDiagnosticsPage extends StatefulWidget {
  const NetworkDiagnosticsPage({super.key});

  @override
  State<NetworkDiagnosticsPage> createState() => _NetworkDiagnosticsPageState();
}

class _NetworkDiagnosticsPageState extends State<NetworkDiagnosticsPage> {
  List<NetworkCheck> _rows = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      final status = jsonDecode(await bind.mainGetConnectStatus());
      final socks = await bind.mainGetSocks();
      String option(String key) => bind.mainGetOptionSync(key: key).trim();
      if (!mounted) return;
      _rows = await DiagnosticConfig(
        id: option('custom-rendezvous-server'),
        relay: option('relay-server'),
        api: option('api-server'),
        key: option('key'),
        wsPort: option('websocket-port'),
        ws: mainGetBoolOptionSync(kOptionAllowWebSocket),
        webrtc: mainGetLocalBoolOptionSync(kOptionEnableWebrtc),
        proxy: socks.isNotEmpty && socks.first.isNotEmpty,
        registration: status['status_num'] as int,
        sharing: gFFI.serverModel.isStart,
        disableUdp: option(kOptionDisableUdp) == 'Y',
      ).run();
    } catch (e) {
      _rows = [
        const NetworkCheck('检测未完成', '请返回设置核对服务器配置后重试', CheckState.failed)
      ];
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy() async {
    final report =
        ['XNRemote · 网络诊断', ...diagnosticAdvice(_rows),
          for (final row in _rows) row.report].join('\n');
    await Clipboard.setData(ClipboardData(text: RemoteText.current.metrics(report)));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已复制报告，不包含地址、设备 ID 和公钥')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = RemoteText.current;
    final issues = _rows
        .where((e) =>
            e.state == CheckState.failed || e.state == CheckState.warning)
        .length;
    final measured = _rows.where((e) => e.ms != null).length;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('网络诊断中心'), actions: [
        IconButton(
            onPressed: _busy ? null : _copy,
            icon: const Icon(Icons.copy),
            tooltip: '复制脱敏报告')
      ]),
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(16), children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
              color: colors.primary.withOpacity(.09),
              borderRadius: BorderRadius.circular(18)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                _busy
                    ? '正在检测服务器…'
                    : issues > 0
                        ? '$issues 项需要关注'
                        : measured == 0
                            ? '已读取本机状态'
                            : '已测项目未发现异常',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(_busy
                ? '仅探测已配置的服务器，不修改网络设置。'
                : '本次 $measured 项探测成功。握手耗时包含解析和建连，不代表远控延迟。请在会话中查看实际连接质量。'),
            const SizedBox(height: 14),
            if (_busy)
              const LinearProgressIndicator()
            else
              FilledButton.icon(
                  onPressed: _run,
                  icon: const Icon(Icons.refresh),
                  label: const Text('重新检测')),
          ]),
        ),
        const SizedBox(height: 10),
        if (!_busy)
          Card(child: ListTile(
            title: const Text('智能诊断 · 建议'),
            subtitle: Text(diagnosticAdvice(_rows).join('\n\n')),
          )),
        if (!_busy)
          for (final row in _rows) _checkTile(row, labels),
      ])),
    );
  }

  Widget _checkTile(NetworkCheck row, RemoteText labels) {
    final (icon, color) = switch (row.state) {
      CheckState.ok => (Icons.check_circle_outline, Colors.teal),
      CheckState.info => (Icons.info_outline, Colors.blue),
      CheckState.warning => (Icons.warning_amber_rounded, Colors.orange),
      CheckState.failed => (Icons.error_outline, Colors.red),
    };
    return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        leading: Icon(icon, color: color),
        title: Text(row.name),
        subtitle: Text(row.detail),
        trailing: row.ms == null ? null : Text('${row.ms} ${labels.ms}'));
  }
}
