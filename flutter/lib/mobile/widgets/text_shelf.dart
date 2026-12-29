import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../common.dart';
import '../../models/platform_model.dart';
import '../collaboration.dart';
import '../session_link.dart';
import 'custom_shortcuts.dart';

bool _allowed(SessionLink link) {
  final model = gFFI.ffiModel;
  return identical(model.androidSessionLink, link) &&
      link.trace.device.isNotEmpty &&
      !gFFI.closed &&
      model.pi.isSet.value &&
      !model.waitForFirstImage.value &&
      model.keyboard &&
      !model.viewOnly &&
      gFFI.inputModel.keyboardInputAllowed &&
      model.permissions['clipboard'] != false &&
      !bind.sessionGetToggleOptionSync(
          sessionId: gFFI.sessionId, arg: 'disable-clipboard');
}

Future<void> showTextShelf(BuildContext context) async {
  final link = gFFI.ffiModel.androidSessionLink;
  if (link == null || !_allowed(link)) {
    showToast('请先确认当前会话已允许键盘输入和剪贴板同步');
    return;
  }
  final wasOpen = customShortcutSettingsOpen.value;
  customShortcutSettingsOpen.value = true;
  try {
    await Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => _TextShelf(link)));
  } finally {
    customShortcutSettingsOpen.value = wasOpen;
  }
}

class _TextShelf extends StatefulWidget {
  const _TextShelf(this.link);
  final SessionLink link;
  @override
  State<_TextShelf> createState() => _TextShelfState();
}

class _TextShelfState extends State<_TextShelf> {
  SessionClips get clips => widget.link.clips;
  String get keyName => 'xn-saved-text-${widget.link.trace.device}';
  late final saved =
      storedLines(bind.mainGetLocalOption(key: keyName), 30, 4096);
  bool writing = false;

  Future<bool> confirm(String title, String body) async =>
      await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                  title: Text(title),
                  content: SingleChildScrollView(child: Text(body)),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('确认'))
                  ])) ??
      false;

  Future<void> capture() async {
    if (!_allowed(widget.link)) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || !_allowed(widget.link)) return;
    if (!addRecent(clips.recent, data?.text ?? '', 20)) {
      showToast('没有可用文本，最多支持 4096 个字符');
    } else {
      setState(() {});
    }
  }

  Future<void> compose() async {
    String text = '';
    final value = await showDialog<String>(
        context: context,
        builder: (ctx) {
          return AlertDialog(
              title: const Text('添加文本'),
              content: SingleChildScrollView(
                  child: TextField(
                      maxLength: 4096,
                      minLines: 2,
                      maxLines: 6,
                      autofocus: true,
                      onChanged: (v) => text = v,
                      decoration:
                          const InputDecoration(hintText: '仅添加到本次历史，不直接输入远端'))),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, text),
                    child: const Text('添加'))
              ]);
        });
    if (mounted && value != null && addRecent(clips.recent, value, 20)) {
      setState(() {});
    }
  }

  Future<void> toggle(String value) async {
    if (writing) return;
    final remove = saved.contains(value);
    if (!remove && saved.length >= 30) {
      showToast('已收藏 30 条，请先移除一条');
      return;
    }
    if (!await confirm(remove ? '移除这条收藏？' : '保存到本机？',
            remove ? value : '仅在这台远端设备的常用文本中显示。收藏明文保存在手机上，请勿收藏密码、验证码或密钥。') ||
        !mounted) return;
    setState(() => writing = true);
    try {
      final next = [if (!remove) value, ...saved.where((s) => s != value)];
      await bind.mainSetLocalOption(
          key: keyName, value: next.isEmpty ? '' : jsonEncode(next));
      saved
        ..clear()
        ..addAll(next);
    } catch (_) {
      showToast('收藏保存失败');
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  Future<void> send(String value) async {
    final trace = widget.link.trace;
    if (!await confirm('输入到远端当前窗口？', '请先核对焦点。换行可能触发提交。\n\n$value') ||
        !mounted) {
      return;
    }
    if (!identical(trace, widget.link.trace) || !_allowed(widget.link)) {
      showToast('连接或权限已变化，未发送');
      return;
    }
    try {
      await bind.sessionInputString(sessionId: gFFI.sessionId, value: value);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } catch (_) {
      if (mounted) showToast('文本发送失败，请检查连接');
    }
  }

  Widget item(String value) => Card(
      child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 4),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(value, maxLines: 4, overflow: TextOverflow.ellipsis),
            Wrap(alignment: WrapAlignment.end, children: [
              IconButton(
                  tooltip: '复制到手机剪贴板',
                  icon: const Icon(Icons.copy),
                  onPressed: () async {
                    if (!_allowed(widget.link)) return;
                    await Clipboard.setData(ClipboardData(text: value));
                    showToast('已复制，按当前剪贴板同步策略处理');
                  }),
              IconButton(
                  tooltip: '收藏或移除',
                  icon: Icon(
                      saved.contains(value) ? Icons.star : Icons.star_border),
                  onPressed: writing ? null : () => toggle(value)),
              TextButton.icon(
                  onPressed: () => send(value),
                  icon: const Icon(Icons.send_outlined),
                  label: const Text('输入远端'))
            ])
          ])));

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('剪贴板与常用文本')),
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(16), children: [
        FilledButton.icon(
            onPressed: capture,
            icon: const Icon(Icons.content_paste),
            label: const Text('读取当前剪贴板')),
        TextButton.icon(
            onPressed: compose,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('添加文本')),
        const Padding(
            padding: EdgeInsets.only(bottom: 16),
            child: Text('可读取已同步到手机的远端文本。仅记住你主动读取、添加的最近 20 条，结束会话后清空。')),
        Text('常用文本 · ${saved.length}/30',
            style: Theme.of(context).textTheme.titleMedium),
        if (saved.isEmpty) const ListTile(title: Text('点星号收藏常用内容，仅保存在本机')),
        for (final value in saved) item(value),
        Row(children: [
          Expanded(
              child: Text('本次历史 · ${clips.recent.length}',
                  style: Theme.of(context).textTheme.titleMedium)),
          TextButton(
              onPressed: clips.recent.isEmpty
                  ? null
                  : () => setState(clips.recent.clear),
              child: const Text('清空历史'))
        ]),
        for (final value in clips.recent.toList()) item(value)
      ])));
}
