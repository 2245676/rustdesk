import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/remote_text.dart';

import 'custom_shortcuts.dart';
import '../timed_shortcuts.dart';

class CustomShortcutSettingsPage extends StatefulWidget {
  const CustomShortcutSettingsPage({super.key, required this.shortcuts});
  final List<CustomShortcut> shortcuts;

  @override
  State<CustomShortcutSettingsPage> createState() =>
      _CustomShortcutSettingsPageState();
}

class _CustomShortcutSettingsPageState
    extends State<CustomShortcutSettingsPage> {
  late List<CustomShortcut> _shortcuts;

  @override
  void initState() {
    super.initState();
    _shortcuts = List.of(widget.shortcuts);
    customShortcutSettingsOpen.value = true;
    if (isAndroid) gFFI.invokeMethod('enable_soft_keyboard', true);
  }

  @override
  void dispose() {
    if (isAndroid) gFFI.invokeMethod('enable_soft_keyboard', false);
    customShortcutSettingsOpen.value = false;
    super.dispose();
  }

  Future<void> _showToolbarOptions() async {
    var showChat = CustomShortcutStore.showChat;
    var hideKeyboardTaskBar = CustomShortcutStore.hideKeyboardTaskBar;
    var hideKeyboardToolbar = CustomShortcutStore.hideKeyboardToolbar;
    var twoRows = CustomShortcutStore.twoRows;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('快捷栏选项'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            SwitchListTile(
              title: const Text('显示文字聊天/语音通话'),
              value: showChat,
              onChanged: (value) {
                setDialogState(() => showChat = value);
                CustomShortcutStore.setShowChat(value);
              },
            ),
            SwitchListTile(
              title: const Text('键盘弹出时关闭上任务栏'),
              value: hideKeyboardTaskBar,
              onChanged: (value) {
                setDialogState(() => hideKeyboardTaskBar = value);
                CustomShortcutStore.setHideKeyboardTaskBar(value);
              },
            ),
            SwitchListTile(
              title: const Text('键盘弹出时关闭底部快捷栏'),
              value: hideKeyboardToolbar,
              onChanged: (value) {
                setDialogState(() => hideKeyboardToolbar = value);
                CustomShortcutStore.setHideKeyboardToolbar(value);
              },
            ),
            SwitchListTile(
              title: const Text('双排底部快捷栏'),
              value: twoRows,
              onChanged: (value) {
                setDialogState(() => twoRows = value);
                CustomShortcutStore.setTwoRows(value);
              },
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _save() async {
    await CustomShortcutStore.save(_shortcuts);
    if (mounted) Navigator.pop(context, _shortcuts);
  }

  Future<void> _edit([CustomShortcut? current, int? index]) async {
    final result = await showDialog<CustomShortcut>(
      context: context,
      builder: (_) => _ShortcutEditor(shortcut: current),
    );
    if (result == null) return;
    setState(() {
      if (index == null) {
        _shortcuts.add(result);
      } else {
        _shortcuts[index] = result;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final labels = RemoteText.current;
    return Scaffold(
        appBar: AppBar(
          title: const Text('自定义快捷键'),
          actions: [
            IconButton(
                onPressed: _showToolbarOptions,
                icon: const Icon(Icons.tune),
                tooltip: '快捷栏选项'),
            IconButton(
                onPressed: _save, icon: const Icon(Icons.check), tooltip: '保存')
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () => _edit(),
          child: const Icon(Icons.add),
        ),
        body: _shortcuts.isEmpty
            ? const Center(child: Text('尚未添加快捷键'))
            : ReorderableListView.builder(
                itemCount: _shortcuts.length,
                onReorder: (oldIndex, newIndex) => setState(() {
                  if (newIndex > oldIndex) {
                    newIndex--;
                  }
                  final item = _shortcuts.removeAt(oldIndex);
                  _shortcuts.insert(newIndex, item);
                }),
                itemBuilder: (context, index) {
                  final item = _shortcuts[index];
                  return ListTile(
                    key: ValueKey('${item.name}-$index'),
                    leading: Icon(customShortcutIcon(item.icon)),
                    title: Text(item.name),
                    subtitle: Text('${_typeName(item.type)} · '
                        '${item.type == CustomShortcutType.text ? item.value : labels.shortcut(item.value)}'),
                    onTap: () => _edit(item, index),
                    trailing: SizedBox(
                      width: 136,
                      child: Row(children: [
                        ReorderableDragStartListener(
                          index: index,
                          child: const Tooltip(
                            message: '按住拖动排序',
                            child: Icon(Icons.drag_handle),
                          ),
                        ),
                        IconButton(
                          icon: Icon(item.visible
                              ? Icons.visibility
                              : Icons.visibility_off),
                          tooltip: item.visible ? '隐藏' : '显示',
                          onPressed: () => setState(() => _shortcuts[index] =
                              item.copyWith(visible: !item.visible)),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: '删除',
                          onPressed: () =>
                              setState(() => _shortcuts.removeAt(index)),
                        ),
                      ]),
                    ),
                  );
                },
              ),
      );
  }
}

String _typeName(CustomShortcutType type) {
  switch (type) {
    case CustomShortcutType.key:
      return '单键';
    case CustomShortcutType.combination:
      return '组合键';
    case CustomShortcutType.macro:
      return '宏组合键';
    case CustomShortcutType.text:
      return '文本输入';
  }
}

class _ShortcutEditor extends StatefulWidget {
  const _ShortcutEditor({this.shortcut});
  final CustomShortcut? shortcut;
  @override
  State<_ShortcutEditor> createState() => _ShortcutEditorState();
}

class _ShortcutEditorState extends State<_ShortcutEditor> {
  late final TextEditingController _name;
  late final TextEditingController _value;
  late CustomShortcutType _type;
  late String _icon;
  late bool _visible;
  static const _icons = {
    'keyboard': ('键盘', '鍵盤'),
    'left': ('向左', '向左'),
    'up': ('向上', '向上'),
    'down': ('向下', '向下'),
    'right': ('向右', '向右'),
    'enter': ('回车', '輸入'),
    'copy': ('复制', '複製'),
    'paste': ('粘贴', '貼上'),
    'cut': ('剪切', '剪下'),
    'undo': ('撤销', '復原'),
    'redo': ('重做', '重做'),
    'save': ('保存', '儲存'),
    'search': ('搜索', '搜尋'),
    'terminal': ('终端', '終端機'),
    'text': ('文本', '文字'),
    'bolt': ('闪电', '閃電'),
    'refresh': ('刷新', '重新整理'),
    'home': ('主页', '首頁'),
    'back': ('返回', '返回'),
    'delete': ('删除', '刪除'),
    'folder': ('文件夹', '資料夾'),
    'settings': ('设置', '設定'),
    'play': ('播放', '播放'),
    'pause': ('暂停', '暫停'),
    'star': ('星标', '星號'),
  };

  @override
  void initState() {
    super.initState();
    final shortcut = widget.shortcut;
    _name = TextEditingController(text: shortcut?.name ?? '');
    _value = TextEditingController(text: shortcut?.value ?? '');
    _type = shortcut?.type ?? CustomShortcutType.key;
    _icon = shortcut?.icon ?? 'keyboard';
    _visible = shortcut?.visible ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    super.dispose();
  }

  String get _hint {
    switch (_type) {
      case CustomShortcutType.key:
        return '例如：F5、ENTER、VK_LEFT';
      case CustomShortcutType.combination:
        return '例如：CTRL+C、ALT+F4';
      case CustomShortcutType.macro:
        return isAndroid ? '例如：CTRL+C; WAIT 300; CTRL+V' : '例如：CTRL+C; ALT+TAB; CTRL+V';
      case CustomShortcutType.text:
        return '输入要发送到远端的文本';
    }
  }

  @override
  Widget build(BuildContext context) {
    final language = RemoteText.current;
    return AlertDialog(
        title: Text(widget.shortcut == null ? '添加快捷键' : '编辑快捷键'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: '按钮名称（例如：复制）')),
            DropdownButtonFormField<CustomShortcutType>(
              value: _type,
              decoration: const InputDecoration(labelText: '类型'),
              items: CustomShortcutType.values
                  .map((e) =>
                      DropdownMenuItem(value: e, child: Text(_typeName(e))))
                  .toList(),
              onChanged: (value) => setState(() => _type = value!),
            ),
            TextField(
                controller: _value,
                decoration: InputDecoration(labelText: '内容', hintText: _hint),
                maxLines: _type == CustomShortcutType.text || (isAndroid && _type == CustomShortcutType.macro) ? 3 : 1),
            if (_type == CustomShortcutType.macro && isAndroid) ...[
              const Text('用分号分隔按键，WAIT 300 表示等待 300 毫秒。执行时可点停止。'),
              TextButton.icon(
                icon: const Icon(Icons.timer_outlined),
                label: const Text('追加等待 300 毫秒'),
                onPressed: () {
                  final prefix = _value.text.trimRight();
                  _value.text = '$prefix${prefix.isEmpty || prefix.endsWith(";") ? "" : "; "}WAIT 300; ';
                  _value.selection = TextSelection.collapsed(offset: _value.text.length);
                },
              ),
            ],
            DropdownButtonFormField<String>(
              value: _icon,
              decoration: const InputDecoration(labelText: '图标'),
              items: _icons.keys
                  .map((e) => DropdownMenuItem(
                      value: e,
                      child: Row(children: [
                        Icon(customShortcutIcon(e)),
                        const SizedBox(width: 8),
                        Text(switch (language) {
                          RemoteText.simplified => _icons[e]!.$1,
                          RemoteText.traditional => _icons[e]!.$2,
                          RemoteText.original => e,
                        })
                      ])))
                  .toList(),
              onChanged: (value) => setState(() => _icon = value!),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('显示在快捷栏'),
              value: _visible,
              onChanged: (value) => setState(() => _visible = value),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final name = _name.text.trim();
              final value = _value.text.trim();
              if (name.isEmpty || value.isEmpty) return;
              if (isAndroid && _type == CustomShortcutType.macro && ShortcutPlan.timed(value)) {
                try {
                  ShortcutPlan.parse(value);
                } on FormatException catch (e) {
                  showToast(e.message);
                  return;
                }
              }
              Navigator.pop(
                  context,
                  CustomShortcut(
                      name: name,
                      value: value,
                      type: _type,
                      icon: _icon,
                      visible: _visible));
            },
            child: const Text('确定'),
          ),
        ],
      );
  }
}
