import 'package:flutter/material.dart';

import 'floating_keys.dart';

class PresetKey {
  const PresetKey(this.name, this.chord, this.icon);
  final String name, chord;
  final IconData icon;
  String get ref => FloatingActionKey.reference('xn-builtin-1', name, chord);
  bool get single => !chord.contains('+');
}

enum KeyPreset {
  office('办公', Icons.work_outline, 0, [
    PresetKey('全选', 'CTRL+A', Icons.select_all),
    PresetKey('复制', 'CTRL+C', Icons.copy),
    PresetKey('粘贴', 'CTRL+V', Icons.paste),
    PresetKey('撤销', 'CTRL+Z', Icons.undo),
    PresetKey('保存', 'CTRL+S', Icons.save_outlined),
    PresetKey('切换窗口', 'ALT+TAB', Icons.flip_to_front),
  ]),
  web('浏览器', Icons.language, 1, [
    PresetKey('后退', 'ALT+LEFT', Icons.arrow_back),
    PresetKey('前进', 'ALT+RIGHT', Icons.arrow_forward),
    PresetKey('刷新', 'F5', Icons.refresh),
    PresetKey('地址栏', 'CTRL+L', Icons.link),
    PresetKey('新标签', 'CTRL+T', Icons.add_box_outlined),
    PresetKey('下一页签', 'CTRL+TAB', Icons.tab),
  ]),
  game('游戏', Icons.sports_esports_outlined, 2, [
    PresetKey('W', 'W', Icons.keyboard_arrow_up),
    PresetKey('A', 'A', Icons.keyboard_arrow_left),
    PresetKey('S', 'S', Icons.keyboard_arrow_down),
    PresetKey('D', 'D', Icons.keyboard_arrow_right),
    PresetKey('空格', 'SPACE', Icons.space_bar),
    PresetKey('E', 'E', Icons.touch_app),
  ]),
  navigation('导航', Icons.open_with, 4, [
    PresetKey('上', 'UP', Icons.keyboard_arrow_up),
    PresetKey('左', 'LEFT', Icons.keyboard_arrow_left),
    PresetKey('下', 'DOWN', Icons.keyboard_arrow_down),
    PresetKey('右', 'RIGHT', Icons.keyboard_arrow_right),
    PresetKey('回车', 'ENTER', Icons.keyboard_return),
    PresetKey('退出', 'ESCAPE', Icons.close),
  ]);

  const KeyPreset(this.label, this.icon, this.color, this.buttons);
  final String label;
  final IconData icon;
  final int color;
  final List<PresetKey> buttons;

  List<FloatingKeySpec> layout(Orientation orientation) {
    final wide = orientation == Orientation.landscape;
    final cluster = this == game || this == navigation;
    final step = wide ? .125 : .215;
    final y = wide ? .48 : .69;
    final positions = cluster
        ? [
            (step + .02, y),
            (.02, .95),
            (step + .02, .95),
            (step * 2 + .02, .95),
            (.97, .95),
            (.97, y)
          ]
        : [
            (.025, .15),
            (.025, .50),
            (.025, .85),
            (.975, .15),
            (.975, .50),
            (.975, .85)
          ];
    return [
      for (final (index, key) in buttons.indexed)
        FloatingKeySpec(key.ref, positions[index].$1, positions[index].$2)
          ..color = color
          ..size = 48
          ..mode = (this == game || (this == navigation && index < 4))
              ? FloatingMode.hold
              : FloatingMode.tap,
    ];
  }
}

Future<KeyPreset?> pickKeyPreset(BuildContext context, bool replace) =>
    showModalBottomSheet<KeyPreset>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
            child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('悬浮按键模板', style: Theme.of(ctx).textTheme.titleLarge),
                      const SizedBox(height: 8),
                      Text(replace
                          ? '仅替换当前方案的当前方向。可撤销，保存后才生效。'
                          : '选择后可拖动调整，保存后生效。'),
                      for (final p in KeyPreset.values)
                        ListTile(
                            leading: Icon(p.icon),
                            title: Text(p.label),
                            subtitle:
                                Text(p.buttons.map((b) => b.name).join(' · ')),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.pop(ctx, p))
                    ]))));
