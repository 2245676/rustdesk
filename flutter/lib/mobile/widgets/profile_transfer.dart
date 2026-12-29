import 'dart:convert';
import 'package:flutter/material.dart';

import '../../common.dart';
import '../../models/platform_model.dart';
import '../profile_backup.dart';
import 'custom_shortcuts.dart';
import 'floating_keys.dart';

class ProfileTransfer extends StatefulWidget {
  const ProfileTransfer(
      {super.key, required this.peer, required this.onRestored});
  final String peer;
  final VoidCallback onRestored;
  @override
  State<ProfileTransfer> createState() => _ProfileTransferState();
}

class _ProfileTransferState extends State<ProfileTransfer> {
  bool busy = false;
  String get layoutKey =>
      'xn-floating-${FloatingActionKey.reference("peer", widget.peer, "")}';
  String read(String key) => SettingsProfile.peerFlags.contains(key)
      ? bind.mainGetPeerFlutterOptionSync(id: widget.peer, k: key)
      : bind.mainGetLocalOption(key: key);

  Future<void> write(String key, String value) async {
    if (SettingsProfile.peerFlags.contains(key)) {
      bind.mainSetPeerFlutterOptionSync(id: widget.peer, k: key, v: value);
    } else {
      await bind.mainSetLocalOption(key: key, value: value);
    }
  }

  Future<bool> confirm(String title, String text) async =>
      await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                  title: Text(title),
                  content: SingleChildScrollView(child: Text(text)),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('继续'))
                  ])) ??
      false;

  Future<void> transfer(bool exporting) async {
    if (busy || bind.isDisableSettings()) return;
    setState(() => busy = true);
    try {
      if (exporting) {
        final raw = read(layoutKey);
        final profile = SettingsProfile.parse(jsonEncode({
          'format': 'xnremote-profile-1',
          'shortcuts':
              CustomShortcutStore.load().map((s) => s.toJson()).toList(),
          'floating':
              jsonDecode(raw.isEmpty ? FloatingLayouts().encode() : raw),
          for (final k in [
            ...SettingsProfile.globalFlags,
            ...SettingsProfile.peerFlags
          ])
            k: read(k)
        }));
        if (!await confirm('导出明文 JSON？',
                '${profile.summary}\n\n快捷键和宏可能含私人文本，请选择可信位置保存。不会导出登录凭据、服务器设置或连接历史。') ||
            !mounted) return;
        final result = await gFFI.invokeMethodWithResult<String>(
            'xn_export_profile', profile.encode());
        if (result == 'ok' && mounted) showToast('配置已导出');
      } else {
        final raw =
            await gFFI.invokeMethodWithResult<String>('xn_import_profile');
        if (raw == null || !mounted) return;
        final profile = SettingsProfile.parse(raw);
        if (!await confirm('确认导入到当前设备？',
                '${profile.summary}\n\n会替换全局快捷键和工具栏偏好，以及这台设备的悬浮键、场景和低延迟选项。其他设备引用的旧快捷键可能失效。只导入可信备份，建议先导出当前配置。') ||
            !mounted) return;
        if (bind.isDisableSettings() ||
            gFFI.ffiModel.androidSessionLink != null) return;
        await profile.restore(layoutKey, read, write);
        if (mounted) {
          widget.onRestored();
          showToast('导入并回读成功，下次连接生效');
        }
      }
    } on FormatException catch (e) {
      if (mounted) showToast(e.message);
    } catch (_) {
      if (mounted) showToast('配置操作失败，请检查文件权限和大小');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('配置备份与恢复', style: Theme.of(context).textTheme.titleMedium),
            const Text('设备布局、场景、低延迟及全局快捷键和工具栏偏好 · JSON 上限 512 KiB'),
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(
                  onPressed: busy ? null : () => transfer(true),
                  icon: const Icon(Icons.file_upload_outlined),
                  label: const Text('导出备份')),
              TextButton.icon(
                  onPressed: busy ? null : () => transfer(false),
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('导入配置'))
            ])
          ])));
}
