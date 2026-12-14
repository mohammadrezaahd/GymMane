import 'dart:convert';
import 'dart:io';

import 'cloud_training.dart';

const cloudOrigin = 'https://gymmane-preview.vercel.app';
const cloudMcpUrl = '$cloudOrigin/mcp';
bool legacyCloudKey(String value) => RegExp(r'^ck_[A-Za-z0-9_-]{43}

class CloudFailure implements Exception {
  const CloudFailure(this.message, {this.status = 0, this.code = ''});
  final String message;
  final int status;
  final String code;
  @override
  String toString() => message;
}

class CloudAccount {
  CloudAccount.fromJson(CloudJson json)
      : id = json['account_id'] as String,
        label = json['label'] as String,
        username = json['username'] as String?,
        revision = json['revision'] as int,
        grants = json['connected_grants'] as int {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id) || revision < 1 || grants < 0) {
      throw const CloudFailure('The cloud returned an invalid account.');
    }
  }
  final String id, label;
  final String? username;
  final int revision, grants;
}

class CloudRemote {
  const CloudRemote(this.account, this.state);
  final CloudAccount account;
  final CloudJson state;
}

abstract class CloudApi {
  Future<String> create(String label);
  Future<String> registerPassword(String username, String password, {String? label, String? legacyKey});
  Future<String> loginPassword(String username, String password);
  Future<void> logoutDevice(String token);
  Future<CloudAccount> status(String key);
  Future<CloudRemote> read(String key);
  Future<int> write(String key, CloudJson training, int revision);
  Future<void> revoke(String key);
}

/// Native HTTPS client. Credentials are only sent in an Authorization header
/// to the fixed app origin; redirects, raw server errors and logging are disabled.
class NativeCloudApi implements CloudApi {
  Future<(CloudJson, int?)> _request(String path, {
    String method = 'GET', String? key, CloudJson? body,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.openUrl(method, Uri.parse(cloudOrigin + path))
          .timeout(const Duration(seconds: 15));
      request.followRedirects = false;
      request.headers.set('accept', 'application/json');
      request.headers.set('x-coahos-ui', '1');
      if (key != null) {
        if (!validCloudCredential(key)) throw const CloudFailure('Invalid account credential.');
        request.headers.set('authorization', '${deviceCloudToken(key) ? "Device" : "Account"} $key');
      }
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        if (bytes.length > 3 * 1024 * 1024 + 4096) {
          throw const CloudFailure('Training data exceeds the 3 MB cloud limit.', status: 413);
        }
        request.headers.contentType = ContentType.json;
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(const Duration(seconds: 25));
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 25))) {
        bytes.addAll(chunk);
        if (bytes.length > 3 * 1024 * 1024 + 65536) {
          throw const CloudFailure('Cloud response is too large.');
        }
      }
      final status = response.statusCode;
      CloudJson? result;
      try {
        result = jsonDecode(utf8.decode(bytes)) as CloudJson;
      } catch (_) {}
      if (status < 200 || status >= 300) {
        final rawCode = result?['error'];
        final code = rawCode == 'active_workout' ? 'active_workout' :
            rawCode == 'conflict' ? 'conflict' : rawCode == 'username_unavailable' ? 'username_unavailable' : '';
        final message = switch (status) {
          401 => path == '/account/login' ? 'Username or password is incorrect.' : 'Your account session is unavailable. Sign in again.',
          409 when code == 'username_unavailable' => 'Username unavailable or account already upgraded. Try signing in.',
          409 when code == 'active_workout' => 'Finish the active cloud workout before syncing.',
          409 => 'Cloud data changed. Review the latest data before retrying.',
          413 => 'Training data exceeds the 3 MB cloud limit.',
          429 => 'Account limit reached. Try again later.',
          400 => path == '/account/register' ? 'Use a 3–32 character username and a password of at least 12 characters.' : 'The cloud rejected the request. Your phone copy is safe.',
          _ => 'Cloud unavailable (HTTP $status). Your phone copy is safe.',
        };
        throw CloudFailure(message, status: status, code: code);
      }
      if (result == null) throw const CloudFailure('Invalid cloud response.');
      return (result, int.tryParse(response.headers.value('x-coahos-revision') ?? ''));
    } on CloudFailure {
      rethrow;
    } catch (_) {
      throw const CloudFailure('Cloud is unreachable. Your phone data remains available.');
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<String> create(String label) async {
    final (data, _) = await _request('/account/create', method: 'POST', body: {'label': label});
    final key = data['account_key'];
    if (key is! String || !RegExp(r'^ck_[A-Za-z0-9_-]{43}$').hasMatch(key)) {
      throw const CloudFailure('Invalid account creation response.');
    }
    return key;
  }

  String _deviceToken(CloudJson data) {
    final token = data['device_token'];
    if (token is! String || !deviceCloudToken(token)) {
      throw const CloudFailure('Invalid device session response.');
    }
    return token;
  }

  @override
  Future<String> registerPassword(String username, String password, {String? label, String? legacyKey}) async =>
      _deviceToken((await _request('/account/register', method: 'POST', key: legacyKey, body: {
        'username': username, 'password': password, if (label != null) 'label': label,
      })).$1);

  @override
  Future<String> loginPassword(String username, String password) async =>
      _deviceToken((await _request('/account/login', method: 'POST', body: {
        'username': username, 'password': password,
      })).$1);

  @override
  Future<void> logoutDevice(String token) async {
    if (deviceCloudToken(token)) {
      await _request('/account/device-logout', method: 'POST', key: token, body: {});
    }
  }

  @override
  Future<CloudAccount> status(String key) async =>
      CloudAccount.fromJson((await _request('/account/status', key: key)).$1);

  @override
  Future<CloudRemote> read(String key) async {
    for (var i = 0; i < 3; i++) {
      final account = await status(key);
      final (state, revision) = await _request('/account/export', key: key);
      if (revision == account.revision) {
        trainingProjection(state); // Validate the required containers.
        return CloudRemote(account, state);
      }
    }
    throw const CloudFailure('Cloud data is changing. Try again.', status: 409);
  }

  @override
  Future<int> write(String key, CloudJson training, int revision) async {
    final (data, _) = await _request('/account/import', method: 'POST', key: key, body: {
      'mode': 'training_sync', 'expected_revision': revision, 'training': trainingProjection(training),
    });
    if (data['ok'] != true || data['revision'] != revision + 1) {
      throw const CloudFailure('Save result is uncertain. Review cloud data before retrying.');
    }
    return data['revision'] as int;
  }

  @override
  Future<void> revoke(String key) async {
    await _request('/account/revoke', method: 'POST', key: key, body: {});
  }
}
).hasMatch(value);
bool deviceCloudToken(String value) => RegExp(r'^ds_[a-f0-9]{64}\.[a-f0-9]{32}\.[A-Za-z0-9_-]{43}

class CloudFailure implements Exception {
  const CloudFailure(this.message, {this.status = 0, this.code = ''});
  final String message;
  final int status;
  final String code;
  @override
  String toString() => message;
}

class CloudAccount {
  CloudAccount.fromJson(CloudJson json)
      : id = json['account_id'] as String,
        label = json['label'] as String,
        revision = json['revision'] as int,
        grants = json['connected_grants'] as int {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id) || revision < 1 || grants < 0) {
      throw const CloudFailure('The cloud returned an invalid account.');
    }
  }
  final String id, label;
  final int revision, grants;
}

class CloudRemote {
  const CloudRemote(this.account, this.state);
  final CloudAccount account;
  final CloudJson state;
}

abstract class CloudApi {
  Future<String> create(String label);
  Future<CloudAccount> status(String key);
  Future<CloudRemote> read(String key);
  Future<int> write(String key, CloudJson training, int revision);
  Future<void> revoke(String key);
}

/// Native HTTPS client. Credentials are only sent in an Authorization header
/// to the fixed app origin; redirects, raw server errors and logging are disabled.
class NativeCloudApi implements CloudApi {
  Future<(CloudJson, int?)> _request(String path, {
    String method = 'GET', String? key, CloudJson? body,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.openUrl(method, Uri.parse(cloudOrigin + path))
          .timeout(const Duration(seconds: 15));
      request.followRedirects = false;
      request.headers.set('accept', 'application/json');
      request.headers.set('x-coahos-ui', '1');
      if (key != null) request.headers.set('authorization', 'Account $key');
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        if (bytes.length > 3 * 1024 * 1024 + 4096) {
          throw const CloudFailure('Training data exceeds the 3 MB cloud limit.', status: 413);
        }
        request.headers.contentType = ContentType.json;
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(const Duration(seconds: 25));
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 25))) {
        bytes.addAll(chunk);
        if (bytes.length > 3 * 1024 * 1024 + 65536) {
          throw const CloudFailure('Cloud response is too large.');
        }
      }
      final status = response.statusCode;
      CloudJson? result;
      try {
        result = jsonDecode(utf8.decode(bytes)) as CloudJson;
      } catch (_) {}
      if (status < 200 || status >= 300) {
        final rawCode = result?['error'];
        final code = rawCode == 'active_workout' ? 'active_workout' :
            rawCode == 'conflict' ? 'conflict' : '';
        final message = switch (status) {
          401 => 'Account key is invalid or the account is unavailable.',
          409 when code == 'active_workout' => 'Finish the active cloud workout before syncing.',
          409 => 'Cloud data changed. Review the latest data before retrying.',
          413 => 'Training data exceeds the 3 MB cloud limit.',
          429 => 'Account limit reached. Try again later.',
          400 => 'The cloud rejected the training data. Your phone copy is safe.',
          _ => 'Cloud unavailable (HTTP $status). Your phone copy is safe.',
        };
        throw CloudFailure(message, status: status, code: code);
      }
      if (result == null) throw const CloudFailure('Invalid cloud response.');
      return (result, int.tryParse(response.headers.value('x-coahos-revision') ?? ''));
    } on CloudFailure {
      rethrow;
    } catch (_) {
      throw const CloudFailure('Cloud is unreachable. Your phone data remains available.');
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<String> create(String label) async {
    final (data, _) = await _request('/account/create', method: 'POST', body: {'label': label});
    final key = data['account_key'];
    if (key is! String || !RegExp(r'^ck_[A-Za-z0-9_-]{43}$').hasMatch(key)) {
      throw const CloudFailure('Invalid account creation response.');
    }
    return key;
  }

  @override
  Future<CloudAccount> status(String key) async =>
      CloudAccount.fromJson((await _request('/account/status', key: key)).$1);

  @override
  Future<CloudRemote> read(String key) async {
    for (var i = 0; i < 3; i++) {
      final account = await status(key);
      final (state, revision) = await _request('/account/export', key: key);
      if (revision == account.revision) {
        trainingProjection(state); // Validate the required containers.
        return CloudRemote(account, state);
      }
    }
    throw const CloudFailure('Cloud data is changing. Try again.', status: 409);
  }

  @override
  Future<int> write(String key, CloudJson training, int revision) async {
    final (data, _) = await _request('/account/import', method: 'POST', key: key, body: {
      'mode': 'training_sync', 'expected_revision': revision, 'training': trainingProjection(training),
    });
    if (data['ok'] != true || data['revision'] != revision + 1) {
      throw const CloudFailure('Save result is uncertain. Review cloud data before retrying.');
    }
    return data['revision'] as int;
  }

  @override
  Future<void> revoke(String key) async {
    await _request('/account/revoke', method: 'POST', key: key, body: {});
  }
}
).hasMatch(value);
bool validCloudCredential(String value) => legacyCloudKey(value) || deviceCloudToken(value);

class CloudFailure implements Exception {
  const CloudFailure(this.message, {this.status = 0, this.code = ''});
  final String message;
  final int status;
  final String code;
  @override
  String toString() => message;
}

class CloudAccount {
  CloudAccount.fromJson(CloudJson json)
      : id = json['account_id'] as String,
        label = json['label'] as String,
        revision = json['revision'] as int,
        grants = json['connected_grants'] as int {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id) || revision < 1 || grants < 0) {
      throw const CloudFailure('The cloud returned an invalid account.');
    }
  }
  final String id, label;
  final int revision, grants;
}

class CloudRemote {
  const CloudRemote(this.account, this.state);
  final CloudAccount account;
  final CloudJson state;
}

abstract class CloudApi {
  Future<String> create(String label);
  Future<CloudAccount> status(String key);
  Future<CloudRemote> read(String key);
  Future<int> write(String key, CloudJson training, int revision);
  Future<void> revoke(String key);
}

/// Native HTTPS client. Credentials are only sent in an Authorization header
/// to the fixed app origin; redirects, raw server errors and logging are disabled.
class NativeCloudApi implements CloudApi {
  Future<(CloudJson, int?)> _request(String path, {
    String method = 'GET', String? key, CloudJson? body,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.openUrl(method, Uri.parse(cloudOrigin + path))
          .timeout(const Duration(seconds: 15));
      request.followRedirects = false;
      request.headers.set('accept', 'application/json');
      request.headers.set('x-coahos-ui', '1');
      if (key != null) request.headers.set('authorization', 'Account $key');
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        if (bytes.length > 3 * 1024 * 1024 + 4096) {
          throw const CloudFailure('Training data exceeds the 3 MB cloud limit.', status: 413);
        }
        request.headers.contentType = ContentType.json;
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(const Duration(seconds: 25));
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 25))) {
        bytes.addAll(chunk);
        if (bytes.length > 3 * 1024 * 1024 + 65536) {
          throw const CloudFailure('Cloud response is too large.');
        }
      }
      final status = response.statusCode;
      CloudJson? result;
      try {
        result = jsonDecode(utf8.decode(bytes)) as CloudJson;
      } catch (_) {}
      if (status < 200 || status >= 300) {
        final rawCode = result?['error'];
        final code = rawCode == 'active_workout' ? 'active_workout' :
            rawCode == 'conflict' ? 'conflict' : '';
        final message = switch (status) {
          401 => 'Account key is invalid or the account is unavailable.',
          409 when code == 'active_workout' => 'Finish the active cloud workout before syncing.',
          409 => 'Cloud data changed. Review the latest data before retrying.',
          413 => 'Training data exceeds the 3 MB cloud limit.',
          429 => 'Account limit reached. Try again later.',
          400 => 'The cloud rejected the training data. Your phone copy is safe.',
          _ => 'Cloud unavailable (HTTP $status). Your phone copy is safe.',
        };
        throw CloudFailure(message, status: status, code: code);
      }
      if (result == null) throw const CloudFailure('Invalid cloud response.');
      return (result, int.tryParse(response.headers.value('x-coahos-revision') ?? ''));
    } on CloudFailure {
      rethrow;
    } catch (_) {
      throw const CloudFailure('Cloud is unreachable. Your phone data remains available.');
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<String> create(String label) async {
    final (data, _) = await _request('/account/create', method: 'POST', body: {'label': label});
    final key = data['account_key'];
    if (key is! String || !RegExp(r'^ck_[A-Za-z0-9_-]{43}$').hasMatch(key)) {
      throw const CloudFailure('Invalid account creation response.');
    }
    return key;
  }

  @override
  Future<CloudAccount> status(String key) async =>
      CloudAccount.fromJson((await _request('/account/status', key: key)).$1);

  @override
  Future<CloudRemote> read(String key) async {
    for (var i = 0; i < 3; i++) {
      final account = await status(key);
      final (state, revision) = await _request('/account/export', key: key);
      if (revision == account.revision) {
        trainingProjection(state); // Validate the required containers.
        return CloudRemote(account, state);
      }
    }
    throw const CloudFailure('Cloud data is changing. Try again.', status: 409);
  }

  @override
  Future<int> write(String key, CloudJson training, int revision) async {
    final (data, _) = await _request('/account/import', method: 'POST', key: key, body: {
      'mode': 'training_sync', 'expected_revision': revision, 'training': trainingProjection(training),
    });
    if (data['ok'] != true || data['revision'] != revision + 1) {
      throw const CloudFailure('Save result is uncertain. Review cloud data before retrying.');
    }
    return data['revision'] as int;
  }

  @override
  Future<void> revoke(String key) async {
    await _request('/account/revoke', method: 'POST', key: key, body: {});
  }
}
