import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../domain/model/ledger_view.dart';
import '../domain/theme/theme_tokens.dart';
import '../infra/theme/theme_font_loader.dart';
import '../ports/ui_prefs.dart';
import '../ui/ledger_reveal.dart';
import '../ui/pages/android_permission_page.dart';
import '../ui/pages/boot_error_page.dart';
import '../ui/pages/home_page.dart';
import '../ui/pages/import_page.dart';
import '../ui/pages/ios_onboarding_page.dart';
import '../ui/pages/privacy_consent_page.dart';
import '../ui/theme/ledger_theme.dart';
import '../ui/widgets/ledger_backdrop.dart';
import 'bootstrap.dart';

final class FlowLedgerApp extends StatefulWidget {
  const FlowLedgerApp({super.key, this.boot});

  /// 测试时注入启动数据；正式运行走 bootstrap。
  final Future<BootData> Function()? boot;

  @override
  State<FlowLedgerApp> createState() => _FlowLedgerAppState();
}

class _FlowLedgerAppState extends State<FlowLedgerApp> {
  late Future<BootData> _boot = _load();
  ThemePreference _theme = ThemePreference.system;
  String? _themeId;
  ThemeTokens? _tokens;
  String? _fontFamily;
  String? _backgroundPath;
  final ThemeFontLoader _themeFonts = ThemeFontLoader();
  StatsBasis _statsBasis = StatsBasis.economic;
  bool _iosOnboardingDone = false;
  bool _androidPermissionDone = false;
  bool _privacyDecided = false;
  LedgerReveal? _reveal;

  Future<BootData> _load() async {
    final data = await (widget.boot ?? bootstrap)();
    final themeId = data.uiPrefs.themeId;
    final fontFamily = await _themeFonts.load(
      data.themePacks?.entryOf(themeId),
    );
    if (mounted) {
      setState(() {
        _theme = data.uiPrefs.theme;
        _themeId = themeId;
        _tokens = data.themePacks?.tokensOf(themeId);
        _fontFamily = fontFamily;
        _backgroundPath = data.themePacks?.backgroundPathOf(themeId);
        _statsBasis = data.uiPrefs.statsBasis;
      });
    }
    return data;
  }

  ThemeMode get _themeMode => switch (_theme) {
    ThemePreference.system => ThemeMode.system,
    ThemePreference.light => ThemeMode.light,
    ThemePreference.dark => ThemeMode.dark,
  };

  void _retry() {
    setState(() => _boot = _load());
  }

  Future<bool> _changeThemePack(BootData data, String? id) async {
    final previousId = _themeId;
    final previousTokens = _tokens;
    final previousFont = _fontFamily;
    final previousBackground = _backgroundPath;
    final next = data.themePacks?.tokensOf(id);
    final fontFamily = await _themeFonts.load(data.themePacks?.entryOf(id));
    setState(() {
      _themeId = id;
      _tokens = next;
      _fontFamily = fontFamily;
      _backgroundPath = data.themePacks?.backgroundPathOf(id);
    });
    try {
      await data.uiPrefs.setThemeId(id);
      return true;
    } catch (_) {
      if (mounted) {
        setState(() {
          _themeId = previousId;
          _tokens = previousTokens;
          _fontFamily = previousFont;
          _backgroundPath = previousBackground;
        });
      }
      return false;
    }
  }

  Future<void> _openImport(BuildContext context, BootData data) async {
    final reveal = await Navigator.of(context).push<LedgerReveal>(
      MaterialPageRoute<LedgerReveal>(
        builder: (_) => ImportPage(
          settings: data.mailSettings,
          importer: data.mailImport,
          prefs: data.uiPrefs,
          passwordBall: data.passwordBall,
          archive: data.billArchive,
          billPasswords: data.billPasswords,
          capture: data.captureRunner,
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _reveal = reveal);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '流水账本',
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      theme: buildLedgerThemeWithBackground(
        Brightness.light,
        _tokens,
        _fontFamily,
        backgroundImagePath: _backgroundPath,
      ),
      darkTheme: buildLedgerThemeWithBackground(
        Brightness.dark,
        _tokens,
        _fontFamily,
        backgroundImagePath: _backgroundPath,
      ),
      themeMode: _themeMode,
      builder: (context, child) {
        final route = child ?? const SizedBox.shrink();
        if (!context.ledgerMotif.hasImage) return route;
        return LedgerBackdrop(child: route);
      },
      home: FutureBuilder<BootData>(
        future: _boot,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          final error = snapshot.error;
          if (error != null) {
            return BootErrorPage(message: '$error', onRetry: _retry);
          }
          final data = snapshot.requireData;
          final needsPrivacyConsent =
              !data.uiPrefs.privacyDecided && !_privacyDecided;
          if (needsPrivacyConsent) {
            return PrivacyConsentPage(
              prefs: data.uiPrefs,
              onAccepted: () async {
                if (mounted) setState(() => _privacyDecided = true);
              },
              onDeclined: () async {
                if (mounted) setState(() => _privacyDecided = true);
              },
            );
          }
          final privacyAccepted = data.uiPrefs.privacyAccepted;
          final needsIosOnboarding =
              privacyAccepted &&
              defaultTargetPlatform == TargetPlatform.iOS &&
              !data.uiPrefs.iosOnboardingCompleted &&
              !_iosOnboardingDone;
          if (needsIosOnboarding) {
            return IosOnboardingPage(
              onDone: () async {
                await data.uiPrefs.completeIosOnboarding();
                if (mounted) setState(() => _iosOnboardingDone = true);
              },
            );
          }
          final needsAndroidPermissions =
              privacyAccepted &&
              defaultTargetPlatform == TargetPlatform.android &&
              !data.uiPrefs.androidPermissionSetupCompleted &&
              !_androidPermissionDone;
          if (needsAndroidPermissions) {
            return AndroidPermissionPage(
              capture: data.captureRunner,
              notifier: data.notifier,
              device: data.deviceBridge,
              uiPrefs: data.uiPrefs,
              onDone: () async {
                await data.uiPrefs.completeAndroidPermissionSetup();
                if (mounted) setState(() => _androidPermissionDone = true);
              },
            );
          }
          return HomePage(
            session: data.session,
            claim: data.claimAccount,
            accountPrefs: data.accountPrefs,
            merge: data.mergeAccounts,
            editTxn: data.editTxn,
            confirmMerge: data.confirmTxnMerge,
            rejectMerge: data.rejectTxnMerge,
            linkPaths: data.linkPaths,
            addTxn: data.addTxn,
            deleteTxn: data.deleteTxn,
            dataDirectory: data.dataDirectory.path,
            device: data.deviceBridge,
            capture: data.captureRunner,
            captureEnabled: privacyAccepted,
            localData: data.localData,
            notifier: data.notifier,
            uiPrefs: data.uiPrefs,
            themePreference: _theme,
            onThemeChanged: (theme) => setState(() => _theme = theme),
            statsBasis: _statsBasis,
            onStatsBasisChanged: (basis) => setState(() => _statsBasis = basis),
            pageExtensions: data.pageExtensions,
            themePacks: data.themePacks,
            themeId: _themeId,
            onThemePackChanged: (id) => _changeThemePack(data, id),
            resolveThemeFont: _themeFonts.load,
            reveal: _reveal,
            onImport: () => _openImport(context, data),
          );
        },
      ),
    );
  }
}
