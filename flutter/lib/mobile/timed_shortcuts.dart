import 'dart:async';
import 'package:flutter/foundation.dart';

class ShortcutPlan {
  final List<({String key, int delay})> steps;
  final int duration;
  ShortcutPlan._(this.steps, this.duration);
  static final _wait = RegExp(r'^WAIT\b', caseSensitive: false);
  static final _separator = RegExp('[;；]');
  static bool timed(String value) =>
      value.split(_separator).any((step) => _wait.hasMatch(step.trim()));
  static ShortcutPlan parse(String value) {
    final steps = <({String key, int delay})>[];
    int total = 0, delay = 0;
    for (final raw in value.split(_separator)) {
      final step = raw.trim();
      if (step.isEmpty) continue;
      if (_wait.hasMatch(step)) {
        final match = RegExp(r'^WAIT\s+(\d{1,4})$', caseSensitive: false)
            .firstMatch(step);
        final ms = int.tryParse(match?.group(1) ?? '') ?? 0;
        if (ms < 50 || ms > 5000) {
          throw const FormatException('每次等待须为 50 至 5000 毫秒');
        }
        total += ms;
        delay += ms;
      } else {
        steps.add((key: step, delay: delay));
        delay = 0;
      }
    }
    if (steps.isEmpty || delay > 0) throw const FormatException('等待后还需添加按键');
    if (total > 15000 || steps.length > 32) {
      throw const FormatException('最多 32 步，累计等待不超过 15 秒');
    }
    return ShortcutPlan._(steps, total);
  }
}

class ShortcutRunner {
  final progress = ValueNotifier<String?>(null);
  Timer? _timer;

  void stop() {
    _timer?.cancel();
    _timer = null;
    progress.value = null;
  }

  void start(String name, ShortcutPlan plan, bool Function() allowed,
      ValueChanged<String> send) {
    stop();
    int index = 0;
    void advance() {
      while (index < plan.steps.length) {
        if (!allowed()) {
          stop();
          return;
        }
        final step = plan.steps[index++];
        progress.value = '$name · $index/${plan.steps.length}';
        if (step.delay > 0) {
          _timer = Timer(Duration(milliseconds: step.delay), () {
            if (!allowed()) {
              stop();
              return;
            }
            send(step.key);
            advance();
          });
          return;
        }
        send(step.key);
      }
      stop();
    }

    advance();
  }

  void dispose() {
    _timer?.cancel();
    progress.dispose();
  }
}
