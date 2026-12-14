import 'package:flutter/material.dart';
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
      if (mounted) setState(() { _opening = false; _error = 'Could not open the APK download.'; });
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<GitHubUpdate?>(
    future: _check, builder: (context, snapshot) {
      final waiting = snapshot.connectionState != ConnectionState.done;
      final candidate = snapshot.data;
      return AlertDialog(title: const Text('Check for updates'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Installed version: $coahosVersion'),
          const SizedBox(height: 12),
          if (waiting) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            const Text('Checking GitHub releases…'),
          ] else if (snapshot.hasError)
            const Text('Could not verify an update. Check your internet connection and try again. No files were changed.')
          else if (candidate == null)
            const Text('You have the latest published coahOS version. Draft releases are not available.')
          else ...[
            Text('Version ${candidate.version} is available${candidate.prerelease ? ' (test release)' : ''}.',
              style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text('Download the APK directly from GitHub, then open it to install over coahOS. Do not uninstall the current app. Export a backup first; Android checks the package signature before allowing the update.'),
          ],
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ]),
        actions: [
          TextButton(onPressed: _opening ? null : () => Navigator.pop(context), child: const Text('Close')),
          if (!waiting && snapshot.hasError)
            TextButton(onPressed: () => setState(() { _check = checkGitHubUpdate(); _error = null; }), child: const Text('Retry')),
          if (!waiting && candidate != null && !snapshot.hasError)
            FilledButton(onPressed: _opening ? null : () => _download(candidate), child: Text(_opening ? 'Opening…' : 'Download APK')),
        ]);
    },
  );
}
