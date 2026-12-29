import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../common.dart';
import '../consts.dart';
import '../models/file_model.dart';
import '../models/platform_model.dart';
import 'collaboration.dart';
import 'smart_store.dart';

class _Retry {
  _Retry(this.entry, this.source, this.target, this.staged);
  final Entry entry;
  final String source, target;
  final bool staged;
}

String transferStatus(JobProgress job) {
  if (job.err == 'skipped' || job.err == 'cancel') return job.err;
  if (job.state == JobState.error) return 'error';
  if (job.state == JobState.done) return 'ok';
  if (job.state == JobState.paused) return 'paused';
  return 'active';
}

class TransferDesk extends ChangeNotifier {
  TransferDesk(this.model, String peer) : device = SmartStore.key(peer) {
    _subscription = model.jobController.jobTable.listen((_) => _sync());
  }

  final FileModel model;
  final String device;
  late final StreamSubscription<List<JobProgress>> _subscription;
  final jobs = <int, JobProgress>{};
  final _plans = <int, _Retry>{};
  final _staged = <String, Directory>{};
  final _finished = <int, DateTime>{};
  final _retried = <int>{};
  bool _closed = false;
  bool get active => !_closed && model.parent.target?.closed == false;
  String get _historyKey => 'xn-transfer-history-$device';
  late final previous =
      TransferReceipt.load(bind.mainGetLocalOption(key: _historyKey));

  String _folderKey(bool local) =>
      local ? 'xn-local-folders' : 'xn-remote-folders-$device';
  List<String> folders(bool local) =>
      storedLines(bind.mainGetLocalOption(key: _folderKey(local)), 24, 4096);

  Future<void> toggleFolder(bool local, String path) async {
    if (path.isEmpty || path == '.' || path == '..' || path.length > 4096) {
      throw const FormatException('此目录无法收藏');
    }
    final values = folders(local);
    if (!values.remove(path)) {
      if (values.length >= 24) {
        throw const FormatException('最多收藏 24 个目录，请先移除一个');
      }
      values.insert(0, path);
    }
    await bind.mainSetLocalOption(
        key: _folderKey(local),
        value: values.isEmpty ? '' : jsonEncode(values));
  }

  void _sync() {
    if (_closed) return;
    for (final job in model.jobController.jobTable) {
      if (job.type != JobType.transfer) continue;
      jobs[job.id] = job;
      final status = transferStatus(job);
      if (TransferReceipt.labels.containsKey(status)) {
        _finished.putIfAbsent(job.id, DateTime.now);
        if (status == 'ok' || status == 'skipped') {
          final plan = _plans.remove(job.id);
          if (plan?.staged == true) unawaited(discard(plan!.entry.path));
        }
      }
    }
    notifyListeners();
  }

  Future<void> clearHistory() async {
    await bind.mainSetLocalOption(key: _historyKey, value: '');
    previous.clear();
    if (!_closed) notifyListeners();
  }

  Future<void> _archive(List<TransferReceipt> rows) async {
    try {
      await bind.mainSetLocalOption(key: _historyKey, value: jsonEncode(rows));
    } catch (_) {
      debugPrint('XNRemote transfer history unavailable');
    }
  }

  @override
  void dispose() {
    _subscription.cancel();
    _closed = true;
    if (jobs.isNotEmpty) {
      final receipts = jobs.values.toList().reversed.map((job) {
        final result = transferStatus(job);
        return TransferReceipt(
            receiptName(job.jobName),
            job.isRemoteToLocal,
            job.totalSize,
            _finished[job.id] ?? DateTime.now(),
            TransferReceipt.labels.containsKey(result) ? result : 'left');
      });
      unawaited(_archive([...receipts, ...previous].take(100).toList()));
    }
    for (final path in _staged.keys.toList()) {
      unawaited(discard(path));
    }
    super.dispose();
  }

  Future<void> cancel(JobProgress job) async {
    if (!active || transferStatus(job) != 'active') return;
    await model.jobController.cancelJob(job.id);
    if (!active || transferStatus(job) != 'active') return;
    model.jobController
        .updateJobStatus(job.id, error: 'cancel', state: JobState.done);
  }

  bool canRetry(JobProgress job) =>
      _plans.containsKey(job.id) &&
      !_retried.contains(job.id) &&
      ['error', 'cancel'].contains(transferStatus(job));

  Future<void> retry(JobProgress job) async {
    if (!active || !canRetry(job)) return;
    final plan = _plans[job.id]!;
    final from =
        job.isRemoteToLocal ? model.remoteController : model.localController;
    final dest = from.getOtherSideDirectoryData();
    if (dest.directory.path != plan.target ||
        (!plan.staged && from.directory.value.path != plan.source)) {
      throw const FormatException('请先返回原始来源目录和目标目录再重试');
    }
    _retried.add(job.id);
    try {
      var entry = plan.entry;
      if (plan.staged) {
        if (!await File(entry.path).exists()) {
          throw const FormatException('临时文件已释放，请重新选择');
        }
      } else {
        if (!await from.refresh()) throw const FormatException('当前无法读取原文件夹');
        final matches = from.directory.value.entries.where(
            (e) => e.path == entry.path && e.entryType == entry.entryType);
        if (matches.isEmpty) throw const FormatException('来源已变更，请重新选择文件');
        entry = matches.first;
      }
      if (!active ||
          from.getOtherSideDirectoryData().directory.path != plan.target ||
          (!plan.staged && from.directory.value.path != plan.source)) {
        throw const FormatException('传输目录已变化，请重新确认');
      }
      await send(from, SelectedItems(isLocal: from.isLocal)..add(entry), dest);
    } catch (_) {
      _retried.remove(job.id);
      rethrow;
    }
  }

  Future<void> send(
      FileController from, SelectedItems items, DirectoryData dest) async {
    if (!active ||
        dest.directory.path.isEmpty ||
        items.isLocal != from.isLocal ||
        items.items.isEmpty) {
      throw const FormatException('请等待两端目录加载后重试');
    }
    final table = model.jobController.jobTable;
    final start = table.length;
    final entries = {for (final entry in items.items) entry.path: entry};
    // sendFiles allocates the batch before awaiting empty-folder handling.
    final sending = from.sendFiles(items, dest);
    for (final job in table.skip(start)) {
      if (job.type != JobType.transfer) continue;
      final entry = entries[job.jobName];
      if (entry != null) {
        _plans[job.id] = _Retry(entry, from.directory.value.path,
            dest.directory.path, _staged.containsKey(entry.path));
      }
    }
    _sync();
    await sending;
  }

  Future<Entry> stage(String uri, String name) async {
    if (!active ||
        Uri.tryParse(uri)?.scheme != 'content' ||
        !shareNameAllowed(name,
            windows: model.remoteController.options.value.isWindows)) {
      throw const FormatException('选择的文件名不适用于目标设备');
    }
    final root = await getApplicationSupportDirectory();
    final dir = await root.createTemp('xn-outgoing-');
    final file = File('${dir.path}/$name');
    try {
      final ok = await gFFI.invokeMethod(AndroidChannel.kImportFile,
          {'uri': uri, 'path': file.path, 'overwrite': false});
      if (!ok || !active) throw const FormatException('无法准备所选文件');
      _staged[file.path] = dir;
      return Entry()
        ..name = name
        ..path = file.path
        ..size = await file.length();
    } catch (_) {
      _staged[file.path] = dir;
      await discard(file.path);
      rethrow;
    }
  }

  Future<void> discard(String path) async {
    final dir = _staged.remove(path);
    if (dir == null || File(path).parent.path != dir.path) return;
    try {
      if (await FileSystemEntity.type(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) return;
      if (await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.file) {
        await File(path).delete();
      }
      await dir.delete();
    } on FileSystemException {
      debugPrint('XNRemote: could not release temporary transfer file');
      if (!_closed) _staged[path] = dir;
    }
  }
}
