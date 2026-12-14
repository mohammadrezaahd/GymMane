import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../l10n/l10n.dart';
import '../l10n/coahos_copy.dart';
import '../state/fit_state.dart';
import '../services/server/server_link.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/keyboard_guard.dart';
import 'app_shell.dart';
import 'desktop.dart';

class GymManeApp extends StatefulWidget {
  const GymManeApp({super.key});

  static const maxTextScale = 1.15;

  @override
  State<GymManeApp> createState() => _GymManeAppState();
}

class _GymManeAppState extends State<GymManeApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  var _look = (fit.themeMode, fit.locale, fit.themePref == 'amoled', fit.textSize, fit.calmMotion);

  @override
  void initState() {
    super.initState();
    fit.addListener(_watch);
  }

  @override
  void dispose() {
    fit.removeListener(_watch);
    super.dispose();
  }

  void _watch() {
    final look = (fit.themeMode, fit.locale, fit.themePref == 'amoled', fit.textSize, fit.calmMotion);
    if (look != _look) setState(() => _look = look);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
        title: 'coahOS',
        navigatorKey: _navigatorKey,
        debugShowCheckedModeBanner: false,
        scrollBehavior: kIsWeb ? const _WebScroll() : null,
        theme: AppTheme.light,
        darkTheme: _look.$3 ? AppTheme.amoled : AppTheme.dark,
        themeMode: _look.$1,
        locale: _look.$2,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) {
          final media = MediaQuery.of(context);
          final system = media.textScaler.clamp(maxScaleFactor: GymManeApp.maxTextScale).scale(100) / 100;
          return MediaQuery(
            data: media.copyWith(
              textScaler: TextScaler.linear(system * fit.textFactor),
              disableAnimations: media.disableAnimations || fit.calmMotion,
            ),
            child: kIsWeb
                  ? _CloudFrame(navigatorKey: _navigatorKey, child: _WebFrame(child: child!))
                  : KeyboardGuard(child: _ButtonNavScrim(child: child!)),
          );
        },
        home: const AppShell(),
    );
  }
}

class _ButtonNavScrim extends StatelessWidget {
  const _ButtonNavScrim({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bar = MediaQuery.viewPaddingOf(context).bottom;
    final buttons = MediaQuery.systemGestureInsetsOf(context).left == 0;
    return Stack(
      children: [
        child,
        if (buttons && bar > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: bar,
            child: IgnorePointer(child: ColoredBox(color: context.gc.bg)),
          ),
      ],
    );
  }
}

class _WebScroll extends MaterialScrollBehavior {
  const _WebScroll();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

class _WebFrame extends StatelessWidget {
  const _WebFrame({required this.child});

  final Widget child;

  static const _column = 640.0;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final size = media.size;
    if (size.width <= _column + 40 || DesktopScope.wideFor(size.width)) return child;
    return ColoredBox(
      color: context.gc.bg,
      child: Center(
        child: SizedBox(
          width: _column,
          child: MediaQuery(
            data: media.copyWith(size: Size(_column, size.height)),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _CloudFrame extends StatelessWidget {
  const _CloudFrame({required this.navigatorKey, required this.child});
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final link = ServerLink.instance;
    if (!link.cloud) return child;
    return AnimatedBuilder(
      animation: link,
      builder: (context, _) {
        final status = link.authExpired
            ? t.coahosCopy(CoahosCopy.cloudSignInAgain)
            : link.conflicted
                ? t.coahosCopy(CoahosCopy.cloudConflict)
                : link.remoteAvailable
                    ? t.coahosCopy(CoahosCopy.cloudRemoteChanged)
                    : link.busy
                        ? (link.online ? t.coahosCopy(CoahosCopy.cloudSaving) : t.coahosCopy(CoahosCopy.cloudRetrying))
                        : t.coahosCopy(CoahosCopy.cloudSaved);
        final warning = link.conflicted || link.authExpired || !link.online || !link.draftSaved;
        return Column(
          children: [
            Material(
              color: warning ? Theme.of(context).colorScheme.errorContainer : Theme.of(context).colorScheme.surfaceContainerHighest,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 0,
                    children: [
                      Icon(warning ? Icons.cloud_off_outlined : Icons.cloud_done_outlined, size: 16),
                      Text(link.draftSaved ? status : t.coahosCopy(CoahosCopy.cloudRecoveryUnavailable),
                          style: Theme.of(context).textTheme.labelSmall),
                      if (link.hasRecovery && (warning || link.busy))
                        TextButton(onPressed: link.downloadRecovery, child: Text(t.coahosCopy(CoahosCopy.cloudExportDraft))),
                      if (link.remoteAvailable && !link.conflicted)
                        TextButton(
                          onPressed: () {
                            fit.flushPendingSave();
                            if (!link.busy) link.reloadCloud();
                          },
                          child: Text(t.coahosCopy(CoahosCopy.cloudReload)),
                        ),
                      if (link.conflicted)
                        TextButton(
                          onPressed: () async {
                            final dialogContext = navigatorKey.currentContext;
                            if (dialogContext == null) return;
                            final discard = await showDialog<bool>(
                              context: dialogContext,
                              builder: (context) => AlertDialog(
                                title: Text(t.coahosCopy(CoahosCopy.cloudDiscardDraft)),
                                content: Text(t.coahosCopy(CoahosCopy.cloudDiscardDetail)),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t.coahosCopy(CoahosCopy.cancelAction))),
                                  TextButton(onPressed: () => Navigator.pop(context, true), child: Text(t.coahosCopy(CoahosCopy.cloudDiscardReload))),
                                ],
                              ),
                            );
                            if (discard == true) link.discardDraftAndReload();
                          },
                          child: Text(t.coahosCopy(CoahosCopy.cloudResolveConflict)),
                        ),
                      TextButton(
                        onPressed: () {
                          fit.flushPendingSave();
                          if (!link.busy || link.conflicted || link.authExpired) link.openCloudAccount();
                        },
                        child: Text(t.coahosCopy(CoahosCopy.cloudAccount)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: AbsorbPointer(
                absorbing: link.conflicted || link.authExpired,
                child: child,
              ),
            ),
          ],
        );
      },
    );
  }
}
