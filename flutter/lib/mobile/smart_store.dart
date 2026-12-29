import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../common.dart';
import '../consts.dart';
import '../models/platform_model.dart';
import 'connection_insights.dart';
import 'link_tools.dart';
import 'session_link.dart';

class SmartStore {
  static const _history = 'xn-link-history';
  static const _scene = 'xn-scene';
  static const _before = 'xn-before-auto';
  static List<LinkRecord>? _records;
  static Future<void> _pending = Future.value();

  static List<LinkRecord> get history =>
      _records ??= LinkRecord.decode(bind.mainGetLocalOption(key: _history));

  static String key(String id) => deviceKey(
      bind.mainGetOptionSync(key: 'custom-rendezvous-server').trim(), id);

  static String setting(String id) =>
      bind.mainGetPeerFlutterOptionSync(id: id, k: _scene);

  static bool forced(String id) => option2bool(kOptionForceAlwaysRelay,
      bind.mainGetPeerOptionSync(id: id, key: kOptionForceAlwaysRelay));

  static Future<void> _save(List<LinkRecord> rows) {
    _records = rows;
    final write = _pending.then((_) => bind.mainSetLocalOption(
        key: _history, value: rows.isEmpty ? '' : jsonEncode(rows)));
    _pending = write.catchError((_) {
      debugPrint('XNRemote: connection history write failed');
    });
    return write;
  }

  static Future<void> clear(String? device) => _save(
      device == null ? [] : history.where((r) => r.device != device).toList());

  static void _append(LinkRecord row) {
    try {
      _save([row, ...history.take(99)]);
    } catch (_) {
      debugPrint('XNRemote: connection history unavailable');
    }
  }

  static SessionLink start(String id, NetworkKind network, {String? scene}) {
    try {
      final device = key(id);
      var current = scene ?? setting(id);
      if (current.startsWith('auto:') &&
          SmartScene.parse(current) != null &&
          !bind.isDisableSettings()) {
        final next = Recommendation.forPeer(history, device, network: network).value;
        if (current != next) {
          bind.mainSetPeerFlutterOptionSync(id: id, k: _scene, v: next);
          current = setting(id);
        }
      }
      return SessionLink(
          peer: id, device: device, setting: current, record: _append);
    } catch (_) {
      debugPrint('XNRemote: using original connection settings');
      return SessionLink(peer: id);
    }
  }

  static Future<void> captureQuality() async {
    final trace = gFFI.ffiModel.androidSessionLink?.trace;
    if (trace == null) return;
    try {
      final quality =
          await bind.sessionGetImageQuality(sessionId: gFFI.sessionId);
      if (quality != null && trace.quality != 'latency') {
        trace.quality = quality;
        if (quality != 'balanced') trace.scene = null;
      }
    } catch (_) {
      debugPrint('XNRemote: session quality unavailable');
    }
  }

  static Future<String> apply(
      String id, SessionLink? link, String? value) async {
    if (bind.isDisableSettings()) throw StateError('Settings disabled');
    final session = link == null ? null : gFFI.sessionId;
    void guard() {
      if (link != null &&
          (!identical(gFFI.ffiModel.androidSessionLink, link) ||
              session != gFFI.sessionId ||
              link.peer != id)) {
        throw StateError('Session closed');
      }
    }

    Future<void> write(String k, String v) async {
      guard();
      if (link == null) {
        bind.mainSetPeerFlutterOptionSync(id: id, k: k, v: v);
      } else {
        await bind.sessionSetFlutterOption(sessionId: session!, k: k, v: v);
      }
      if (bind.mainGetPeerFlutterOptionSync(id: id, k: k) != v) {
        throw StateError('Setting unavailable');
      }
    }

    guard();
    final current = setting(id);
    if (value == null) {
      final previous = bind.mainGetPeerFlutterOptionSync(id: id, k: _before);
      value = restoreScene(current, previous);
    } else if (value.startsWith('auto:') && !current.startsWith('auto:')) {
      await write(_before, current);
    }
    await write(_scene, value);
    guard();
    if (link != null) {
      link.setting = value;
      if (value.isNotEmpty && link.resolution.enabled) {
        link.onProfile?.call();
      }
      await captureQuality();
    }
    return value;
  }
}
