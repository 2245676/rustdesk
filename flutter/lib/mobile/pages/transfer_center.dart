import 'package:flutter/material.dart';
import '../../common.dart';
import '../../common/remote_text.dart';
import '../../models/file_model.dart';
import '../collaboration.dart';
import '../transfer_desk.dart';

class TransferCenter extends StatefulWidget {
  const TransferCenter({super.key, required this.desk});
  final TransferDesk desk;
  @override
  State<TransferCenter> createState() => _TransferCenterState();
}

class _TransferCenterState extends State<TransferCenter> {
  TransferDesk get desk => widget.desk;
  final busy = <int>{};

  Future<bool> confirm(String message) async =>
      await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(content: Text(message), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('返回')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('确认'))
              ])) ??
      false;

  Future<void> act(JobProgress job, bool retry) async {
    if (busy.contains(job.id)) return;
    final name = receiptName(job.jobName);
    if (!await confirm(retry
            ? '重新传输「$name」到原目标目录？重名文件仍需按原流程确认。'
            : '仅取消「$name」？其他任务会继续。') ||
        !mounted) return;
    setState(() => busy.add(job.id));
    try {
      if (retry) {
        await desk.retry(job);
      } else {
        await desk.cancel(job);
      }
    } on FormatException catch (e) {
      showToast(e.message);
    } catch (_) {
      showToast('任务操作未完成，请检查连接');
    } finally {
      if (mounted) setState(() => busy.remove(job.id));
    }
  }

  Widget row(JobProgress job, RemoteText labels) {
    final state = transferStatus(job);
    final running = state == 'active';
    final retry = desk.canRetry(job);
    final status =
        running ? '传输中 / 排队' : TransferReceipt.labels[state] ?? '已暂停';
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Icon(
                        job.isRemoteToLocal
                            ? Icons.south_west
                            : Icons.north_east,
                        size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(receiptName(job.jobName),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium)),
                    if (running || retry)
                      TextButton(
                          onPressed: busy.contains(job.id)
                              ? null
                              : () => act(job, retry),
                          child: Text(retry ? '重试' : '取消')),
                    if (state == 'paused')
                      TextButton(
                          onPressed: () =>
                              desk.model.jobController.resumeJob(job.id),
                          child: const Text('继续'))
                  ]),
                  Text(
                      '${job.isRemoteToLocal ? "接收" : "发送"} · $status · ${labels.metrics(readableFileSize(job.totalSize.toDouble()))}'),
                  if (running) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                        value: job.totalSize > 0
                            ? job.percent.clamp(0.0, 1.0)
                            : null),
                    const SizedBox(height: 4),
                    Text(
                        '${labels.metrics(readableFileSize(job.finishedSize.toDouble()))} · ${labels.fileRate(readableFileSize(job.speed))}')
                  ],
                  if (state == 'error')
                    Text(job.err,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                ])));
  }

  @override
  Widget build(BuildContext context) {
    final labels = RemoteText.current;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
          appBar: AppBar(
              title: const Text('传输中心'),
              bottom:
                  const TabBar(tabs: [Tab(text: '本次任务'), Tab(text: '历史记录')])),
          body: SafeArea(
              child: AnimatedBuilder(
                  animation: desk,
                  builder: (context, _) {
                    final jobs = desk.jobs.values.toList().reversed.toList();
                    return TabBarView(children: [
                      jobs.isEmpty
                          ? const Center(child: Text('当前会话还没有传输任务'))
                          : ListView.builder(
                              padding: const EdgeInsets.all(12),
                              itemCount: jobs.length,
                              itemBuilder: (_, i) => row(jobs[i], labels)),
                      ListView(padding: const EdgeInsets.all(14), children: [
                        const Text(
                            '本次会话结束时归档。按设备在本机保留最近 100 条文件名、方向、大小、时间和结果，不保存内容。'),
                        if (desk.previous.isEmpty)
                          const ListTile(title: Text('暂无历史记录'))
                        else
                          Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                  onPressed: () async {
                                    if (await confirm('清空这台设备的传输历史？不会删除文件。') &&
                                        mounted) {
                                      try {
                                        await desk.clearHistory();
                                      } catch (_) {
                                        showToast('清除失败');
                                      }
                                    }
                                  },
                                  child: const Text('清空历史'))),
                        for (final entry in desk.previous)
                          ListTile(
                              leading: Icon(entry.incoming
                                  ? Icons.download_outlined
                                  : Icons.upload_outlined),
                              title: Text(entry.name,
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                  '${entry.time.toString().substring(0, 16)} · ${labels.metrics(readableFileSize(entry.size.toDouble()))} · ${TransferReceipt.labels[entry.result]}'))
                      ])
                    ]);
                  }))));
  }
}
