import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import '../pages/floating_keys_page.dart';
import 'custom_shortcuts.dart';
import 'floating_keys.dart';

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

  bool get _allowed =>
      gFFI.sessionId == _session &&
      gFFI.ffiModel.pi.isSet.isTrue &&
      !gFFI.ffiModel.waitForFirstImage.value &&
      gFFI.ffiModel.keyboard &&
      !gFFI.ffiModel.viewOnly;

  void update(List<CustomShortcut> shortcuts) {
    _actions.clear();
    for (final key in shortcuts) {
      final ref =
          FloatingActionKey.reference(key.type.name, key.name, key.value);
      final single =
          key.type == CustomShortcutType.key && !key.value.contains('+');
      _actions[ref] =
          FloatingActionKey(key.name, customShortcutIcon(key.icon), () {
        if (_allowed) runCustomShortcut(gFFI.inputModel, key);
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
    layouts.refresh();
  }

  Future<void> edit(BuildContext context) async {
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

  Widget withToolbar(Widget toolbar) => Positioned.fill(
      child: FloatingKeyViewport(toolbar: toolbar, layer: _layer()));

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
