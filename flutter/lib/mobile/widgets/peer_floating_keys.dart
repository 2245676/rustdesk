import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import '../pages/floating_keys_page.dart';
import '../timed_shortcuts.dart';
import 'custom_shortcuts.dart';
import 'floating_keys.dart';
import 'key_presets.dart';

class PeerFloatingKeys {
  PeerFloatingKeys(String id, List<CustomShortcut> shortcuts)
      : _option = 'xn-floating-${FloatingActionKey.reference("peer", id, "")}' {
    layouts.value =
        FloatingLayouts.decode(bind.mainGetLocalOption(key: _option));
    update(shortcuts);
  }

  final String _option;
  final layouts = FloatingLayouts().obs;
  final _hidden = false.obs;
  final _actions = <String, FloatingActionKey>{};
  final _session = gFFI.sessionId;
  final runner = ShortcutRunner();

  void press(CustomShortcut key) {
    if (!_allowed) return;
    runner.stop();
    if (key.type != CustomShortcutType.macro || !ShortcutPlan.timed(key.value)) {
      runCustomShortcut(gFFI.inputModel, key);
      return;
    }
    final trace = gFFI.ffiModel.androidSessionLink?.trace;
    if (trace == null) return;
    try {
      runner.start(key.name, ShortcutPlan.parse(key.value),
          () => _allowed && identical(trace, gFFI.ffiModel.androidSessionLink?.trace),
          (step) => runCustomShortcut(gFFI.inputModel, key.copyWith(value: step)));
    } on FormatException catch (e) {
      showToast(e.message);
    }
  }

  bool get _allowed =>
      gFFI.sessionId == _session &&
      gFFI.ffiModel.pi.isSet.isTrue &&
      !gFFI.ffiModel.waitForFirstImage.value &&
      gFFI.ffiModel.keyboard &&
      !gFFI.ffiModel.viewOnly;

  void update(List<CustomShortcut> shortcuts) {
    runner.stop();
    _actions.clear();
    for (final key in shortcuts) {
      final ref =
          FloatingActionKey.reference(key.type.name, key.name, key.value);
      final single =
          key.type == CustomShortcutType.key && !key.value.contains('+');
      _actions[ref] =
          FloatingActionKey(key.name, customShortcutIcon(key.icon), () {
        press(key);
      },
              hold: !single
                  ? null
                  : (down) {
                      if (gFFI.sessionId != _session || (down && !_allowed)) {
                        return;
                      }
                      gFFI.inputModel.inputKey(
                          normalizeShortcutKey(key.value.trim()),
                          down: down,
                          press: false);
                    });
    }
    for (final preset in KeyPreset.values) {
      for (final item in preset.buttons) {
        final shortcut = CustomShortcut(name: item.name, value: item.chord,
            type: item.single ? CustomShortcutType.key : CustomShortcutType.combination);
        _actions[item.ref] = FloatingActionKey(item.name, item.icon, () => press(shortcut),
            hold: !item.single ? null : (down) {
              if (gFFI.sessionId != _session || (down && !_allowed)) return;
              gFFI.inputModel.inputKey(normalizeShortcutKey(item.chord), down: down, press: false);
            });
      }
    }
    layouts.refresh();
  }

  Future<void> edit(BuildContext context) async {
    runner.stop();
    final result = await Navigator.of(context).push<FloatingLayouts>(
        MaterialPageRoute(
            builder: (_) =>
                FloatingKeysPage(layouts: layouts.value, actions: _actions)));
    if (result == null) return;
    await bind.mainSetLocalOption(key: _option, value: result.encode());
    _hidden.value = false;
    layouts.value = result;
  }

  Widget visibilityButton(BuildContext context) => Obx(() {
        final config = layouts.value;
        if (!config.enabled ||
            !config
                .keys(MediaQuery.orientationOf(context))
                .any((key) => _actions.containsKey(key.ref))) {
          return const SizedBox.shrink();
        }
        return IconButton(
          tooltip: _hidden.value ? '显示悬浮按键' : '隐藏悬浮按键',
          color: Colors.white,
          icon: Icon(_hidden.value ? Icons.visibility_off : Icons.visibility),
          onPressed: () => _hidden.value = !_hidden.value,
        );
      });

  Widget slotButton(BuildContext context) => Obx(() {
        final config = layouts.value;
        if (!config.enabled) return const SizedBox.shrink();
        final orientation = MediaQuery.orientationOf(context);
        return PopupMenuButton<int>(
          tooltip: '切换悬浮方案',
          icon: Icon([Icons.looks_one, Icons.looks_two, Icons.looks_3][config.slot],
              color: Colors.white),
          onSelected: (slot) async {
            if (slot == config.slot || !_allowed) return;
            runner.stop();
            final next = FloatingLayouts.decode(config.encode())..slot = slot;
            await bind.mainSetLocalOption(key: _option, value: next.encode());
            _hidden.value = false;
            layouts.value = next;
          },
          itemBuilder: (_) => [
            for (var slot = 0; slot < 3; slot++)
              CheckedPopupMenuItem(value: slot, checked: slot == config.slot,
                  child: Text('方案 ${slot + 1} · ${config.count(slot, orientation)} 键')),
          ],
        );
      });

  Widget withToolbar(Widget toolbar, Widget monitor) => Positioned.fill(
      child: FloatingKeyViewport(
          toolbar: toolbar,
          layer: Stack(fit: StackFit.expand, children: [monitor, _layer()])));

  Widget _layer() => Obx(() {
        final config = layouts.value;
        if (!config.enabled ||
            _hidden.value ||
            !gFFI.ffiModel.pi.isSet.value ||
            gFFI.ffiModel.waitForFirstImage.value) {
          return const SizedBox.shrink();
        }
        return Selector<FfiModel, bool>(
          selector: (_, model) => model.keyboard && !model.viewOnly,
          builder: (context, allowed, _) => allowed
              ? FloatingKeyLayer(
                  keys: config.keys(MediaQuery.orientationOf(context)),
                  actions: _actions)
              : const SizedBox.shrink(),
        );
      });
}
