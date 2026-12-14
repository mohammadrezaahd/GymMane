import 'package:flutter/foundation.dart';

import 'cloud_api.dart';
import 'cloud_training.dart';

abstract class CloudVault {
  Future<CloudJson?> read();
  Future<void> write(CloudJson value);
  Future<void> clear();
}

class CloudBinding {
  const CloudBinding(this.key, this.id, this.label, this.baseline);
  final String key, id, label;
  final CloudBaseline? baseline;
  CloudJson toJson() => {
    'version': 1, 'key': key, 'id': id, 'label': label, 'baseline': baseline?.toJson(),
  };
  factory CloudBinding.fromJson(CloudJson value) {
    final key = value['key'], id = value['id'], label = value['label'];
    if (value['version'] != 1 || key is! String || !validCloudCredential(key) ||
        id is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(id) || label is! String) {
      throw const CloudFailure('Stored account is unavailable. Sign in again.');
    }
    return CloudBinding(key, id, label, CloudBaseline.fromJson(value['baseline']));
  }
}

class CloudReview {
  CloudReview(this.remote, CloudJson local, this.initial)
      : localHash = trainingFingerprint(local),
        localCounts = TrainingCounts(local),
        remoteCounts = TrainingCounts(remote.state);
  final CloudRemote remote;
  final String localHash;
  final TrainingCounts localCounts, remoteCounts;
  final bool initial;
}

enum CloudChoice { phone, cloud }

/// Local changes are durable in the existing native store before sync starts.
/// Only one operation is in flight. Separate last-local/last-remote hashes
/// avoid ping-pong when Flutter normalizes an imported JSON snapshot.
class CloudSyncController extends ChangeNotifier {
  CloudSyncController({
    required this.api, required this.vault, required this.snapshot,
    required this.apply, required this.backup,
  });

  final CloudApi api;
  final CloudVault vault;
  final CloudJson Function() snapshot;
  final Future<CloudJson> Function(CloudJson merged) apply;
  final Future<void> Function(CloudJson data, String source) backup;

  CloudBinding? _binding;
  CloudAccount? account;
  CloudReview? review;
  bool initialized = false, busy = false, authFailed = false;
  String message = 'Loading account…';
  String? error;
  DateTime? lastSync;

  bool get connected => _binding != null;
  bool get enabled => _binding?.baseline != null;
  bool get autoAllowed => initialized && enabled && review == null && !authFailed && !busy;
  String? get label => _binding?.label;
  String? get username => account?.username;
  bool get legacyAccount => _binding != null && legacyCloudKey(_binding!.key);
  int? get revision => account?.revision ?? _binding?.baseline?.revision;
  int? get grants => account?.grants;

  Future<void> initialize() async {
    if (initialized) return;
    try {
      final stored = await vault.read();
      if (stored != null) _binding = CloudBinding.fromJson(stored);
      message = !connected ? 'Not connected. Local training stays available.' :
          enabled ? 'Connected. Checking cloud when online.' : 'Account connected. Review your first sync.';
    } catch (_) {
      error = 'Secure account storage could not be read. Sign in again or clear the saved connection.';
      message = 'Account unavailable.';
    } finally {
      initialized = true;
      notifyListeners();
    }
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (busy || !initialized) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await operation();
    } on CloudFailure catch (e) {
      error = e.message;
      if (e.status == 401) authFailed = true;
    } catch (_) {
      error = 'Could not complete the cloud operation. Your local data is retained.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _bind(String key, {CloudBinding? previous}) async {
    if (connected && !identical(previous, _binding)) {
      throw const CloudFailure('Sign out before connecting another account.');
    }
    if (!validCloudCredential(key)) throw const CloudFailure('Invalid coahOS account credential.');
    try {
      final result = await api.status(key);
      if (previous != null && result.id != previous.id) {
        throw const CloudFailure('Use the same account, or sign out before switching accounts.');
      }
      final binding = CloudBinding(key, result.id, result.label, previous?.baseline);
      await vault.write(binding.toJson());
      _binding = binding;
      account = result;
      review = null;
      authFailed = false;
      message = enabled ? 'Signed in. Training sync settings retained.' : 'Account connected. Review and enable training sync.';
    } catch (_) {
      if (deviceCloudToken(key)) {
        // Best effort: avoid keeping a session that was not saved on device.
        try { await api.logoutDevice(key); } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> signIn(String key) => _run(() => _bind(key.trim()));

  Future<void> signInWithPassword(String username, String password) => _run(() async {
    final previous = _binding;
    if (previous != null && !legacyAccount && !authFailed) {
      throw const CloudFailure('Sign out before connecting another account.');
    }
    final token = await api.loginPassword(username.trim(), password);
    await _bind(token, previous: previous);
    if (previous != null && deviceCloudToken(previous.key)) {
      try { await api.logoutDevice(previous.key); } catch (_) {}
    }
  });

  Future<void> registerWithPassword(String username, String password, {String? label}) => _run(() async {
    final previous = _binding;
    if (previous != null && !legacyAccount) throw const CloudFailure('Sign out before creating another account.');
    final token = await api.registerPassword(username.trim(), password, label: label?.trim(), legacyKey: previous?.key);
    // Upgrade the same account in place; keep the existing sync baseline.
    await _bind(token, previous: previous);
  });

  /// Return the generated key even if secure storage fails after creation,
  /// so a successful server account creation cannot silently lock out its owner.
  Future<String?> createAccount(String label) async {
    String? created;
    await _run(() async {
      if (connected) throw const CloudFailure('Sign out before creating another account.');
      final name = label.trim();
      if (name.isEmpty || name.length > 80) throw const CloudFailure('Enter a display name (1–80 characters).');
      created = await api.create(name);
      await _bind(created!);
    });
    return created;
  }

  Future<void> disconnect() => _run(() async {
    final previous = _binding;
    String? warning;
    if (previous != null && deviceCloudToken(previous.key)) {
      try { await api.logoutDevice(previous.key); }
      catch (_) { warning = 'Signed out locally. The server session could not be revoked; it expires automatically.'; }
    }
    await vault.clear();
    _binding = null;
    account = null;
    review = null;
    authFailed = false;
    lastSync = null;
    message = 'Signed out on this phone. Local data and ChatGPT grants were retained.';
    error = warning;
  });

  Future<void> pauseSync() => _run(() async {
    final binding = _binding;
    if (binding == null) return;
    final next = CloudBinding(binding.key, binding.id, binding.label, null);
    await vault.write(next.toJson());
    _binding = next;
    review = null;
    message = 'Sync paused. Your data stays on this phone and in the cloud.';
  });

  Future<void> refreshAccount() => _run(() async {
    final binding = _binding;
    if (binding == null) return;
    final result = await api.status(binding.key);
    if (result.id != binding.id) throw const CloudFailure('Account identity changed.');
    account = result;
    authFailed = false;
    message = enabled ? 'Account connected.' : 'Account connected. Review your first sync.';
  });

  Future<void> revokeChatGPT() => _run(() async {
    final binding = _binding;
    if (binding == null) return;
    await api.revoke(binding.key);
    account = await api.status(binding.key);
    message = 'ChatGPT authorizations revoked. Training data is unchanged.';
  });

  Future<CloudRemote> _read(CloudBinding binding) async {
    final remote = await api.read(binding.key);
    if (remote.account.id != binding.id) throw const CloudFailure('Account identity changed.');
    account = remote.account;
    authFailed = false;
    return remote;
  }

  bool _active(CloudJson local, CloudRemote remote) =>
      cloudWorkoutActive(local) || cloudWorkoutActive(remote.state);

  void _waiting() {
    review = null;
    message = 'Sync deferred until the active workout is finished.';
  }

  Future<void> _baseline(CloudBinding binding, String localHash, String remoteHash, int rev) async {
    final next = CloudBinding(binding.key, binding.id, account?.label ?? binding.label,
        CloudBaseline(localHash, remoteHash, rev));
    final previous = binding.baseline;
    if (previous?.local != localHash || previous?.remote != remoteHash ||
        previous?.revision != rev || binding.label != next.label) {
      await vault.write(next.toJson());
    }
    _binding = next;
    review = null;
    lastSync = DateTime.now();
    message = 'Training data synced. Cloud revision $rev.';
  }

  Future<void> _upload(CloudBinding binding, CloudJson local, CloudRemote remote) async {
    final projection = trainingProjection(local);
    final sent = trainingFingerprint(projection);
    final rev = await api.write(binding.key, projection, remote.account.revision);
    await _baseline(binding, sent, sent, rev);
    // Refresh display counts/grants without risking the committed baseline.
    try {
      final updated = await api.status(binding.key);
      if (updated.id == binding.id) account = updated;
    } catch (_) {}
  }

  Future<void> _download(CloudBinding binding, CloudJson local, CloudRemote remote) async {
    // Backup before applying. Re-read the current phone state after I/O: a
    // newly completed set or local edit must never be silently overwritten.
    final expected = trainingFingerprint(local);
    await backup(copyCloudJson(local), 'phone');
    final latest = snapshot();
    if (_active(latest, remote)) {
      _waiting();
      return;
    }
    if (trainingFingerprint(latest) != expected) {
      review = CloudReview(remote, latest, binding.baseline == null);
      message = 'Phone data changed during sync. Review both copies.';
      return;
    }
    final applied = await apply(replaceTraining(latest, remote.state));
    await _baseline(binding, trainingFingerprint(applied), trainingFingerprint(remote.state), remote.account.revision);
  }

  Future<void> syncNow({bool automatic = false}) {
    if (automatic && !autoAllowed) return Future.value();
    return _run(() async {
      final binding = _binding;
      if (binding == null) return;
      if (cloudWorkoutActive(snapshot())) {
        _waiting();
        return;
      }
      final remote = await _read(binding);
      final local = snapshot();
      if (_active(local, remote)) {
        _waiting();
        return;
      }
      final decision = decideTrainingSync(local, remote.state, binding.baseline);
      switch (decision) {
        case SyncDecision.review:
        case SyncDecision.conflict:
          review = CloudReview(remote, local, binding.baseline == null);
          message = binding.baseline == null
              ? 'Choose the starting copy. Sync is not enabled yet.'
              : 'Phone and cloud both changed. Automatic sync is paused.';
          break;
        case SyncDecision.unchanged:
          await _baseline(binding, trainingFingerprint(local), trainingFingerprint(remote.state), remote.account.revision);
          break;
        case SyncDecision.upload:
          await _upload(binding, local, remote);
          break;
        case SyncDecision.download:
          await _download(binding, local, remote);
          break;
        case SyncDecision.activeWorkout:
          _waiting();
          break;
      }
    });
  }

  /// Resolve only the exact revision and phone snapshot that the user reviewed.
  Future<void> resolve(CloudChoice choice, CloudReview shown) => _run(() async {
    final binding = _binding;
    if (binding == null || !identical(shown, review)) return;
    final remote = await _read(binding);
    final local = snapshot();
    if (_active(local, remote)) {
      _waiting();
      return;
    }
    if (remote.account.revision != shown.remote.account.revision ||
        trainingFingerprint(local) != shown.localHash) {
      review = CloudReview(remote, local, binding.baseline == null);
      message = 'Data changed since review. Check the updated copies again.';
      return;
    }
    if (trainingFingerprint(local) == trainingFingerprint(remote.state)) {
      await _baseline(binding, trainingFingerprint(local), trainingFingerprint(remote.state), remote.account.revision);
    } else if (choice == CloudChoice.phone) {
      // Preserve the cloud training copy before replacing it. The server
      // enforces the same revision and retains unrelated cloud fields.
      await backup(trainingProjection(remote.state), 'cloud');
      final latest = snapshot();
      if (_active(latest, remote) || trainingFingerprint(latest) != shown.localHash) {
        review = CloudReview(remote, latest, binding.baseline == null);
        message = 'Phone data changed. Review again before replacing cloud data.';
        return;
      }
      await _upload(binding, latest, remote);
    } else {
      await _download(binding, local, remote);
    }
  });
}
