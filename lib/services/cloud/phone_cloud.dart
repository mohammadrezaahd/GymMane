import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../../state/fit_state.dart';
import '../file_share.dart';
import '../local_store.dart';
import 'android_cloud_vault.dart';
import 'cloud_api.dart';
import 'cloud_sync_controller.dart';
import 'cloud_training.dart';

/// Android only; no startup network dependency and no background worker.
class PhoneCloud with WidgetsBindingObserver {
  PhoneCloud._();
  static final instance = PhoneCloud._();
  static bool get available => instance._enabled;
  bool _enabled = false, _foreground = true;
  Timer? _poll, _debounce;

  late final CloudSyncController controller = CloudSyncController(
    api: NativeCloudApi(),
    vault: AndroidCloudVault(),
    snapshot: () {
      fit.flushPendingSave();
      return copyCloudJson(fit.toJson());
    },
    apply: (merged) async {
      if (fit.isSessionActive || fit.activeRoutineRun != null) {
        throw const CloudFailure('Finish the active workout before applying cloud data.');
      }
      if (!fit.tryApplyBackup(merged, quiet: true)) {
        throw const CloudFailure('Cloud data could not be restored. Your recovery copy was retained.');
      }
      fit.flushPendingSave();
      final applied = copyCloudJson(fit.toJson());
      if (!await Store.instance.confirmNativeSnapshot(applied)) {
        throw const CloudFailure('Phone save could not be confirmed. Export your recovery copy.');
      }
      return applied;
    },
    backup: (data, source) async {
      final dir = await _recoveryDir();
      final file = File('${dir.path}/coahOS-before-$source-${DateTime.now().microsecondsSinceEpoch}.json');
      await file.writeAsString(jsonEncode(data), flush: true);
    },
  );

  void start({required bool watch}) {
    if (_enabled || kIsWeb || watch || defaultTargetPlatform != TargetPlatform.android) return;
    _enabled = true;
    WidgetsBinding.instance.addObserver(this);
    Store.instance.onLocalSaved = _schedule;
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    await controller.initialize();
    if (_foreground) {
      _schedule();
      _startPoll();
    }
  }

  void _startPoll() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 45), (_) {
      if (_foreground) unawaited(controller.syncNow(automatic: true));
    });
  }

  void _schedule() {
    if (!_foreground || !controller.autoAllowed) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), () {
      if (_foreground) unawaited(controller.syncNow(automatic: true));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      _schedule();
      _startPoll();
    } else {
      _poll?.cancel();
      _debounce?.cancel();
      fit.flushPendingSave();
    }
  }

  Future<Directory> _recoveryDir() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/cloud_recovery').create(recursive: true);
  }

  Future<List<File>> recoveryFiles() async {
    final dir = await _recoveryDir();
    final list = (await dir.list().toList()).whereType<File>()
        .where((f) => f.path.endsWith('.json')).toList();
    list.sort((a, b) => b.path.compareTo(a.path));
    return list;
  }

  Future<void> exportRecovery(File file) async {
    final name = file.uri.pathSegments.last;
    if (!(await recoveryFiles()).any((f) => f.path == file.path)) {
      throw const CloudFailure('Recovery file unavailable.');
    }
    await shareFile(name, await file.readAsBytes(), mime: 'application/json', subject: 'coahOS recovery backup');
  }
}
