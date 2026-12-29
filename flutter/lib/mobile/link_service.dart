import 'package:flutter/widgets.dart';

import '../common.dart';
import '../models/platform_model.dart';
import 'link_tools.dart';
import 'session_link.dart';

class LinkService {
  static const _traffic = 'xn-traffic-v1',
      _until = 'xn-save-until',
      _rescue = 'xn-recovery';
  static final usage = UsageBook.decode(bind.mainGetLocalOption(key: _traffic));
  static String _deadline = bind.mainGetLocalOption(key: _until);
  static Future<void> _queue = Future.value();
  static bool get recovery => bind.mainGetLocalOption(key: _rescue) == 'Y';

  static Future<NetworkKind> network() async {
    try {
      return NetworkKind.parse(await gFFI
          .invokeMethodWithResult<String>('xn_network_type')
          .timeout(const Duration(milliseconds: 350)));
    } catch (_) {
      return NetworkKind.unknown;
    }
  }

  static Future<void> flush() {
    final raw = usage.encode();
    final end = usage.deadline(DateTime.now());
    final pending = _queue.then((_) async {
      if (_deadline != end) {
        await bind.mainSetLocalOption(key: _until, value: end);
        _deadline = end;
      }
      await bind.mainSetLocalOption(key: _traffic, value: raw);
    });
    _queue = pending.catchError((_) {
      debugPrint('XNRemote: could not store traffic totals');
    });
    return pending;
  }

  static Future<void> setRecovery(bool enabled) async {
    await bind.mainSetLocalOption(key: _rescue, value: enabled ? 'Y' : '');
    final meter = gFFI.ffiModel.androidSessionLink?.meter;
    if (meter != null) {
      meter.recover = enabled;
      meter.watch = VideoWatch();
      meter.notice = '';
    }
  }

  static Future<void> configure(int limit, bool auto) async {
    if (limit != usage.limit) usage.notified = '';
    usage.limit = limit;
    usage.auto = auto && limit > 0;
    await flush();
    gFFI.ffiModel.androidSessionLink?.meter.saving =
        usage.deadline(DateTime.now()).isNotEmpty;
  }

  static Future<void> refresh(SessionLink link) async {
    if (!identical(gFFI.ffiModel.androidSessionLink, link)) return;
    try {
      await sessionRefreshVideo(gFFI.sessionId, gFFI.ffiModel.pi);
      link.meter.notice = '已请求刷新画面';
    } catch (_) {
      link.meter.notice = '刷新失败，可尝试重新连接';
    }
  }

  static void attach(SessionLink link, NetworkKind initial) {
    link.networkChanged(initial);
    final meter = link.meter;
    try {
      meter.recover = recovery;
      meter.saving = usage.deadline(DateTime.now()).isNotEmpty;
    } catch (_) {
      debugPrint('XNRemote: using original session without network tools');
      return;
    }
    var ticks = 0;
    link.onFlush = () {
      flush();
    };
    link.onTick = (bytes, rescue) {
      final now = DateTime.now();
      usage.add(now, bytes);
      ticks++;
      if (ticks % 5 == 0) {
        network().then(link.networkChanged);
      }
      final alert = usage.warn(now);
      final saving = usage.deadline(now).isNotEmpty;
      if (ticks % 15 == 0 || alert || meter.saving != saving) flush();
      meter.saving = saving;
      if (alert) {
        showToast(saving ? '本月远控接收量达到提醒值，已启用省流预算' : '本月远控接收量达到提醒值');
      }
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          !identical(gFFI.ffiModel.androidSessionLink, link)) return;
      if (rescue == Rescue.refresh) {
        refresh(link);
      } else if (rescue == Rescue.suggest) {
        meter.notice = '未收到新帧，可在连接分析中手动重连';
      } else if ((link.trace.lastFps ?? 0) > 0) {
        meter.notice = '';
      }
    };
  }
}
