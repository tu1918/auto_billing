import 'dart:convert';
import 'dart:io';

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
import '../ports/device_bridge.dart';
import '../ui/pages/privacy_consent_page.dart';
import '../ui/theme/ledger_theme.dart';
import '../ui/account_tracking_scope.dart';
import '../ui/theme/page_themes.dart';
import '../ui/theme/theme_edit_scope.dart';
import '../ui/theme/theme_edit_session.dart';
import '../ui/widgets/glass_effect.dart';
import '../ui/widgets/background_preset_page.dart';
import '../ui/widgets/ledger_backdrop.dart';
import 'app_notice_bar.dart';
import 'bootstrap.dart';

final class FlowLedgerApp extends StatefulWidget {
  const FlowLedgerApp({super.key, this.boot});

  /// 测试时注入启动数据；正式运行走 bootstrap。
  final Future<BootData> Function()? boot;

  @override
  State<FlowLedgerApp> createState() => _FlowLedgerAppState();
}

/// 进入编辑前整理页面声明：只有声明了背景图、但对应文件读取失败的页，
/// 清掉它的背景段；种子与组件样式覆盖永远保留（它们不需要图片文件）。
ThemeTokens withoutMissingPageBackgrounds(
  ThemeTokens tokens,
  Set<ThemePageKind> loadedPages,
) {
  if (tokens.pages.isEmpty) return tokens;
  final pages = Map<ThemePageKind, ThemePageTokens>.of(tokens.pages);
  var changed = false;
  for (final entry in tokens.pages.entries) {
    if (entry.value.background?.image == null) continue;
    if (loadedPages.contains(entry.key)) continue;
    changed = true;
    final cleared = entry.value.copyWith(clearBackground: true);
    if (cleared.isEmpty) {
      pages.remove(entry.key);
    } else {
      pages[entry.key] = cleared;
    }
  }
  return changed ? tokens.copyWith(pages: pages) : tokens;
}

/// 首次编辑默认外观时，草稿必须从当前默认 Material 配色原样起步。
/// 只保存种子会重新生成一套 tonal palette，进入编辑就会改变页面颜色。
ThemePalette _editablePalette(Brightness brightness, int seed) {
  final colors = buildLedgerTheme(brightness).colorScheme;
  return ThemePalette(
    seed: seed,
    primary: colors.primary.toARGB32(),
    onPrimary: colors.onPrimary.toARGB32(),
    primaryContainer: colors.primaryContainer.toARGB32(),
    onPrimaryContainer: colors.onPrimaryContainer.toARGB32(),
    secondary: colors.secondary.toARGB32(),
    onSecondary: colors.onSecondary.toARGB32(),
    secondaryContainer: colors.secondaryContainer.toARGB32(),
    onSecondaryContainer: colors.onSecondaryContainer.toARGB32(),
    tertiary: colors.tertiary.toARGB32(),
    onTertiary: colors.onTertiary.toARGB32(),
    tertiaryContainer: colors.tertiaryContainer.toARGB32(),
    onTertiaryContainer: colors.onTertiaryContainer.toARGB32(),
    error: colors.error.toARGB32(),
    onError: colors.onError.toARGB32(),
    errorContainer: colors.errorContainer.toARGB32(),
    onErrorContainer: colors.onErrorContainer.toARGB32(),
    surface: colors.surface.toARGB32(),
    onSurface: colors.onSurface.toARGB32(),
    onSurfaceVariant: colors.onSurfaceVariant.toARGB32(),
    surfaceDim: colors.surfaceDim.toARGB32(),
    surfaceBright: colors.surfaceBright.toARGB32(),
    surfaceContainerLowest: colors.surfaceContainerLowest.toARGB32(),
    surfaceContainerLow: colors.surfaceContainerLow.toARGB32(),
    surfaceContainer: colors.surfaceContainer.toARGB32(),
    surfaceContainerHigh: colors.surfaceContainerHigh.toARGB32(),
    surfaceContainerHighest: colors.surfaceContainerHighest.toARGB32(),
    outline: colors.outline.toARGB32(),
    outlineVariant: colors.outlineVariant.toARGB32(),
    inverseSurface: colors.inverseSurface.toARGB32(),
    onInverseSurface: colors.onInverseSurface.toARGB32(),
    inversePrimary: colors.inversePrimary.toARGB32(),
    shadow: colors.shadow.toARGB32(),
    scrim: colors.scrim.toARGB32(),
  );
}

class _FlowLedgerAppState extends State<FlowLedgerApp> {
  late Future<BootData> _boot = _load();
  ThemePreference _theme = ThemePreference.system;
  String? _themeId;
  ThemeTokens? _tokens;
  String? _fontFamily;
  String? _backgroundPath;
  Map<ThemeComponentKind, String> _componentImagePaths = const {};
  Map<ThemePageKind, String> _pageBackgroundPaths = const {};
  LedgerPageThemes? _pageThemesCache;
  ThemeTokens? _pageThemesTokens;
  String? _pageThemesFont;
  String? _pageThemesBackgroundPath;
  Uint8List? _pageThemesBackgroundBytes;
  final ThemeFontLoader _themeFonts = ThemeFontLoader();
  StatsBasis _statsBasis = StatsBasis.economic;
  bool _iosOnboardingDone = false;
  bool _androidPermissionDone = false;
  bool _privacyDecided = false;
  final ValueNotifier<GlassEffectMode> _glassMode = ValueNotifier(
    GlassEffectMode.regular,
  );
  final ValueNotifier<double> _liquidGlassStrength = ValueNotifier(
    defaultLiquidGlassStrength,
  );
  final ValueNotifier<GlassTuning> _glassTuning = ValueNotifier(
    GlassTuning.defaults,
  );
  LedgerReveal? _reveal;
  BootData? _bootData;
  ThemeEditSession? _editSession;
  bool _editSaving = false;
  bool _editStarting = false;
  bool _backgroundEdit = false;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final ValueNotifier<bool> _editSavingNotifier = ValueNotifier(false);
  final ValueNotifier<ThemePageKind?> _pageSwitchRequest = ValueNotifier(null);

  Future<BootData> _load() async {
    final data = await (widget.boot ?? bootstrap)();
    _bootData = data;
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
        _componentImagePaths =
            data.themePacks?.componentImagePathsOf(themeId) ?? const {};
        _pageBackgroundPaths =
            data.themePacks?.pageBackgroundPathsOf(themeId) ?? const {};
        _statsBasis = data.uiPrefs.statsBasis;
        _glassMode.value = data.uiPrefs.glassEffectMode;
        _liquidGlassStrength.value = data.uiPrefs.liquidGlassStrength;
        _glassTuning.value = data.uiPrefs.glassTuning;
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

  /// 常规 / 液态玻璃切换由 Scope 通知，这里只负责落盘。
  Future<bool> _changeGlassMode(BootData data, GlassEffectMode mode) async {
    try {
      await data.uiPrefs.setGlassEffectMode(mode);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _changeLiquidGlassStrength(
    BootData data,
    double strength,
  ) async {
    try {
      await data.uiPrefs.setLiquidGlassStrength(strength);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _changeThemePack(BootData data, String? id) async {
    final previousId = _themeId;
    final previousTokens = _tokens;
    final previousFont = _fontFamily;
    final previousBackground = _backgroundPath;
    final previousComponentImages = _componentImagePaths;
    final previousPageBackgrounds = _pageBackgroundPaths;
    final next = data.themePacks?.tokensOf(id);
    final fontFamily = await _themeFonts.load(data.themePacks?.entryOf(id));
    setState(() {
      _themeId = id;
      _tokens = next;
      _fontFamily = fontFamily;
      _backgroundPath = data.themePacks?.backgroundPathOf(id);
      _componentImagePaths =
          data.themePacks?.componentImagePathsOf(id) ?? const {};
      _pageBackgroundPaths =
          data.themePacks?.pageBackgroundPathsOf(id) ?? const {};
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
          _componentImagePaths = previousComponentImages;
          _pageBackgroundPaths = previousPageBackgrounds;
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
          localBills: data.localBillsImport,
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _reveal = reveal);
  }

  Future<void> _startThemeEdit(
    ThemePageKind page,
    ThemeComponentKind? selection,
  ) async {
    if (_editSession != null || _editStarting || !mounted) return;
    _editStarting = true;
    try {
      await _beginThemeEdit(page, selection);
    } finally {
      _editStarting = false;
    }
  }

  /// 设置页「应用背景」：以独立页面打开背景预设，不再把主壳锁进后台编辑态。
  Future<void> _startBackgroundEdit() async {
    if (_editSession != null || _editStarting || !mounted) return;
    final navigator = _navigatorKey.currentState;
    final device = _bootData?.deviceBridge;
    if (navigator == null || device == null) return;
    _editStarting = true;
    try {
      _backgroundEdit = true;
      await _beginThemeEdit(ThemePageKind.settings, null);
      final session = _editSession;
      if (session == null || !mounted) {
        _backgroundEdit = false;
        return;
      }
      await navigator.push<void>(_backgroundPresetRoute(session, device));
      // 系统返回 / 侧滑关闭时没有点「应用」：丢弃这次草稿。
      if (mounted && _editSession == session) _cancelThemeEdit();
      _backgroundEdit = false;
    } finally {
      _editStarting = false;
    }
  }

  PageRoute<void> _backgroundPresetRoute(
    ThemeEditSession session,
    DeviceBridge device,
  ) => PageRouteBuilder<void>(
    opaque: false,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, animation, secondaryAnimation) =>
        ValueListenableBuilder<bool>(
          valueListenable: _editSavingNotifier,
          builder: (context, saving, _) => PopScope(
            canPop: !saving,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: BackgroundPresetPage(
                session: session,
                device: device,
                saving: saving,
                onCancel: () => _closeBackgroundPresetRoute(context, session),
                onConfirm: () => _confirmBackgroundEdit(context, session),
                onPageSelected: _requestPageSwitch,
              ),
            ),
          ),
        ),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.03),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );

  void _requestPageSwitch(ThemePageKind page) {
    _pageSwitchRequest.value = null;
    _pageSwitchRequest.value = page;
  }

  Future<void> _confirmBackgroundEdit(
    BuildContext routeContext,
    ThemeEditSession session,
  ) async {
    await _confirmThemeEdit();
    // 保存失败时留在背景预设页；保存成功或无需保存时关闭。
    if (!mounted || _editSession == session) return;
    if (routeContext.mounted) Navigator.of(routeContext).pop();
  }

  void _closeBackgroundPresetRoute(
    BuildContext routeContext,
    ThemeEditSession session,
  ) {
    if (_editSession == session) _cancelThemeEdit();
    if (routeContext.mounted) Navigator.of(routeContext).pop();
  }

  Future<void> _beginThemeEdit(
    ThemePageKind page,
    ThemeComponentKind? selection,
  ) async {
    final source = _tokens;
    var tokens = (source ?? _defaultThemeTokens()).copyWith(
      id: 'custom',
      name: source?.name ?? '我的主题',
      typography: source?.typography?.copyWith(clearFontFile: true),
    );
    Uint8List? backgroundBytes;
    final backgroundPath = _backgroundPath;
    if (backgroundPath != null) {
      try {
        backgroundBytes = await File(backgroundPath).readAsBytes();
      } on Object {
        final background = tokens.background;
        if (background != null && background.image != null) {
          tokens = tokens.copyWith(
            background: background.copyWith(clearImage: true, clearScrim: true),
          );
        }
      }
    }
    final componentBytes = <ThemeComponentKind, Uint8List>{};
    final declared = Map<ThemeComponentKind, String>.of(tokens.componentImages);
    for (final entry in _componentImagePaths.entries) {
      try {
        componentBytes[entry.key] = await File(entry.value).readAsBytes();
      } on Object {
        declared.remove(entry.key);
      }
    }
    declared.removeWhere((kind, _) => !componentBytes.containsKey(kind));
    tokens = tokens.copyWith(componentImages: declared);
    final pageBytes = <ThemePageKind, Uint8List>{};
    for (final entry in _pageBackgroundPaths.entries) {
      try {
        pageBytes[entry.key] = await File(entry.value).readAsBytes();
      } on Object {
        // 文件丢失：下面统一只清掉该页的背景段，种子与样式保留。
      }
    }
    tokens = withoutMissingPageBackgrounds(tokens, pageBytes.keys.toSet());
    if (!mounted) return;
    final brightness = switch (_theme) {
      ThemePreference.light => Brightness.light,
      ThemePreference.dark => Brightness.dark,
      ThemePreference.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness,
    };
    setState(() {
      // 先把会话页码对齐到进入时的页签（此时还没有监听者），
      // 否则从账户 / 报表 / 设置进入时第一笔改动会写到流水页。
      final session = ThemeEditSession(
        initial: ThemeDraft(
          tokens: tokens,
          backgroundBytes: backgroundBytes,
          componentImageBytes: componentBytes,
          pageBackgroundBytes: pageBytes,
        ),
        editingBrightness: brightness,
      );
      session.page = page;
      session.select(selection);
      _editSession = session..addListener(_onThemeEditChanged);
    });
  }

  void _onThemeEditChanged() {
    if (mounted) setState(() {});
  }

  void _cancelThemeEdit() {
    if (_editSaving) return;
    _editSession
      ?..removeListener(_onThemeEditChanged)
      ..dispose();
    setState(() {
      _editSession = null;
    });
  }

  Future<void> _confirmThemeEdit() async {
    final session = _editSession;
    final data = _bootData;
    if (session == null || _editSaving) return;
    if (!session.dirty) {
      session
        ..removeListener(_onThemeEditChanged)
        ..dispose();
      setState(() {
        _editSession = null;
      });
      return;
    }
    final service = data?.themePacks;
    if (data == null || service == null) {
      _message('主题服务不可用，无法保存');
      return;
    }
    setState(() => _editSaving = true);
    _editSavingNotifier.value = true;
    final draft = session.draft;
    final name = draft.tokens.name.trim();
    final tokens = draft.tokens.copyWith(
      name: name.isEmpty ? '我的主题' : name,
      version: 1 + (service.tokensOf('custom')?.version ?? 0),
    );
    // 只提交仍然声明了背景图的页面字节，防止撤销 / 重置后残留的字节
    // 让 store 以「主题没有声明页面背景图」整份拒绝。
    final pageImages = <ThemePageKind, Uint8List>{
      for (final entry in draft.pageBackgroundBytes.entries)
        if (tokens.pages[entry.key]?.background?.image != null)
          entry.key: entry.value,
    };
    final result = await service.importTheme(
      jsonEncode(themeTokensToJson(tokens)),
      backgroundImage: draft.backgroundBytes,
      componentImages: draft.componentImageBytes,
      pageBackgroundImages: pageImages,
    );
    if (!mounted) return;
    if (result.error != null) {
      setState(() => _editSaving = false);
      _editSavingNotifier.value = false;
      _message('保存失败：${result.error}');
      return;
    }
    final applied = await _changeThemePack(data, 'custom');
    if (!mounted) return;
    session
      ..removeListener(_onThemeEditChanged)
      ..dispose();
    setState(() {
      _editSaving = false;
      _editSession = null;
    });
    _editSavingNotifier.value = false;
    if (!applied) _message('主题已保存，但应用失败');
  }

  ThemeTokens _defaultThemeTokens() => ThemeTokens(
    id: 'custom',
    name: '我的主题',
    version: 1,
    light: _editablePalette(Brightness.light, 0xFF123E35),
    dark: _editablePalette(Brightness.dark, 0xFF9BD4BD),
  );

  void _message(String text) {
    appMessengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  void dispose() {
    _editSession
      ?..removeListener(_onThemeEditChanged)
      ..dispose();
    _editSavingNotifier.dispose();
    _pageSwitchRequest.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _editSession;
    final editDraft = active?.renderDraft;
    final tokens = editDraft?.tokens ?? _tokens;
    final editBackground = editDraft?.tokens.background?.image != null;
    final backgroundPath = active == null
        ? _backgroundPath
        : editBackground
        ? _backgroundPath
        : null;
    final backgroundBytes = editDraft?.backgroundBytes;
    final componentPaths = active == null
        ? _componentImagePaths
        : <ThemeComponentKind, String>{
            for (final entry in _componentImagePaths.entries)
              if (editDraft!.tokens.componentImages.containsKey(entry.key))
                entry.key: entry.value,
          };
    final componentBytes =
        editDraft?.componentImageBytes ??
        const <ThemeComponentKind, Uint8List>{};
    final pageBackgroundPaths = active == null
        ? _pageBackgroundPaths
        : const <ThemePageKind, String>{};
    final pageBackgroundBytes =
        editDraft?.pageBackgroundBytes ?? const <ThemePageKind, Uint8List>{};
    final cacheHit =
        _pageThemesCache != null &&
        identical(tokens, _pageThemesTokens) &&
        identical(_fontFamily, _pageThemesFont) &&
        identical(backgroundPath, _pageThemesBackgroundPath) &&
        identical(backgroundBytes, _pageThemesBackgroundBytes);
    final pageThemes = cacheHit
        ? _pageThemesCache!
        : LedgerPageThemes(
            tokens: tokens,
            fontFamily: _fontFamily,
            backgroundImagePath: backgroundPath,
            backgroundImageBytes: backgroundBytes,
            componentImagePaths: componentPaths,
            componentImageBytes: componentBytes,
            pageBackgroundPaths: pageBackgroundPaths,
            pageBackgroundBytes: pageBackgroundBytes,
          );
    _pageThemesCache = pageThemes;
    _pageThemesTokens = tokens;
    _pageThemesFont = _fontFamily;
    _pageThemesBackgroundPath = backgroundPath;
    _pageThemesBackgroundBytes = backgroundBytes;
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: '寄己记',
      // 说明书截图等验收材料需要干净界面：调试期不挂右上角 DEBUG 角标。
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      scrollBehavior: const LedgerScrollBehavior(),
      scaffoldMessengerKey: appMessengerKey,
      theme: buildLedgerThemeWithBackground(
        Brightness.light,
        tokens,
        _fontFamily,
        backgroundImagePath: backgroundPath,
        backgroundImageBytes: backgroundBytes,
        componentImagePaths: componentPaths,
        componentImageBytes: componentBytes,
      ),
      darkTheme: buildLedgerThemeWithBackground(
        Brightness.dark,
        tokens,
        _fontFamily,
        backgroundImagePath: backgroundPath,
        backgroundImageBytes: backgroundBytes,
        componentImagePaths: componentPaths,
        componentImageBytes: componentBytes,
      ),
      themeMode: active == null
          ? _themeMode
          : active.editingBrightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light,
      // 裁切预览逐帧换图；主题过渡会把旧图和新图做 200ms 交叉淡入，
      // 反而形成明暗闪动。编辑期间只做直接替换。
      themeAnimationDuration: active == null
          ? kThemeAnimationDuration
          : Duration.zero,
      builder: (context, child) {
        final route = AccountTrackingScope(
          enabled: _bootData?.features.accountTrackingEnabled ?? true,
          child: child ?? const SizedBox.shrink(),
        );
        // 始终保留编辑作用域，只换 notifier：开始 / 结束编辑不再改动上层结构，
        // Navigator 不会被重新挂载。
        final scoped = ThemeEditScope(
          notifier: _backgroundEdit ? null : active,
          child: route,
        );
        final content = !context.ledgerMotif.hasImage
            ? scoped
            : LedgerBackdrop(editSession: active, child: scoped);
        // 颜色吸管在打开弹窗前截取这一层：包含当前页面与背景，不包含新弹窗。
        return RepaintBoundary(
          key: const ValueKey('color-sample-surface'),
          child: GlassTuningScope(
            notifier: _glassTuning,
            child: LiquidGlassStrengthScope(
              notifier: _liquidGlassStrength,
              child: GlassEffectScope(notifier: _glassMode, child: content),
            ),
          ),
        );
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
              device: data.deviceBridge,
              notifier: data.notifier,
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
            localBills: data.localBillsImport,
            captureEnabled: privacyAccepted,
            accountTrackingEnabled: data.features.accountTrackingEnabled,
            localData: data.localData,
            notifier: data.notifier,
            uiPrefs: data.uiPrefs,
            reminderScheduler: data.reminderScheduler,
            themePreference: _theme,
            onThemeChanged: (theme) => setState(() => _theme = theme),
            statsBasis: _statsBasis,
            onStatsBasisChanged: (basis) => setState(() => _statsBasis = basis),
            onGlassModeChanged: (mode) => _changeGlassMode(data, mode),
            onLiquidGlassStrengthChanged: (strength) =>
                _changeLiquidGlassStrength(data, strength),
            pageExtensions: data.pageExtensions,
            themePacks: data.themePacks,
            themeId: _themeId,
            onThemePackChanged: (id) => _changeThemePack(data, id),
            resolveThemeFont: _themeFonts.load,
            reveal: _reveal,
            onImport: () => _openImport(context, data),
            onStartThemeEdit: _startThemeEdit,
            onCancelThemeEdit: _cancelThemeEdit,
            onConfirmThemeEdit: _confirmThemeEdit,
            themeEditSaving: _editSaving,
            pageSwitchRequest: _pageSwitchRequest,
            onStartBackgroundEdit: _startBackgroundEdit,
            pageThemes: pageThemes,
          );
        },
      ),
    );
  }
}
