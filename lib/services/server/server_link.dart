import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'transport_stub.dart' if (dart.library.js_interop) 'transport_web.dart' as net;

class ServerLink extends ChangeNotifier {
  ServerLink._();
  static final ServerLink instance = ServerLink._();

  bool available = false;
  bool online = true;
  int rev = 0;
  String? remoteText;
  DateTime? savedAt;

  String? _pending;
  bool _sending = false;
  Timer? _poll;
  bool _started = false;

  void Function(String text, {required bool conflict, required bool fromPhone})? onRemote;

  bool get busy => _sending || _pending != null;
  bool get cloud => kIsWeb && net.cloudAccount != null;
  bool conflicted = false;
  bool remoteAvailable = false;
  bool authExpired = false;
  bool draftSaved = true;
  String? _recovery;
  bool get hasRecovery => _recovery != null || _pending != null;

  void openCloudAccount() => net.openCloudAccount();
  void reloadCloud() => net.reloadCloud();
  void discardDraftAndReload() {
    if (_sending) return;
    _pending = null;
    _recovery = null;
    net.clearCloudDraft();
    net.reloadCloud();
  }
  void beforeLeave(void Function() callback) => net.beforeLeave(callback);
  void downloadRecovery() {
    final text = _pending ?? _recovery;
    if (text == null) return;
    net.download('coahOS-unsynced-backup.json', Uint8List.fromList(utf8.encode(text)), 'application/json');
  }

  void _saveDraft(String text, int base) {
    if (!cloud) return;
    _recovery = text;
    draftSaved = net.writeCloudDraft(jsonEncode({'rev': base, 'state': text}));
  }

  static String? get person => kIsWeb ? net.personName : null;

  void signOut() => net.signOut();

  Future<void> connect() async {
    if (!kIsWeb || !net.transportAvailable) return;
    final r = await net.send('GET', 'api/state');
    if (r.status == 204 || (r.ok && (r.headers['content-type'] ?? '').contains('json'))) {
      available = true;
      rev = int.tryParse(r.headers['x-gymmane-rev'] ?? '') ?? 0;
      remoteText = r.status == 204 ? null : utf8.decode(r.bytes ?? Uint8List(0));
    }
    if (cloud) {
      if (!available || remoteText == null) {
        throw StateError('The signed-in cloud workspace is unavailable.');
      }
      final saved = net.readCloudDraft();
      if (saved != null) {
        try {
          final draft = jsonDecode(saved) as Map<String, dynamic>;
          final text = draft['state'] as String;
          if (text == remoteText) {
            net.clearCloudDraft();
          } else if (draft['rev'] == rev) {
            _pending = text;
            _recovery = text;
            remoteText = text;
          } else {
            // Never replace a newer cloud revision with an older draft.
            _recovery = text;
            conflicted = true;
          }
        } catch (_) {
          // A corrupt recovery record is not silently uploaded.
        }
      }
    }
  }

  void start() {
    if (!available || _started) return;
    _started = true;
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => check());
    net.onPageVisible(check);
    if (cloud && _pending != null && !_sending && !conflicted) {
      unawaited(_drain());
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void push(String text) {
    if (!available || (text == remoteText && _pending == null)) return;
    // A recovery from another revision is immutable until explicitly resolved.
    if (cloud && (conflicted || authExpired) && _recovery != null) return;
    _pending = text;
    if (cloud) {
      _saveDraft(text, rev);
      notifyListeners();
      if (conflicted || authExpired) return;
    }
    if (!_sending) unawaited(_drain());
  }

  void _setOnline(bool v) {
    if (online == v) return;
    online = v;
    notifyListeners();
  }

  Future<void> _drain() async {
    _sending = true;
    var wait = 2;
    try {
      while (_pending != null) {
        final text = _pending!;
        _pending = null;
        final r = await net.send('PUT', 'api/state',
            body: Uint8List.fromList(utf8.encode(text)),
            headers: {'content-type': 'application/json', 'x-gymmane-base-rev': '$rev'});
        if (r.ok) {
          _setOnline(true);
          wait = 2;
          try {
            rev = (jsonDecode(utf8.decode(r.bytes!))['rev'] as num).toInt();
          } catch (_) {}
          remoteText = text;
          savedAt = DateTime.now();
          if (cloud) {
            remoteAvailable = false;
            if (_pending == null) {
              _recovery = null;
              net.clearCloudDraft();
              draftSaved = true;
            } else {
              _saveDraft(_pending!, rev);
            }
            notifyListeners();
          }
          continue;
        }
        if (cloud && (r.status == 409 || r.status == 401 || r.status == 403 || r.status == 400 || r.status == 413)) {
          _pending ??= text;
          _saveDraft(_pending!, rev);
          String? error;
          try {
            error = (jsonDecode(utf8.decode(r.bytes!)) as Map)['error'] as String?;
          } catch (_) {}
          authExpired = r.status == 401 || r.status == 403 || error == 'account_changed';
          conflicted = !authExpired;
          _setOnline(true);
          notifyListeners();
          break;
        }
        if (r.status == 409) {
          _setOnline(true);
          _pending = null;
          await _pull(conflict: true);
          break;
        }
        _setOnline(false);
        _pending ??= text;
        if (cloud) _saveDraft(_pending!, rev);
        await Future<void>.delayed(Duration(seconds: wait));
        wait = wait >= 30 ? 30 : wait * 2;
      }
    } finally {
      _sending = false;
      if (cloud) notifyListeners();
    }
  }

  Future<void> check() async {
    if (!available || busy || (cloud && (conflicted || authExpired))) return;
    final r = await net.send('GET', 'api/rev');
    if (!r.ok) {
      if (cloud && (r.status == 401 || r.status == 403 || r.status == 409)) {
        authExpired = true;
        notifyListeners();
      }
      _setOnline(false);
      return;
    }
    _setOnline(true);
    try {
      final remote = (jsonDecode(utf8.decode(r.bytes!))['rev'] as num).toInt();
      if (remote > rev) {
        if (cloud) {
          remoteAvailable = true;
          notifyListeners();
        } else {
          await _pull();
        }
      }
    } catch (_) {}
  }

  Future<void> _pull({bool conflict = false}) async {
    final r = await net.send('GET', 'api/state');
    if (!r.ok || r.bytes == null) return;
    rev = int.tryParse(r.headers['x-gymmane-rev'] ?? '') ?? rev;
    final text = utf8.decode(r.bytes!);
    remoteText = text;
    onRemote?.call(text, conflict: conflict, fromPhone: r.headers['x-gymmane-source'] == 'phone');
  }

  Future<Map<String, dynamic>?> _json(String method, String path) async {
    final r = await net.send(method, path);
    if (!r.ok || r.bytes == null) return null;
    try {
      final v = jsonDecode(utf8.decode(r.bytes!));
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> info() => available ? _json('GET', 'api/info') : Future.value(null);

  Future<Map<String, dynamic>?> scanPhone() async {
    if (!available) return null;
    final r = await _json('POST', 'api/sync/scan');
    if (r?['imported'] == true) await check();
    return r;
  }

  Future<Map<String, dynamic>?> exportForPhone() => available ? _json('POST', 'api/sync/export') : Future.value(null);

  String mediaUrl(String name) => net.mediaUrl(name);

  Future<bool> putMedia(String name, Uint8List bytes) async {
    if (!available) return false;
    final r = await net.send('PUT', 'api/media/${Uri.encodeComponent(name)}',
        body: bytes, headers: {'content-type': 'application/octet-stream'});
    return r.ok;
  }

  Future<Uint8List?> getMedia(String name) async {
    if (!available) return null;
    final r = await net.send('GET', 'api/media/${Uri.encodeComponent(name)}');
    return r.ok ? r.bytes : null;
  }

  Future<Uint8List?> fetchBytes(String url) async {
    final r = await net.send('GET', url);
    return r.ok ? r.bytes : null;
  }

  Future<void> deleteMedia(String name) async {
    if (!available) return;
    await net.send('DELETE', 'api/media/${Uri.encodeComponent(name)}');
  }
}
