import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/services/cloud/cloud_api.dart';
import 'package:gymmane/services/cloud/cloud_sync_controller.dart';
import 'package:gymmane/services/cloud/cloud_training.dart';

const id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const key = 'ck_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const deviceToken = 'ds_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.ccccccccccccccccccccccccccccccccccccccccccc';

CloudJson state([String name = 'Phone routine']) => {
  'routines': [{'id': 'r1', 'n': name, 'ex': ['EIeI8Vf']}],
  'sessions': [], 'custom': [], 'savedPlans': [], 'customGear': [],
  'bodyweight': [], 'weeklyPlan': {}, 'planExtras': {}, 'units': 'kg',
};

class FakeVault implements CloudVault {
  CloudJson? saved;
  bool failWrite = false;
  @override
  Future<CloudJson?> read() async => saved == null ? null : copyCloudJson(saved!);
  @override
  Future<void> write(CloudJson value) async {
    if (failWrite) throw StateError('vault failure');
    saved = copyCloudJson(value);
  }
  @override
  Future<void> clear() async => saved = null;
}

class FakeApi implements CloudApi {
  CloudJson remote = state('Cloud routine')..['nutrition'] = {'keep': true};
  int rev = 1, writes = 0, grants = 1;
  bool offline = false, rejectWrite = false;
  int logouts = 0;
  String? registeredLegacyKey;
  String identity = id;

  void check() {
    if (offline) throw const CloudFailure('Offline');
  }

  @override
  Future<String> create(String label) async { check(); return key; }

  @override
  Future<String> registerPassword(String username, String password, {String? label, String? legacyKey}) async {
    check(); registeredLegacyKey = legacyKey; return deviceToken;
  }
  @override
  Future<String> loginPassword(String username, String password) async { check(); return deviceToken; }
  @override
  Future<void> logoutDevice(String token) async { check(); logouts++; }

  @override
  Future<CloudAccount> status(String key) async {
    check();
    return CloudAccount.fromJson({'account_id': identity, 'label': 'Synthetic QA', 'revision': rev, 'connected_grants': grants});
  }

  @override
  Future<CloudRemote> read(String key) async => CloudRemote(await status(key), copyCloudJson(remote));

  @override
  Future<int> write(String key, CloudJson training, int revision) async {
    check();
    if (rejectWrite || revision != rev) throw const CloudFailure('Conflict', status: 409);
    writes++;
    remote = replaceTraining(remote, training);
    return ++rev;
  }

  @override
  Future<void> revoke(String key) async { check(); grants = 0; }

  void edit(String name) { remote['routines'][0]['n'] = name; rev++; }
}

class Fixture {
  final api = FakeApi();
  final vault = FakeVault();
  CloudJson phone = state()..['photos'] = ['private']..['nutrition'] = {'local': true};
  final backups = <(String, CloudJson)>[];
  int applies = 0;
  bool normalize = false;
  void Function()? duringBackup;
  late final cloud = make();

  CloudSyncController make() => CloudSyncController(
    api: api, vault: vault, snapshot: () => copyCloudJson(phone),
    apply: (data) async {
      applies++; phone = copyCloudJson(data);
      if (normalize) phone['rest'] = 90;
      return copyCloudJson(phone);
    },
    backup: (data, source) async {
      backups.add((source, copyCloudJson(data)));
      duringBackup?.call();
    },
  );

  Future<void> signIn() async {
    await cloud.initialize(); await cloud.signIn(key);
  }

  Future<void> enable([CloudChoice choice = CloudChoice.phone]) async {
    await signIn();
    await cloud.syncNow();
    await cloud.resolve(choice, cloud.review!);
    expect(cloud.enabled, true);
  }
}

void main() {
  test('password sign-in stores only device credential and revokes it on logout', () async {
    final f = Fixture();
    await f.cloud.initialize();
    await f.cloud.signInWithPassword('synthetic-user', 'synthetic-password');
    expect(f.cloud.connected, true);
    expect(f.cloud.legacyAccount, false);
    expect(f.vault.saved!['key'], deviceToken);
    expect(f.vault.saved.toString().contains('synthetic-password'), false);
    final restarted = f.make();
    await restarted.initialize();
    expect(restarted.connected, true);
    await restarted.disconnect();
    expect(f.api.logouts, 1);
    expect(f.vault.saved, isNull);
  });

  test('legacy upgrade keeps the same identity and sync baseline', () async {
    final f = Fixture();
    await f.enable();
    final baseline = f.vault.saved!['baseline'];
    await f.cloud.registerWithPassword('legacy-upgrade', 'synthetic-password');
    expect(f.api.registeredLegacyKey, key);
    expect(f.cloud.connected, true);
    expect(f.cloud.legacyAccount, false);
    expect(f.vault.saved!['key'], deviceToken);
    expect(f.vault.saved!['baseline'], baseline);
    expect(f.cloud.enabled, true);
    expect(f.api.writes, 1);
  });

  test('migration to a different account fails without changing saved identity', () async {
    final f = Fixture();
    await f.enable();
    f.api.identity = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    await f.cloud.signInWithPassword('different-user', 'synthetic-password');
    expect(f.cloud.error, isNotNull);
    expect(f.vault.saved!['key'], key);
    expect(f.vault.saved!['id'], id);
    expect(f.api.logouts, 1);
  });

  test('training projection excludes private device fields and keeps stable ordering', () {
    final local = state()..['nutrition'] = {'secret': true}..['photos'] = ['local'];
    final projected = trainingProjection(local);
    expect(projected.containsKey('nutrition'), false);
    expect(projected.containsKey('photos'), false);
    expect(trainingFingerprint(local), trainingFingerprint(projected));
    final merged = replaceTraining(local, state('New'));
    expect(merged['nutrition'], local['nutrition']);
    expect(merged['photos'], local['photos']);
    expect(merged['routines'][0]['n'], 'New');
  });

  test('first sign-in never uploads without explicit reviewed choice', () async {
    final f = Fixture();
    await f.signIn();
    await f.cloud.syncNow(automatic: true);
    expect(f.api.writes, 0);
    await f.cloud.syncNow();
    expect(f.cloud.review!.initial, true);
    expect(f.api.writes, 0);
    await f.cloud.resolve(CloudChoice.phone, f.cloud.review!);
    expect(f.api.writes, 1);
    expect(f.backups.single.$1, 'cloud');
    expect(f.api.remote['nutrition'], {'keep': true});
    expect(f.cloud.enabled, true);
  });

  test('offline phone edit survives restart, uploads after connection returns', () async {
    final f = Fixture();
    await f.enable();
    f.api.offline = true;
    f.phone['routines'][0]['n'] = 'Offline edit';
    await f.cloud.syncNow();
    expect(f.cloud.error, isNotNull);
    expect(f.api.writes, 1);
    final restarted = f.make();
    await restarted.initialize();
    expect(restarted.enabled, true);
    f.api.offline = false;
    await restarted.syncNow();
    expect(f.api.remote['routines'][0]['n'], 'Offline edit');
    expect(f.api.writes, 2);
    expect(restarted.error, isNull);
  });

  test('remote MCP edit downloads without changing unrelated phone data', () async {
    final f = Fixture();
    await f.enable();
    f.api.edit('MCP edit');
    await f.cloud.syncNow();
    expect(f.phone['routines'][0]['n'], 'MCP edit');
    expect(f.phone['photos'], ['private']);
    expect(f.phone['nutrition'], {'local': true});
    expect(f.backups.last.$1, 'phone');
    expect(f.applies, 1);
  });

  test('simultaneous edits never overwrite; stale conflict confirmation is rejected', () async {
    final f = Fixture();
    await f.enable();
    f.phone['routines'][0]['n'] = 'Local edit';
    f.api.edit('MCP edit');
    await f.cloud.syncNow();
    final shown = f.cloud.review!;
    expect(shown.initial, false);
    expect(f.api.writes, 1);
    expect(f.applies, 0);
    f.api.edit('Newer MCP edit');
    await f.cloud.resolve(CloudChoice.phone, shown);
    expect(f.api.writes, 1);
    expect(f.cloud.review!.remote.account.revision, f.api.rev);
    await f.cloud.resolve(CloudChoice.phone, f.cloud.review!);
    expect(f.api.remote['routines'][0]['n'], 'Local edit');
    expect(f.backups.last.$2['routines'][0]['n'], 'Newer MCP edit');
  });

  test('active local or cloud workout defers synchronization', () async {
    final f = Fixture();
    await f.enable();
    f.phone['live'] = {'id': 'active'};
    f.api.edit('Remote');
    await f.cloud.syncNow();
    expect(f.applies, 0);
    f.phone.remove('live');
    f.api.remote['activeRoutine'] = {'id': 'active'};
    await f.cloud.syncNow();
    expect(f.applies, 0);
    f.api.remote.remove('activeRoutine');
    await f.cloud.syncNow();
    expect(f.applies, 1);
  });

  test('phone edit during backup aborts download instead of losing the edit', () async {
    final f = Fixture();
    await f.enable();
    f.api.edit('Remote');
    f.duringBackup = () => f.phone['routines'][0]['n'] = 'New phone edit';
    await f.cloud.syncNow();
    expect(f.applies, 0);
    expect(f.phone['routines'][0]['n'], 'New phone edit');
    expect(f.cloud.review, isNotNull);
  });

  test('normalized Flutter restore does not cause a redundant upload', () async {
    final f = Fixture()..normalize = true;
    await f.enable(CloudChoice.cloud);
    expect(f.applies, 1);
    await f.cloud.syncNow();
    expect(f.api.writes, 0);
    expect(f.applies, 1);
  });

  test('server revision rejection and identity changes keep local data', () async {
    final f = Fixture();
    await f.enable();
    f.phone['routines'][0]['n'] = 'Local edit';
    f.api.rejectWrite = true;
    await f.cloud.syncNow();
    expect(f.cloud.error, isNotNull);
    expect(f.api.writes, 1);
    f.api.rejectWrite = false;
    f.api.identity = 'b' * 64;
    await f.cloud.syncNow();
    expect(f.api.writes, 1);
    expect(f.applies, 0);
  });

  test('pause/sign out retain training and grant; explicit revoke is separate', () async {
    final f = Fixture();
    await f.enable();
    await f.cloud.pauseSync();
    expect(f.cloud.enabled, false);
    expect(f.cloud.connected, true);
    await f.cloud.disconnect();
    expect(f.vault.saved, isNull);
    expect(f.api.grants, 1);
    expect(f.phone['routines'][0]['n'], 'Phone routine');
    await f.cloud.signIn(key);
    expect(f.cloud.enabled, false);
    await f.cloud.revokeChatGPT();
    expect(f.api.grants, 0);
  });

  test('successful signup key remains recoverable if vault write fails', () async {
    final f = Fixture();
    await f.cloud.initialize();
    f.vault.failWrite = true;
    expect(await f.cloud.createAccount('Synthetic'), key);
    expect(f.cloud.connected, false);
    expect(f.cloud.error, isNotNull);
  });
}
