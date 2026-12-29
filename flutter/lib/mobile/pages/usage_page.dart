import 'package:flutter/material.dart';
import '../../common/remote_text.dart';
import 'package:flutter/services.dart';
import '../link_service.dart';
import '../link_tools.dart';
import '../../common.dart';

class UsagePage extends StatefulWidget {
  const UsagePage({super.key});
  @override
  State<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends State<UsagePage> {
  final book = LinkService.usage;
  late final limit = TextEditingController(text: book.limit.toString());
  late bool auto = book.auto;
  bool busy = false;
  String? error;
  @override
  void dispose() {
    limit.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final value = int.tryParse(limit.text);
    if (value == null || value > 1000000 || value < 0) {
      setState(() => error = '请输入 0 到 1000000 的整数');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await LinkService.configure(value, auto);
      if (mounted) {
        auto = book.auto;
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('流量设置已保存')));
      }
    } catch (_) {
      error = '流量设置保存失败，请重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meter = gFFI.ffiModel.androidSessionLink?.meter;
    if (meter == null) return _content(context);
    return AnimatedBuilder(
        animation: meter, builder: (_, __) => _content(context));
  }

  Widget _content(BuildContext context) {
    final labels = RemoteText.current;
    final now = DateTime.now();
    final total = book.total(now);
    final session = gFFI.ffiModel.androidSessionLink;
    return Scaffold(
        appBar: AppBar(title: const Text('流量统计与省流')),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${UsageBook.month(now)} · 本月远控接收量'),
                        Text(labels.metrics(volume(total)),
                            style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 6),
                        Text(labels.metrics(
                            '今日 ${volume(book.today(now))}${session == null ? "" : "   ·   本次 ${volume(session.meter.bytes)}"}')),
                        if (book.limit > 0) ...[
                          const SizedBox(height: 10),
                          LinearProgressIndicator(
                              value: (total / (book.limit * mib))
                                  .clamp(0, 1)
                                  .toDouble()),
                          Text(
                              '${book.reached(now) ? "已达到" : "本月提醒值"} ${book.limit} ${labels.mibUnit}${book.deadline(now).isEmpty ? "" : " · 正在省流"}')
                        ]
                      ]))),
          const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text(
                  '汇总所有网络下远控会话收到的应用数据，每秒采样。未计发送量、协议开销、独立文件传输及结束时不足一次采样的部分。运营商计费以实际账单为准。')),
          TextField(
              controller: limit,
              enabled: !busy,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                  labelText: '每月提醒值（${labels.mibUnit}）',
                  helperText: '设为 0 关闭提醒和自动省流',
                  errorText: error,
                  border: const OutlineInputBorder())),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('达到提醒值后自动省流'),
              subtitle: Text(labels.metrics(
                  '均衡画质最高 12 FPS，手动画质优先。下月自动恢复，不改设备场景。')),
              value: auto,
              onChanged: busy ? null : (v) => setState(() => auto = v)),
          FilledButton(
              onPressed: busy ? null : save, child: const Text('保存设置')),
          const SizedBox(height: 16),
          Text('按日统计 · 最近 62 个有用量的日期',
              style: Theme.of(context).textTheme.titleMedium),
          if (book.days.isEmpty) const ListTile(title: Text('还没有远控接收记录')),
          for (final d in book.days)
            ListTile(title: Text(d.key), trailing: Text(labels.metrics(volume(d.value)))),
        ])));
  }
}
