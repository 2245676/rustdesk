import 'package:flutter/material.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../models/file_model.dart';
import '../../utils/android_documents.dart';
import '../collaboration.dart';
import '../pages/transfer_center.dart';
import '../transfer_desk.dart';

Future<bool> _approve(
        BuildContext context, String title, String message) async =>
    await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text(title),
                content: SingleChildScrollView(child: Text(message)),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('确认'))
                ])) ??
    false;

Future<void> shareEntry(BuildContext context, TransferDesk desk,
    FileController from, Entry entry) async {
  final dest = from.getOtherSideDirectoryData();
  final target = dest.directory.path;
  final original = from.directory.value;
  if (target.isEmpty || !desk.active) {
    showToast('请先在另一端打开目标文件夹');
    return;
  }
  if (entry.isDrive ||
      !shareNameAllowed(entry.name, windows: dest.options.isWindows)) {
    showToast('目标设备不支持此名称，请先重命名');
    return;
  }
  if (!await _approve(context, from.isLocal ? '发送到远端' : '接收到手机',
      '${entry.name}\n\n目标目录\n${AndroidDocuments.displayPath(target)}')) return;
  if (!context.mounted ||
      !desk.active ||
      from.getOtherSideDirectoryData().directory.path != target ||
      from.directory.value != original ||
      !original.entries.contains(entry)) {
    showToast('目录已变化，请重新选择');
    return;
  }
  try {
    await desk.send(
        from, SelectedItems(isLocal: from.isLocal)..add(entry), dest);
  } catch (_) {
    showToast('快传未完成，请查看传输中心');
  }
}

class TransferActions extends StatefulWidget {
  const TransferActions(
      {super.key,
      required this.desk,
      required this.local,
      required this.selecting});
  final TransferDesk desk;
  final bool local, selecting;
  @override
  State<TransferActions> createState() => _TransferActionsState();
}

class _TransferActionsState extends State<TransferActions> {
  TransferDesk get desk => widget.desk;
  FileController get side =>
      widget.local ? desk.model.localController : desk.model.remoteController;
  bool busy = false;

  Future<void> pick(bool images) async {
    final desk = widget.desk;
    if (busy || !desk.active) return;
    final remote = desk.model.remoteController;
    final dest = remote.directoryData();
    final target = dest.directory.path;
    if (target.isEmpty) {
      showToast('请先在远端打开目标文件夹');
      return;
    }
    setState(() => busy = true);
    final staged = <Entry>[];
    bool submitted = false;
    try {
      List<dynamic>? selected;
      gFFI.ffiModel.beginAndroidDocumentPicker();
      try {
        selected = await gFFI.invokeMethodWithResult<List<dynamic>>(
            AndroidChannel.kPickImportFiles, {'images': images});
      } finally {
        gFFI.ffiModel.endAndroidDocumentPicker();
      }
      if (selected == null || selected.isEmpty || !mounted || !desk.active) {
        return;
      }
      final names = <String>{};
      final files = <({String uri, String name})>[];
      for (final row in selected) {
        final name = row['name'] as String? ?? '';
        final uri = row['uri'] as String? ?? '';
        if (!shareNameAllowed(name, windows: dest.options.isWindows) ||
            Uri.tryParse(uri)?.scheme != 'content') {
          throw const FormatException('选择中有无效或不兼容的文件名，请重新选择');
        }
        if (!names.add(dest.options.isWindows ? name.toLowerCase() : name)) {
          throw const FormatException('本批次含重名文件，请分开选择');
        }
        files.add((uri: uri, name: name));
      }
      if (!await _approve(context, '发送 ${files.length} 个文件到远端？',
          '目标目录\n$target\n\n${files.map((f) => f.name).join("\n")}\n\n通过手机临时副本发送，原文件保留。')) {
        return;
      }
      for (final file in files) {
        if (!mounted || !desk.active || remote.directory.value.path != target) {
          throw const FormatException('目录或会话已变化，请重新选择');
        }
        staged.add(await desk.stage(file.uri, file.name));
      }
      if (!mounted || !desk.active || remote.directory.value.path != target) {
        throw const FormatException('准备完成时目标已变化，已停止发送');
      }
      final items = SelectedItems(isLocal: true);
      for (final file in staged) {
        items.add(file);
      }
      await desk.send(desk.model.localController, items, dest);
      submitted = true;
      if (mounted) showToast('已提交 ${files.length} 项，进度请看传输中心');
    } on FormatException catch (e) {
      if (mounted) showToast(e.message);
    } catch (_) {
      if (mounted) showToast('无法发送，请检查文件权限、手机存储和连接');
    } finally {
      if (!submitted) {
        for (final entry in staged) {
          await desk.discard(entry.path);
        }
      }
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> favorites() async {
    final source = side;
    final local = source.isLocal;
    final path = source.directory.value.path;
    final values = desk.folders(local);
    if (path.isEmpty) {
      showToast('请先打开文件夹');
      return;
    }
    final selected = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
                child: ListView(shrinkWrap: true, children: [
              ListTile(
                  title: Text(local ? '手机常用目录' : '这台设备的常用目录'),
                  subtitle: const Text('目录路径仅保存在本机，点星号收藏或移除。')),
              ListTile(
                  title: const Text('当前目录'),
                  subtitle: Text(AndroidDocuments.displayPath(path)),
                  trailing: IconButton(
                      icon: Icon(values.contains(path)
                          ? Icons.star
                          : Icons.star_border),
                      onPressed: () => Navigator.pop(ctx, '*'))),
              const Divider(),
              for (final dir in values)
                ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(AndroidDocuments.displayPath(dir)),
                    onTap: () => Navigator.pop(ctx, dir),
                    trailing: IconButton(
                        tooltip: '移除收藏',
                        icon: const Icon(Icons.star),
                        onPressed: () => Navigator.pop(ctx, '*$dir')))
            ])));
    if (selected == null || !mounted || !desk.active || side != source) return;
    try {
      if (selected.startsWith('*')) {
        final directory = selected.length == 1 ? path : selected.substring(1);
        await desk.toggleFolder(local, directory);
        showToast(values.contains(directory) ? '已移除收藏' : '已收藏当前目录');
      } else if (!await source.openDirectory(selected)) {
        showToast('目录不可用，请先切回原存储位置或重新授权');
      }
    } on FormatException catch (e) {
      showToast(e.message);
    } catch (_) {
      showToast('目录操作失败');
    }
  }

  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              TextButton.icon(
                  onPressed: busy
                      ? null
                      : () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => TransferCenter(desk: desk))),
                  icon: const Icon(Icons.swap_vert),
                  label: const Text('传输中心')),
              TextButton.icon(
                  onPressed: busy || widget.selecting ? null : favorites,
                  icon: const Icon(Icons.star_border),
                  label: const Text('常用目录')),
              TextButton.icon(
                  onPressed: busy || widget.selecting ? null : () => pick(true),
                  icon: const Icon(Icons.photo_outlined),
                  label: const Text('相册直发')),
              TextButton.icon(
                  onPressed:
                      busy || widget.selecting ? null : () => pick(false),
                  icon: const Icon(Icons.upload_file),
                  label: const Text('文件直发')),
            ])),
        if (busy) const LinearProgressIndicator(),
      ]);
}
