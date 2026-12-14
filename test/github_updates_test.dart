import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/config/coahos.dart';
import 'package:gymmane/services/github_updates.dart';

Map<String, dynamic> release(String version, int code, {bool draft = false, String host = 'github.com'}) {
  final base = 'https://$host/mohammadrezaahd/GymMane/releases/download/coahos-v$version';
  return {'draft': draft, 'prerelease': true, 'published_at': '2026-01-01T00:00:00Z',
    'tag_name': 'coahos-v$version', 'assets': [
      {'name': 'coahOS-$version-$code.apk', 'browser_download_url': '$base/coahOS-$version-$code.apk'},
      {'name': 'release-manifest.json', 'browser_download_url': '$base/release-manifest.json'},
    ]};
}

void main() {
  test('selects greatest published newer code, rejects drafts and wrong repository', () {
    final items = [release('0.4.0', 4, draft: true), release('0.9.0', 9, host: 'evil.example'),
      release('0.1.0', 1), release('0.2.0', 2), release('0.3.0', 3)];
    final next = selectGitHubUpdate(items, installedCode: 2)!;
    expect(next.code, 3);
    expect(next.version, '0.3.0');
    expect(next.apk.host, 'github.com');
    expect(selectGitHubUpdate(items, installedCode: 3), isNull);
  });
  test('requires matching public signer, package, version and source identity', () {
    final next = selectGitHubUpdate([release('0.3.0', 3)], installedCode: 2)!;
    final manifest = {'packageId': 'com.mohammadrezaahd.coahos', 'versionName': '0.3.0',
      'versionCode': 3, 'signerSha256': coahosSignerSha256, 'sourceCommit': '0123456789abcdef0123456789abcdef01234567'};
    expect(() => validateGitHubUpdate(next, manifest), returnsNormally);
    expect(() => validateGitHubUpdate(next, {...manifest, 'signerSha256':'wrong'}), throwsFormatException);
    expect(() => validateGitHubUpdate(next, {...manifest, 'versionCode':2}), throwsFormatException);
    expect(() => validateGitHubUpdate(next, {...manifest, 'packageId':'other'}), throwsFormatException);
  });
}
