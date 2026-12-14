import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import '../config/coahos.dart';

const _repository = 'mohammadrezaahd/GymMane';
const _packageId = 'com.mohammadrezaahd.coahos';
const _api = 'https://api.github.com/repos/$_repository/releases?per_page=30';

bool get githubUpdatesAvailable => coahosGitHubUpdatesEnabled && !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.android;

class GitHubUpdate {
  const GitHubUpdate(this.version, this.code, this.apk, this.manifest, this.prerelease);
  final String version;
  final int code;
  final Uri apk, manifest;
  final bool prerelease;
}

Uri? _releaseAsset(Object? raw, String tag, String filename) {
  if (raw is! String) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.scheme != 'https' || uri.host != 'github.com' ||
      uri.userInfo.isNotEmpty || uri.hasPort || uri.hasQuery || uri.hasFragment ||
      uri.path != '/$_repository/releases/download/$tag/$filename') return null;
  return uri;
}

/// Only published, versioned APKs from this repository are candidates.
/// Drafts, source archives, upstream releases and downgrades are ignored.
GitHubUpdate? selectGitHubUpdate(Object? releases, {required int installedCode}) {
  if (releases is! List) throw const FormatException('Invalid GitHub releases response.');
  GitHubUpdate? best;
  for (final item in releases) {
    if (item is! Map || item['draft'] != false || item['published_at'] is! String) continue;
    final tag = item['tag_name'];
    if (tag is! String) continue;
    final versionMatch = RegExp(r'^coahos-v([0-9]+\.[0-9]+\.[0-9]+)$').firstMatch(tag);
    if (versionMatch == null) continue;
    final version = versionMatch.group(1)!;
    final assets = item['assets'];
    if (assets is! List) continue;
    Uri? manifest;
    for (final a in assets) {
      if (a is Map && a['name'] == 'release-manifest.json') {
        manifest = _releaseAsset(a['browser_download_url'], tag, 'release-manifest.json');
      }
    }
    if (manifest == null) continue;
    for (final a in assets) {
      if (a is! Map || a['name'] is! String) continue;
      final name = a['name'] as String;
      final prefix = 'coahOS-$version-';
      if (!name.startsWith(prefix) || !name.endsWith('.apk')) continue;
      final codeText = name.substring(prefix.length, name.length - 4);
      if (!RegExp(r'^[1-9][0-9]*$').hasMatch(codeText)) continue;
      final code = int.tryParse(codeText);
      if (code == null || code <= installedCode || code > 2100000000 ||
          best != null && code <= best.code) continue;
      final apk = _releaseAsset(a['browser_download_url'], tag, name);
      if (apk != null) best = GitHubUpdate(version, code, apk, manifest, item['prerelease'] == true);
    }
  }
  return best;
}

void validateGitHubUpdate(GitHubUpdate candidate, Object? manifest) {
  if (manifest is! Map || manifest['packageId'] != _packageId ||
      manifest['versionName'] != candidate.version || manifest['versionCode'] != candidate.code ||
      manifest['signerSha256'] != coahosSignerSha256 ||
      manifest['sourceCommit'] is! String ||
      !RegExp(r'^[a-f0-9]{40}$').hasMatch(manifest['sourceCommit'] as String)) {
    throw const FormatException('Update manifest does not match the coahOS package, signer or version.');
  }
}

/// Explicit user-triggered check; no account, analytics or workout data sent.
Future<GitHubUpdate?> checkGitHubUpdate() async {
  if (!githubUpdatesAvailable) return null;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final releases = await _getJson(client, Uri.parse(_api));
    final candidate = selectGitHubUpdate(releases, installedCode: coahosVersionCode);
    if (candidate == null) return null;
    validateGitHubUpdate(candidate, await _getJson(client, candidate.manifest));
    return candidate;
  } finally {
    client.close(force: true);
  }
}

Future<Object?> _getJson(HttpClient client, Uri url) async {
  for (var hop = 0; hop < 6; hop++) {
    if (url.scheme != 'https' || url.userInfo.isNotEmpty || url.hasPort ||
        !const ['api.github.com', 'github.com', 'release-assets.githubusercontent.com',
          'objects.githubusercontent.com', 'github-releases.githubusercontent.com'].contains(url.host)) {
      throw const FormatException('Untrusted GitHub redirect.');
    }
    final request = await client.getUrl(url).timeout(const Duration(seconds: 15));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, 'coahOS/$coahosVersion');
    if (url.host == 'api.github.com') request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (const [301, 302, 303, 307, 308].contains(response.statusCode)) {
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>().timeout(const Duration(seconds: 10));
      if (location == null) throw const FormatException('Missing release redirect.');
      url = url.resolve(location);
      continue;
    }
    if (response.statusCode != 200) throw HttpException('GitHub returned HTTP ${response.statusCode}.');
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      bytes.addAll(chunk);
      if (bytes.length > 2000000) throw const FormatException('Release metadata is too large.');
    }
    return jsonDecode(utf8.decode(bytes));
  }
  throw const FormatException('Too many release redirects.');
}
