import 'package:flutter/material.dart';

typedef RecentTarget = ({String id, String label});

Future<String?> chooseRecentTarget(
    BuildContext context, String current, Iterable<RecentTarget> recent) {
  final seen = {current, ''};
  final list = recent.where((p) => seen.add(p.id)).toList();
  return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
              child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  children: [
                const ListTile(
                    title: Text('切换设备'),
                    subtitle: Text('选择最近设备，确认后断开当前连接，再按原有流程连接新设备。')),
                if (list.isEmpty) const ListTile(title: Text('暂无其他最近设备')),
                for (final peer in list)
                  ListTile(
                      leading: const Icon(Icons.devices),
                      title: Text(peer.label.isEmpty ? peer.id : peer.label),
                      subtitle: peer.label.isEmpty ? null : Text(peer.id),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        final ok = await showDialog<bool>(
                            context: ctx,
                            builder: (dialog) => AlertDialog(
                                    title: const Text('断开并切换？'),
                                    content: Text(
                                        '将结束当前远控，连接 ${peer.label}（${peer.id}）。新设备可能需要重新验证。'),
                                    actions: [
                                      TextButton(
                                          onPressed: () =>
                                              Navigator.pop(dialog, false),
                                          child: const Text('取消')),
                                      FilledButton(
                                          onPressed: () =>
                                              Navigator.pop(dialog, true),
                                          child: const Text('断开并连接'))
                                    ]));
                        if (ok == true && ctx.mounted) {
                          Navigator.pop(ctx, peer.id);
                        }
                      })
              ])));
}
