import 'package:flutter/material.dart';
import '../../common/remote_text.dart';

import '../connection_insights.dart';

class ScenePanel extends StatelessWidget {
  const ScenePanel(
      {super.key,
      required this.current,
      required this.recommendation,
      required this.choose,
      this.labels = RemoteText.original,
      this.quality});
  final RemoteText labels;
  final String current;
  final Recommendation recommendation;
  final ValueChanged<String?>? choose;
  final String? quality;

  @override
  Widget build(BuildContext context) {
    final active = SmartScene.parse(current);
    final auto = current.startsWith('auto:') && active != null;
    final colors = Theme.of(context).colorScheme;
    final manual = quality != null &&
        quality!.isNotEmpty &&
        !['balanced', 'latency'].contains(quality);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
          color: colors.primaryContainer,
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('推荐 · ${recommendation.mode.label}',
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(color: colors.onPrimaryContainer)),
                    const SizedBox(height: 8),
                    Text(labels.metrics(recommendation.reason),
                        style: TextStyle(color: colors.onPrimaryContainer)),
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      FilledButton.icon(
                          onPressed:
                              choose == null || current == recommendation.value
                                  ? null
                                  : () => choose!(recommendation.value),
                          icon: const Icon(Icons.auto_awesome, size: 18),
                          label: Text(auto
                              ? (current == recommendation.value
                                  ? '智能记忆已开启'
                                  : '更新推荐')
                              : '一键优化')),
                      if (active != null)
                        OutlinedButton(
                            onPressed:
                                choose == null ? null : () => choose!(null),
                            child: Text(auto ? '恢复优化前设置' : '恢复原设置')),
                    ]),
                  ]))),
      Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
          child: Text(
              '当前方案 · ${auto ? "智能记忆 / " : ""}${active?.label ?? "原设置"}',
              style: Theme.of(context).textTheme.titleMedium)),
      Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
              '${manual ? "当前手动画质优先，请切换到均衡后使用。" : ""}一键优化会在下次连接时根据本机历史重新选择场景、调整直连等待时间和自动编码偏好。手选场景会关闭智能记忆。\n仅均衡画质下接管帧率和画质，所示为上限。编码与路径从下次连接生效。')),
      const SizedBox(height: 8),
      Card(
          child: Column(children: [
        for (final scene in SmartScene.values)
          ListTile(
              leading: Icon(const [
                Icons.work_outline,
                Icons.sports_esports_outlined,
                Icons.movie_outlined,
                Icons.signal_cellular_alt,
                Icons.data_saver_on
              ][scene.index]),
              title: Text(scene.label),
              subtitle: Text(labels.metrics(scene.detail)),
              selected: active == scene && !auto,
              trailing: active == scene && !auto
                  ? const Icon(Icons.check_circle)
                  : null,
              onTap: choose == null ? null : () => choose!(scene.name)),
      ])),
    ]);
  }
}
