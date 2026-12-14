import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../l10n/coahos_copy.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/coahos.dart';
import '../services/github_updates.dart';

Future<void> showCoahosUpdates(BuildContext context) => showDialog<void>(
  context: context, builder: (_) => const _UpdateDialog());

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog();
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  late Future<GitHubUpdate?> _check = checkGitHubUpdate();
  String? _error;
  bool _opening = false;

  Future<void> _download(GitHubUpdate update) async {
    setState(() { _opening = true; _error = null; });
    try {
      // Open the exact, verified release asset; Android's normal browser
      // download and package installer retain user consent and signer checks.
      if (!await launchUrl(update.apk, mode: LaunchMode.externalApplication)) {
        throw StateError('No browser available');
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) setState(() { _opening = false; _error = t.coahosCopy(CoahosCopy.downloadOpenFailed); });
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<GitHubUpdate?>(
    future: _check, builder: (context, snapshot) {
      final waiting = snapshot.connectionState != ConnectionState.done;
      final candidate = snapshot.data;
      return AlertDialog(title: Text(t.coahosCopy(CoahosCopy.checkForUpdates)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${t.coahosCopy(CoahosCopy.installedVersion)}: $coahosVersion'),
          const SizedBox(height: 12),
          if (waiting) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text(t.coahosCopy(CoahosCopy.checkingReleases)),
          ] else if (snapshot.hasError)
            Text(t.coahosCopy(CoahosCopy.updateVerificationFailed))
          else if (candidate == null)
            Text(t.coahosCopy(CoahosCopy.latestPublishedVersion))
          else ...[
            Text('${t.coahosCopy(CoahosCopy.newVersionAvailable)}: ${candidate.version}${candidate.prerelease ? ' (${t.coahosCopy(CoahosCopy.testRelease)})' : ''}',
              style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(t.coahosCopy(CoahosCopy.updateDownloadHint)),
          ],
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ]),
        actions: [
          TextButton(onPressed: _opening ? null : () => Navigator.pop(context), child: Text(t.coahosCopy(CoahosCopy.closeAction))),
          if (!waiting && snapshot.hasError)
            TextButton(onPressed: () => setState(() { _check = checkGitHubUpdate(); _error = null; }), child: Text(t.coahosCopy(CoahosCopy.retryAction))),
          if (!waiting && candidate != null && !snapshot.hasError)
            FilledButton(onPressed: _opening ? null : () => _download(candidate), child: Text(_opening ? t.coahosCopy(CoahosCopy.openingDownload) : t.coahosCopy(CoahosCopy.downloadApk))),
        ]);
    },
  );
}
