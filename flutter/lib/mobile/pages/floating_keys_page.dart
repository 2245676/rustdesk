import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/floating_keys.dart';
import '../widgets/key_presets.dart';

class FloatingKeysPage extends StatefulWidget {
  const FloatingKeysPage(
      {super.key, required this.layouts, required this.actions});
  final FloatingLayouts layouts;
  final Map<String, FloatingActionKey> actions;

  @override
  State<FloatingKeysPage> createState() => _FloatingKeysPageState();
}

class _FloatingKeysPageState extends State<FloatingKeysPage> {
  late final draft = FloatingLayouts.decode(widget.layouts.encode());
  List<FloatingKeySpec> get keys =>
      draft.keys(MediaQuery.orientationOf(context));

  void _notice(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _preset() async {
    final orientation = MediaQuery.orientationOf(context);
    final target = keys;
    final preset = await pickKeyPreset(context, target.isNotEmpty);
    if (!mounted || preset == null) return;
    final previous = target.toList();
    final enabled = draft.enabled;
    setState(() {
      target..clear()..addAll(preset.layout(orientation));
      draft.enabled = true;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已载入${preset.label}模板，保存后生效'),
        action: SnackBarAction(label: '撤销模板', onPressed: () {
          if (!mounted) return;
          setState(() {
            target..clear()..addAll(previous);
            draft.enabled = enabled;
          });
        })));
  }

  Future<void> _add() async {
    final target = keys;
    final ref = await showModalBottomSheet<String>(
        context: context,
        builder: (context) => SafeArea(
                child: ListView(shrinkWrap: true, children: [
              const ListTile(
                  title: Text('选择快捷键'),
                  subtitle: Text('可在原有「自定义快捷键」中添加组合键、宏和文本。')),
              for (final item in widget.actions.entries)
                ListTile(
                    leading: Icon(item.value.icon),
                    title: Text(item.value.name),
                    onTap: () => Navigator.pop(context, item.key)),
            ])));
    if (!mounted || ref == null) return;
    final n = target.length;
    setState(() {
      target.add(
          FloatingKeySpec(ref, .08 + (n % 4) * .28, .12 + (n ~/ 4 % 4) * .24));
      draft.enabled = true;
    });
  }

  Future<void> _edit(FloatingKeySpec spec) async {
    final target = keys;
    final action = widget.actions[spec.ref]!;
    await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => StatefulBuilder(builder: (context, update) {
              void change(VoidCallback fn) {
                setState(fn);
                update(() {});
              }

              return SafeArea(
                  child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(
                                  child: Text(action.name,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge)),
                              IconButton(
                                  tooltip: '移除悬浮键',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () {
                                    setState(() => target.remove(spec));
                                    Navigator.pop(context);
                                  }),
                              TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('完成')),
                            ]),
                            Text('大小  ${spec.size.round()} dp'),
                            Slider(
                                min: 44,
                                max: 96,
                                value: spec.size,
                                onChanged: (v) => change(() => spec.size = v)),
                            Text('不透明度  ${(spec.opacity * 100).round()}%'),
                            Slider(
                                min: .25,
                                max: 1,
                                value: spec.opacity,
                                onChanged: (v) =>
                                    change(() => spec.opacity = v)),
                            Wrap(children: [
                              for (var i = 0; i < floatingColors.length; i++)
                                IconButton(
                                    icon: Icon(
                                        spec.color == i
                                            ? Icons.check_circle
                                            : Icons.circle,
                                        color: floatingColors[i],
                                        size: 32),
                                    onPressed: () =>
                                        change(() => spec.color = i)),
                            ]),
                            if (action.hold != null)
                              Wrap(spacing: 8, children: [
                                for (final mode in FloatingMode.values)
                                  ChoiceChip(
                                      label: Text(
                                          const ['点按', '按住', '连发'][mode.index]),
                                      selected: spec.mode == mode,
                                      onSelected: (_) =>
                                          change(() => spec.mode = mode)),
                              ]),
                          ])));
            }));
  }

  Future<void> _transfer(bool copy) async {
    final target = keys;
    if (copy) {
      await Clipboard.setData(
          ClipboardData(text: jsonEncode({'xn-keys-1': target})));
      if (mounted) _notice('已复制当前布局，不包含快捷键文本或宏内容');
      return;
    }
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    try {
      final raw = data?.text ?? '';
      if (raw.length > 65536) throw const FormatException();
      final items = jsonDecode(raw)['xn-keys-1'] as List;
      if (items.isEmpty || items.length > 64) throw const FormatException();
      final imported = items.map((i) => FloatingKeySpec.fromJson(i)).toList();
      if (imported.any((spec) => !widget.actions.containsKey(spec.ref))) {
        _notice('缺少对应的快捷键，请先在自定义快捷键中添加');
        return;
      }
      setState(() {
        target
          ..clear()
          ..addAll(imported);
        draft.enabled = true;
      });
      _notice('已载入当前方向，点右上角保存生效');
    } catch (e) {
      _notice('剪贴板中没有有效的悬浮按键布局');
    }
  }

  @override
  Widget build(BuildContext context) {
    final horizontal =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final visible =
        keys.where((key) => widget.actions.containsKey(key.ref)).length;
    return Scaffold(
      appBar: AppBar(title: const Text('悬浮按键'), actions: [
        IconButton(tooltip: '模板库', onPressed: _preset,
            icon: const Icon(Icons.dashboard_customize_outlined)),
        Switch(
            value: draft.enabled,
            onChanged: (v) => setState(() => draft.enabled = v)),
        IconButton(
            tooltip: '保存',
            onPressed: () {
              ScaffoldMessenger.of(context).hideCurrentSnackBar();
              Navigator.pop(context, draft);
            },
            icon: const Icon(Icons.check)),
      ]),
      body: SafeArea(
          child: Column(children: [
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(children: [
              DropdownButton<int>(
                  value: draft.slot,
                  underline: const SizedBox(),
                  items: [
                    for (var i = 0; i < 3; i++)
                      DropdownMenuItem(value: i, child: Text('方案 ${i + 1}'))
                  ],
                  onChanged: (i) => setState(() => draft.slot = i!)),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(
                      '${horizontal ? "横屏" : "竖屏"} · ${draft.enabled ? "已开启" : "已关闭"}')),
              IconButton(
                  tooltip: '添加按键',
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: keys.length < 64 ? _add : null),
              PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'clear') {
                      setState(() => keys.clear());
                    } else {
                      _transfer(value == 'copy');
                    }
                  },
                  itemBuilder: (_) => [
                        const PopupMenuItem(
                            value: 'copy', child: Text('复制当前布局')),
                        const PopupMenuItem(
                            value: 'paste', child: Text('粘贴布局')),
                        const PopupMenuItem(
                            value: 'clear', child: Text('清空当前布局')),
                      ]),
            ])),
        Expanded(
            child: Container(
                color: const Color(0xff13233b),
                child: Stack(fit: StackFit.expand, children: [
                  if (visible == 0)
                    Center(
                        child: SingleChildScrollView(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                          const Icon(Icons.touch_app_outlined,
                              color: Colors.white70, size: 42),
                          const SizedBox(height: 12),
                          Text(keys.isEmpty ? '为这台设备单独设置按键' : '原快捷键已更改，请重新添加',
                              style: const TextStyle(color: Colors.white)),
                          const SizedBox(height: 14),
                          TextButton.icon(onPressed: _preset,
                              icon: const Icon(Icons.dashboard_outlined),
                              label: const Text('使用模板')),
                          FilledButton.icon(
                              onPressed: _add,
                              icon: const Icon(Icons.add),
                              label: const Text('添加按键')),
                        ]))),
                  FloatingKeyLayer(
                      keys: keys,
                      actions: widget.actions,
                      onEdit: _edit,
                      onChange: () => setState(() {})),
                ]))),
        const Padding(
            padding: EdgeInsets.all(10),
            child: Text('拖动定位，轻点调整样式。横竖屏分别保存，编辑时不会操作远端。',
                textAlign: TextAlign.center)),
      ])),
    );
  }
}
