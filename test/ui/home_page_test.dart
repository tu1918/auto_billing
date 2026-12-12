import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/capture_runner.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/account_prefs.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/application/usecases/link_paths.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/application/usecases/merge_txns.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/fab_settings.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/page_shell.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/store/account_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ui/ledger_reveal.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/background_edit_panel.dart';
import 'package:flowledger/ui/widgets/theme_edit_tray.dart';
import 'package:flowledger/ui/pages/home_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/page_themes.dart';
import 'package:flowledger/ui/widgets/glass_effect.dart';
import 'package:flowledger/ui/widgets/ledger_glass_surface.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'fake_device_bridge.dart';
import 'phone_viewport.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> sessionWith(List<Op> ops) async {
  final store = MemoryStore();
  if (ops.isNotEmpty) await store.append(ops, base: 0);
  final session = LedgerSession(
    store: store,
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

final class _SilentDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

/// 只关心页面来源是否就绪：首页提示卡的判定全部来自这个状态。
final class _PageWatcher implements BillingWatcher {
  _PageWatcher({required this.watcherStatus});

  WatcherStatus watcherStatus;

  static CsvParseResult _noDrafts(CapturedEvent event) =>
      const CsvParseResult();

  @override
  TxnSource get source => TxnSource.page;

  @override
  BillingEventParser get parser => _noDrafts;

  @override
  int get parserVersion => 1;

  @override
  Future<WatcherStatus> status() async => watcherStatus;

  @override
  Future<List<CapturedEvent>> drain() async => const [];

  @override
  Future<void> ack() async {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {}
}

CaptureRunner pageRunner(
  LedgerSession session, {
  required bool permissionGranted,
  required bool running,
}) {
  final registry = WatcherRegistry([
    _PageWatcher(
      watcherStatus: WatcherStatus(
        source: TxnSource.page,
        running: running,
        permissionGranted: permissionGranted,
      ),
    ),
  ]);
  return CaptureRunner(
    registry: registry,
    capture: CaptureEventsUseCase(
      session: session,
      registry: registry,
      diagnostics: _SilentDiagnostics(),
    ),
    diagnostics: _SilentDiagnostics(),
    device: FakeDeviceBridge(),
  );
}

List<Op> sampleOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '零钱',
        occurredAt: DateTime(2026, 11, 6, 9),
        amountCents: 20000,
        direction: Direction.inflow,
        counterparty: '张三',
        description: '转账备注',
        externalId: '1',
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 1,
      ),
    ],
    issues: const [],
  ),
  AccountClaimed(
    id: 'c1',
    deviceId: 'dev',
    recordedAt: t0,
    accountId: 'acct:零钱',
    name: '微信零钱',
    type: AccountType.wechatWallet,
    openingBalanceCents: 10000,
  ),
];

List<Op> twoAccountOps() => [
  ...sampleOps(),
  AccountClaimed(
    id: 'c2',
    deviceId: 'dev',
    recordedAt: t0,
    accountId: 'acct:招商银行储蓄卡',
    name: '招商银行储蓄卡',
    type: AccountType.bankCard,
    openingBalanceCents: 100000,
  ),
];

List<Op> transferOps() => [
  TransferAdded(
    id: 't1',
    deviceId: 'dev',
    recordedAt: t0,
    fromAccountHint: '招商银行储蓄卡',
    toAccountHint: '零钱',
    amountCents: 50000,
    occurredAt: DateTime(2026, 11, 9, 10),
    needsRepay: false,
  ),
];

List<Op> duplicateOps({int count = 2}) => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      for (final row in [for (var i = 1; i <= count; i++) i])
        TxnDraft(
          accountHint: '零钱',
          occurredAt: DateTime(2026, 11, 9, 10, row - 1),
          amountCents: 1200,
          direction: Direction.outflow,
          counterparty: '',
          description: '午饭',
          externalId: null,
          status: TxnStatus.ok,
          flowHint: FlowHint.none,
          rowIndex: row,
        ),
    ],
    issues: const [],
  ),
];

List<Op> longAccountOps() => [
  AccountClaimed(
    id: 'a1',
    deviceId: 'dev',
    recordedAt: t0,
    accountId: 'acct:支付宝小荷包(生活费)',
    name: '支付宝小荷包(生活费？(每月3k))',
    type: AccountType.savingsPouch,
    openingBalanceCents: 0,
  ),
  AccountClaimed(
    id: 'a2',
    deviceId: 'dev',
    recordedAt: t0,
    accountId: 'acct:工商银行',
    name: '中国工商银行储蓄卡(5590)***杰',
    type: AccountType.bankCard,
    openingBalanceCents: 0,
  ),
];

List<Op> pathCandidateOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '美团',
        occurredAt: DateTime(2026, 11, 5, 10),
        amountCents: 3000,
        direction: Direction.outflow,
        counterparty: '美团外卖',
        description: '外卖',
        externalId: 'O1',
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 1,
        layer: PaymentLayer.order,
      ),
      TxnDraft(
        accountHint: '京东',
        occurredAt: DateTime(2026, 11, 5, 10, 1),
        amountCents: 3000,
        direction: Direction.outflow,
        counterparty: '京东商城',
        description: '购物',
        externalId: 'O2',
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 2,
        layer: PaymentLayer.order,
      ),
      TxnDraft(
        accountHint: '支付宝余额',
        occurredAt: DateTime(2026, 11, 5, 10, 2),
        amountCents: 3000,
        direction: Direction.outflow,
        counterparty: '支付宝',
        description: '付款',
        externalId: 'P1',
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 3,
        layer: PaymentLayer.payment,
      ),
    ],
    issues: const [],
  ),
];

Future<void> scrollHomeTo(WidgetTester tester, Finder finder) async {
  await tester.drag(find.byType(CustomScrollView), const Offset(0, -320));
  await tester.pumpAndSettle();
  await tester.ensureVisible(finder);
}

Future<void> pumpHome(
  WidgetTester tester,
  LedgerSession session, {
  VoidCallback? onImport,
  CaptureRunner? capture,
  LedgerReveal? reveal,
  ThemeData? theme,
  UiPrefsUseCase? uiPrefs,
  void Function(ThemePageKind page, ThemeComponentKind? kind)? onStartThemeEdit,
  ThemeEditSession? editSession,
  bool themeEditBackgroundOnly = false,
  VoidCallback? onCancelThemeEdit,
  LedgerPageThemes? pageThemes,
  GlassEffectMode glassMode = GlassEffectMode.regular,
  LiquidGlassPreset liquidPreset = LiquidGlassPreset.standard,
}) async {
  // 默认的 800×600 太矮，手机上会看不到首页第一天的流水。
  usePhoneHeight(tester);
  Widget home = HomePage(
    session: session,
    claim: ClaimAccountUseCase(session: session),
    accountPrefs: AccountPrefsUseCase(store: MemoryAccountPrefsStore()),
    merge: MergeAccountsUseCase(session: session),
    editTxn: EditTxnUseCase(session: session),
    confirmMerge: ConfirmTxnMergeUseCase(session: session),
    rejectMerge: RejectTxnMergeUseCase(session: session),
    linkPaths: LinkPathsUseCase(session: session),
    addTxn: AddTxnUseCase(session: session),
    deleteTxn: DeleteTxnUseCase(session: session),
    dataDirectory: '/data/user/0/online.jjji.flowledger/files/ledger',
    device: FakeDeviceBridge(),
    onImport: onImport,
    capture: capture,
    reveal: reveal,
    uiPrefs: uiPrefs,
    onStartThemeEdit: onStartThemeEdit,
    themeEditBackgroundOnly: themeEditBackgroundOnly,
    onCancelThemeEdit: onCancelThemeEdit,
    pageThemes: pageThemes,
  );
  if (editSession != null) {
    home = ThemeEditScope(notifier: editSession, child: home);
  }
  // 托盘依赖全局档位；液态预设只影响托盘材质。
  final glassNotifier = ValueNotifier(glassMode);
  final presetNotifier = ValueNotifier(liquidPreset);
  addTearDown(glassNotifier.dispose);
  addTearDown(presetNotifier.dispose);
  home = LiquidGlassPresetScope(
    notifier: presetNotifier,
    child: GlassEffectScope(notifier: glassNotifier, child: home),
  );
  await tester.pumpWidget(MaterialApp(theme: theme, home: home));
}

void main() {
  testWidgets('首页只放本月收支与明细，总资产在账户页签，筛选在流水页签', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    expect(find.text('寄己记'), findsOneWidget);
    expect(find.text('本月收支'), findsOneWidget);
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('自动记账采集'), findsNothing);
    expect(find.text('总资产'), findsNothing);
    expect(find.byKey(const ValueKey('home-view-all')), findsOneWidget);

    // 流水页签：区间切换与筛选收在摘要卡里，默认收起。
    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    expect(find.text('筛选'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '本月'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '全部平台'), findsNothing);

    await tester.tap(find.text('筛选'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, '全部平台'), findsOneWidget);

    // 账户页签：总资产卡搬到这里。
    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.text('总资产'), findsOneWidget);
    // 首页保活时提示条也会出现同样的数字，所以放宽到「至少一处」。
    expect(find.text('¥ 300.00'), findsWidgets);
  });

  testWidgets('总资产主卡使用主题种子色而不是生成的重点色', (tester) async {
    const source = '''
{
  "schema": 1,
  "id": "semantic-colors",
  "name": "颜色角色",
  "version": 1,
  "light": {
    "seed": "#6EB0E8",
    "primary": "#3B6187",
    "onPrimary": "#FFFFFF"
  }
}
''';
    final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(source));
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, theme: theme);
    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();

    final surface = tester.widget<LedgerGlassSurface>(
      find
          .ancestor(
            of: find.text('总资产').first,
            matching: find.byType(LedgerGlassSurface),
          )
          .first,
    );
    expect(theme.colorScheme.primary, const Color(0xFF3B6187));
    expect(surface.color, const Color(0xFF6EB0E8));
  });

  testWidgets('托盘激活、左上角标记与悬浮加号都使用页面种子色', (tester) async {
    final store = MemoryUiPrefsStore()..fabSettings = const FabSettings();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    final session = await sessionWith(sampleOps());
    final themes = LedgerPageThemes(
      tokens: const ThemeTokens(
        id: 'seed-elements',
        name: '种子色元素',
        version: 1,
        light: ThemePalette(seed: 0xFF9BD4BD),
        pages: {
          ThemePageKind.transactions: ThemePageTokens(lightSeed: 0xFFB3472E),
          ThemePageKind.reports: ThemePageTokens(lightSeed: 0xFF3568B8),
        },
      ),
    );
    await pumpHome(tester, session, uiPrefs: prefs, pageThemes: themes);

    Color seedOf(ThemePageKind page) => themes
        .themeFor(page, Brightness.light)
        .extension<LedgerColorRoles>()!
        .theme;
    Color selectedTabColor(Key key) {
      final icon = find
          .descendant(of: find.byKey(key), matching: find.byType(Icon))
          .last;
      return IconTheme.of(tester.element(icon)).color!;
    }

    Color materialColor(Key key) => tester
        .widget<Material>(
          find
              .descendant(of: find.byKey(key), matching: find.byType(Material))
              .first,
        )
        .color!;
    Color markColor() {
      final mark = tester.widget<Container>(
        find
            .ancestor(
              of: find.byIcon(Icons.menu_book_rounded),
              matching: find.byType(Container),
            )
            .first,
      );
      return (mark.decoration! as BoxDecoration).color!;
    }

    final txnSeed = seedOf(ThemePageKind.transactions);
    expect(txnSeed, const Color(0xFFB3472E));
    expect(
      themes
          .themeFor(ThemePageKind.transactions, Brightness.light)
          .colorScheme
          .primary,
      isNot(txnSeed),
    );
    // 打开时在首页页签：没有单独覆盖，用全局种子色。
    final homeSeed = seedOf(ThemePageKind.home);
    expect(markColor(), homeSeed);
    expect(selectedTabColor(const ValueKey('tray-tab-home')), homeSeed);
    expect(materialColor(const ValueKey('shell-add')), homeSeed);

    // 切到流水页签后，整套种子色跟着换。
    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    expect(markColor(), txnSeed);
    expect(selectedTabColor(const ValueKey('tray-tab-txns')), txnSeed);
    expect(materialColor(const ValueKey('shell-add')), txnSeed);

    await tester.tap(find.byKey(const ValueKey('tray-tab-reports')).first);
    await tester.pumpAndSettle();
    final reportsSeed = seedOf(ThemePageKind.reports);
    expect(reportsSeed, const Color(0xFF3568B8));
    expect(markColor(), reportsSeed);
    expect(selectedTabColor(const ValueKey('tray-tab-reports')), reportsSeed);
    expect(materialColor(const ValueKey('shell-add')), reportsSeed);

    // 拆出来的规划页签有自己的种子色。
    await tester.tap(find.byKey(const ValueKey('tray-tab-planning')).first);
    await tester.pumpAndSettle();
    final planningSeed = seedOf(ThemePageKind.planning);
    expect(planningSeed, isNot(reportsSeed));
    expect(markColor(), planningSeed);
    expect(selectedTabColor(const ValueKey('tray-tab-planning')), planningSeed);
    expect(materialColor(const ValueKey('shell-add')), planningSeed);
  });

  testWidgets('卡片模糊共享背景层并使用直接混合，避免顶部拉伸丢失表面', (tester) async {
    const source = '''
{
  "schema": 1,
  "id": "glass-overscroll",
  "name": "玻璃回弹",
  "version": 1,
  "light": {"seed": "#6EB0E8"},
  "effects": {"surfaceOpacity": 0.44, "blurSigma": 6}
}
''';
    final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(source));
    final session = await sessionWith(sampleOps());
    await pumpHome(
      tester,
      session,
      theme: theme,
      glassMode: GlassEffectMode.regular,
    );
    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();

    final filterFinder = find
        .descendant(
          of: find
              .ancestor(
                of: find.text('总资产').first,
                matching: find.byType(LedgerGlassSurface),
              )
              .first,
          matching: find.byType(BackdropFilter),
        )
        .first;
    final filter = tester.widget<BackdropFilter>(filterFinder);
    expect(filter.blendMode, BlendMode.src);
    expect(
      find.ancestor(of: filterFinder, matching: find.byType(BackdropGroup)),
      findsOneWidget,
    );
  });

  testWidgets('点击流水打开详情', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await scrollHomeTo(tester, find.text('张三'));
    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();

    expect(find.text('流水详情'), findsNothing);
    expect(
      find.byKey(const ValueKey('txn-classification-button')),
      findsOneWidget,
    );
    expect(find.text('微信零钱'), findsWidgets);
    expect(find.text('2026-11-06 09:00'), findsOneWidget);
    expect(find.text('更多信息'), findsOneWidget);
  });

  testWidgets('空账本显示总资产与流水空状态', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    expect(find.text('¥ 0.00'), findsNWidgets(3));
    expect(find.text('还没有流水'), findsOneWidget);
  });

  testWidgets('顶部页签骨架使用顶部页签与浮动记一笔', (tester) async {
    final store = MemoryUiPrefsStore()..pageShell = PageShell.topTabs;
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, uiPrefs: prefs);

    expect(find.byKey(const ValueKey('shell-top-tabs')), findsOneWidget);
    expect(find.byKey(const ValueKey('tray-tab-txns')), findsNothing);
    expect(find.byKey(const ValueKey('shell-add')), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('shell-top-tabs')),
        matching: find.text('规划'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('预算'), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-open-budget')), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('shell-top-tabs')),
        matching: find.text('报表'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-section-summary')),
      findsOneWidget,
    );
  });

  testWidgets('隐藏悬浮加号后任何骨架都不再显示记一笔入口', (tester) async {
    final store = MemoryUiPrefsStore()
      ..pageShell = PageShell.topTabs
      ..fabSettings = const FabSettings(enabled: false);
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, uiPrefs: prefs);

    expect(find.byKey(const ValueKey('shell-add')), findsNothing);
    expect(find.byTooltip('记一笔'), findsNothing);
  });

  testWidgets('自定义加号可以换图标并显示在右下区域', (tester) async {
    final store = MemoryUiPrefsStore()
      ..fabSettings = const FabSettings(
        enabled: true,
        x: 0.5,
        y: 0.4,
        icon: 'payments_rounded',
        size: 64,
        shape: FabShape.rounded,
      );
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, uiPrefs: prefs);

    expect(find.byKey(const ValueKey('shell-add')), findsOneWidget);
    expect(find.byIcon(Icons.payments_rounded), findsOneWidget);
    final fab = tester.getCenter(find.byKey(const ValueKey('shell-add')));
    expect(fab.dx, greaterThan(300));
  });

  testWidgets('长按加号拖动后位置直接写入偏好', (tester) async {
    final store = MemoryUiPrefsStore()..fabSettings = const FabSettings();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, uiPrefs: prefs);

    final fab = find.byKey(const ValueKey('shell-add'));
    final start = tester.getCenter(fab);
    final gesture = await tester.startGesture(start);
    await tester.pump(kLongPressTimeout);
    await gesture.moveBy(const Offset(-200, -160));
    await tester.pump();
    // 拖拽尚未结束，不写入偏好。
    expect(prefs.fabSettings.x, 1);
    expect(prefs.fabSettings.y, 1);

    await gesture.up();
    await tester.pumpAndSettle();

    final saved = prefs.fabSettings;
    expect(saved.x, lessThan(1));
    expect(saved.y, lessThan(1));
    expect(tester.getCenter(fab), isNot(equals(start)));
  });

  testWidgets('悬浮加号跟随当前页种子色', (tester) async {
    final store = MemoryUiPrefsStore()..fabSettings = const FabSettings();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    final session = await sessionWith(sampleOps());
    final themes = LedgerPageThemes(
      tokens: const ThemeTokens(
        id: 'custom',
        name: '我的主题',
        version: 1,
        light: ThemePalette(seed: 0xFF9BD4BD),
        pages: {
          ThemePageKind.transactions: ThemePageTokens(lightSeed: 0xFFB3472E),
        },
      ),
    );
    await pumpHome(tester, session, uiPrefs: prefs, pageThemes: themes);

    // 记一笔按钮浮在页面上，配色跟着当前页走；先切到流水页签再断言。
    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    final expected = themes
        .themeFor(ThemePageKind.transactions, Brightness.light)
        .extension<LedgerColorRoles>()!
        .theme;
    final material = tester.widget<Material>(
      find.descendant(
        of: find.byKey(const ValueKey('shell-add')),
        matching: find.byType(Material),
      ),
    );
    expect(material.color, expected);

    // 托盘中间的记一笔加号已移除，悬浮加号是唯一入口。
    expect(find.byKey(const ValueKey('tray-add')), findsNothing);
  });

  testWidgets('iOS 骨架使用底部 Cupertino 页签与 AppBar 记一笔', (tester) async {
    final store = MemoryUiPrefsStore()..pageShell = PageShell.ios;
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, uiPrefs: prefs);

    expect(find.byType(CupertinoTabBar), findsOneWidget);
    expect(find.byKey(const ValueKey('shell-ios-tabs')), findsOneWidget);
    expect(find.byKey(const ValueKey('tray-tab-txns')), findsNothing);
    expect(find.byKey(const ValueKey('shell-add')), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(CupertinoTabBar),
        matching: find.text('账户'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('账户'), findsWidgets);
  });

  testWidgets('主题包里的旧 shell 字段不再改变页面骨架', (tester) async {
    const theme = '''
{
  "schema": 4,
  "id": "legacy-shell",
  "name": "旧骨架声明",
  "version": 1,
  "light": {"seed": "#007AFF"},
  "components": {"shell": "ios"}
}
''';
    final session = await sessionWith(sampleOps());
    await pumpHome(
      tester,
      session,
      theme: buildLedgerTheme(Brightness.light, parseThemeTokens(theme)),
    );

    expect(find.byKey(const ValueKey('tray-tab-txns')), findsWidgets);
    expect(find.byKey(const ValueKey('shell-ios-tabs')), findsNothing);
  });

  testWidgets('可以隐藏首页本月收支，账户页的总资产受同一开关', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    expect(find.text('收入'), findsOneWidget);
    expect(find.text('支出'), findsOneWidget);
    expect(find.text('结余'), findsOneWidget);
    await tester.tap(find.byTooltip('隐藏金额'));
    await tester.pump();

    expect(find.text('¥ ••••••'), findsWidgets);
    expect(session.view.assetsCents, 30000);
    await tester.tap(find.byTooltip('显示金额'));
    await tester.pump();
    expect(find.text('¥ ••••••'), findsNothing);

    // 账户页的总资产卡与首页共用同一个隐藏开关。
    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.text('总资产'), findsOneWidget);
    await tester.tap(find.byTooltip('隐藏金额'));
    await tester.pump();
    expect(find.text('¥ ••••••'), findsWidgets);
    await tester.tap(find.byTooltip('显示金额'));
    await tester.pump();
    expect(find.text('¥ ••••••'), findsNothing);
  });

  testWidgets('顶栏不再放导入、设置与调试按钮，入口收进设置页', (tester) async {
    var tapped = false;
    final session = await sessionWith(const []);
    await pumpHome(tester, session, onImport: () => tapped = true);

    expect(find.byTooltip('导入账单'), findsNothing);
    expect(find.byTooltip('设置'), findsNothing);
    expect(find.byTooltip('重新处理流水'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('tray-tab-settings')).first);
    await tester.pumpAndSettle();

    expect(find.text('设置'), findsWidgets);
    expect(find.text('账单导入'), findsOneWidget);
    await tester.tap(find.text('账单导入'));
    expect(tapped, isTrue);

    await tester.drag(
      find.byKey(const ValueKey('settings-list')),
      const Offset(0, -900),
    );
    await tester.pumpAndSettle();
    expect(find.text('本地数据'), findsOneWidget);
    expect(find.text('op 记录 0 条'), findsOneWidget);
    expect(find.text('重新处理流水'), findsOneWidget);
    expect(
      find.text('/data/user/0/online.jjji.flowledger/files/ledger'),
      findsOneWidget,
    );
  });

  testWidgets('常规与三个液态预设共用同一托盘结构和静态布局', (tester) async {
    final session = await sessionWith(sampleOps());

    await pumpHome(tester, session, glassMode: GlassEffectMode.regular);
    expect(find.byType(GlassTabBar), findsOneWidget);
    expect(find.byType(BottomAppBar), findsNothing);
    final regularSize = tester.getSize(find.byType(GlassTabBar));

    for (final preset in LiquidGlassPreset.values) {
      await pumpHome(
        tester,
        session,
        glassMode: GlassEffectMode.liquid,
        liquidPreset: preset,
      );
      expect(find.byType(GlassTabBar), findsOneWidget);
      expect(find.byType(BottomAppBar), findsNothing);
      expect(tester.getSize(find.byType(GlassTabBar)), regularSize);
    }
  });

  testWidgets('首页是独立圆钮，其余五项位于药丸托盘', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(tray.tabs, hasLength(5));
    expect(tray.barBorderRadius, tray.barHeight / 2);
    expect(tray.indicatorBorderRadius, tray.barBorderRadius);
    expect(tray.extraButton!.placement, GlassExtraButtonPlacement.left);
    expect(tray.extraButton!.selected, isTrue);
    expect(tray.selectedIndex, 0);

    final homeButton = find
        .ancestor(
          of: find.byKey(const ValueKey('tray-tab-home')),
          matching: find.byType(GlassButton),
        )
        .first;
    final homeSize = tester.getSize(homeButton);
    expect(homeSize.width, homeSize.height);
    expect(homeSize.width, tray.barHeight);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')));
    await tester.pumpAndSettle();
    final after = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(after.extraButton!.selected, isFalse);
    expect(after.selectedIndex, 0);
  });

  testWidgets('液态玻璃托盘在静止状态也使用完整折射背景', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, glassMode: GlassEffectMode.liquid);

    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(tray.quality, GlassQuality.premium);
    expect(tray.backgroundQuality, GlassQuality.premium);
  });

  testWidgets('液态预设读取主题包声明的光学参数', (tester) async {
    const source = '''
{
  "schema": 6,
  "id": "glass-presets",
  "name": "玻璃预设",
  "version": 1,
  "light": {"seed": "#6EB0E8"},
  "trayGlass": {
    "liquid": {
      "clear": {
        "opacity": 0.12,
        "refraction": 0.3,
        "dispersion": 0.2,
        "frost": 3,
        "highlight": 0.8,
        "saturation": 1.4
      }
    }
  }
}
''';
    final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(source));
    final session = await sessionWith(sampleOps());
    await pumpHome(
      tester,
      session,
      theme: theme,
      glassMode: GlassEffectMode.liquid,
      liquidPreset: LiquidGlassPreset.clear,
    );

    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    final settings = tray.settings!;
    expect(settings.glassColor.a, closeTo(0.12, 0.001));
    expect(settings.thickness, closeTo(28.8, 0.001));
    expect(settings.refractiveIndex, closeTo(1.214, 0.001));
    expect(settings.chromaticAberration, closeTo(0.064, 0.001));
    expect(settings.frost, 3);
    expect(settings.rimLight, 0.8);
    expect(settings.saturation, 1.4);
  });

  testWidgets('常规托盘读取主题包声明的透明度与模糊', (tester) async {
    const source = '''
{
  "schema": 6,
  "id": "regular-glass",
  "name": "常规玻璃",
  "version": 1,
  "light": {"seed": "#6EB0E8"},
  "trayGlass": {
    "regular": {"opacity": 0.86, "blur": 6, "saturation": 1.2}
  }
}
''';
    final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(source));
    final session = await sessionWith(sampleOps());
    await pumpHome(
      tester,
      session,
      theme: theme,
      glassMode: GlassEffectMode.regular,
    );

    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    final settings = tray.settings!;
    expect(settings.glassColor.a, closeTo(0.86, 0.001));
    expect(settings.blur, 6);
    expect(settings.saturation, 1.2);
    expect(settings.refractiveIndex, 1);
    expect(settings.chromaticAberration, 0);
  });

  testWidgets('底栏提供首页、流水、账户、报表、规划、设置六个页签', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    expect(find.byKey(const ValueKey('tray-tab-home')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-txns')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-accounts')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-reports')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-planning')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-settings')), findsWidgets);

    // 首页圆钮只用图标；其余五个托盘页签显示文案。
    bool tabLabel(String label) => find
        .descendant(
          of: find.byKey(const ValueKey('tray-control')),
          matching: find.text(label),
        )
        .evaluate()
        .isNotEmpty;
    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(tray.extraButton!.label, '首页');
    expect(tabLabel('流水'), isTrue);
    expect(tabLabel('账户'), isTrue);
    expect(tabLabel('报表'), isTrue);
    expect(tabLabel('规划'), isTrue);
    expect(tabLabel('设置'), isTrue);

    // 报表页签直接落在报表页。
    await tester.tap(find.byKey(const ValueKey('tray-tab-reports')));
    await tester.pumpAndSettle();
    expect(tabLabel('报表'), isTrue);
    expect(
      find.byKey(const ValueKey('report-section-summary')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('report-trend-line-chart')),
      findsOneWidget,
    );
  });

  testWidgets('窄屏下六个页签与中间记一笔不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('tray-tab-settings')), findsWidgets);
    expect(find.byTooltip('记一笔'), findsOneWidget);
  });

  testWidgets('点账户页签显示账户视图与默认图标', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();

    expect(find.text('微信零钱'), findsWidgets);
    expect(find.text('我的账户'), findsOneWidget);
    expect(find.text('校准'), findsNothing);
    expect(find.byIcon(Icons.wechat), findsOneWidget);
  });

  testWidgets('左右滑动可以切换到账户视图', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    // 首页 → 流水 → 账户，连滑两页。
    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('微信零钱'), findsWidgets);
  });

  testWidgets('窄屏下首页与账户视图不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    expect(find.text('本月收支'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.text('总资产'), findsOneWidget);
    expect(find.text('我的账户'), findsOneWidget);
  });

  testWidgets('待确认卡片的「去处理」直接打开候选弹层', (tester) async {
    final session = await sessionWith(duplicateOps());
    await pumpHome(tester, session);

    await tester.tap(find.text('去处理'));
    await tester.pumpAndSettle();

    expect(find.text('保留这一条'), findsOneWidget);
  });

  testWidgets('路径待确认的「去处理」直接打开路径选择弹层', (tester) async {
    final session = await sessionWith(pathCandidateOps());
    await pumpHome(tester, session);

    await tester.tap(find.text('去处理'));
    await tester.pumpAndSettle();

    expect(find.text('路径待确认'), findsWidgets);
    expect(find.text('确认这条路径'), findsOneWidget);
  });

  testWidgets('疑似同一笔可以保留一条', (tester) async {
    final session = await sessionWith(duplicateOps());
    await pumpHome(tester, session);

    expect(find.text('1 项待确认'), findsOneWidget);
    await scrollHomeTo(tester, find.widgetWithText(ActionChip, '疑似同一笔').first);
    expect(find.text('疑似同一笔'), findsNWidgets(2));
    await tester.tap(find.widgetWithText(ActionChip, '疑似同一笔').first);
    await tester.pumpAndSettle();
    expect(find.text('保留这一条'), findsOneWidget);

    await tester.tap(find.text('保留这一条'));
    await tester.pumpAndSettle();

    expect(find.text('疑似同一笔'), findsNothing);
    expect(session.view.txns, hasLength(1));
    expect(find.text('午饭'), findsOneWidget);
  });

  testWidgets('疑似同一笔可以指定保留哪一笔', (tester) async {
    final session = await sessionWith(duplicateOps());
    await pumpHome(tester, session);

    await scrollHomeTo(tester, find.widgetWithText(ActionChip, '疑似同一笔').first);
    await tester.tap(find.widgetWithText(ActionChip, '疑似同一笔').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('merge-candidate-keep-txn:r1:2')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('保留这一条'));
    await tester.pumpAndSettle();

    expect(session.view.txns, hasLength(1));
    expect(session.view.txns.single.id, 'txn:r1:2');
  });

  testWidgets('疑似同一笔可以拒绝合并', (tester) async {
    final session = await sessionWith(duplicateOps());
    await pumpHome(tester, session);

    await scrollHomeTo(tester, find.widgetWithText(ActionChip, '疑似同一笔').first);
    await tester.tap(find.widgetWithText(ActionChip, '疑似同一笔').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('不是同一笔'));
    await tester.pumpAndSettle();

    expect(find.text('疑似同一笔'), findsNothing);
    expect(session.view.txns, hasLength(2));
    expect(find.text('午饭'), findsNWidgets(2));
  });

  testWidgets('记一笔打开全屏页并保存流水', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    expect(find.byTooltip('记一笔'), findsOneWidget);
    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byKey(const ValueKey('add-txn-page')), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.text('记一笔'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '12.50',
    );
    await tester.enterText(find.widgetWithText(TextFormField, '备注（可选）'), '地铁');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(session.view.txns, hasLength(1));
    expect(find.text('地铁'), findsOneWidget);
    expect(find.text('-¥ 12.50'), findsOneWidget);
  });

  testWidgets('记一笔第一次打开聚焦金额，重开不再抢焦点', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    final amountField = find.widgetWithText(TextFormField, '金额（元）');
    final amountEditable = find.descendant(
      of: amountField,
      matching: find.byType(EditableText),
    );

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(amountEditable).focusNode.hasFocus,
      isTrue,
    );

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<EditableText>(amountEditable).focusNode.hasFocus,
      isFalse,
    );
    final accountField = find.widgetWithText(TextFormField, '账户');
    final accountEditable = find.descendant(
      of: accountField,
      matching: find.byType(EditableText),
    );
    expect(
      tester.widget<EditableText>(accountEditable).focusNode.hasFocus,
      isFalse,
    );

    await tester.tap(amountField);
    await tester.pump();
    expect(
      tester.widget<EditableText>(amountEditable).focusNode.hasFocus,
      isTrue,
    );
  });

  testWidgets('记一笔可以直接选二级类目', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '25.00',
    );

    await tester.ensureVisible(find.text('餐饮'));
    await tester.tap(find.text('餐饮'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('午餐'));
    await tester.tap(find.text('午餐'));
    await tester.pumpAndSettle();

    final submit = find.widgetWithText(FilledButton, '保存');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    final txn = session.view.txns.single;
    expect(txn.categoryId, 'cat:expense.food.lunch');
    expect(txn.categoryPath, '餐饮 / 午餐');
  });

  testWidgets('记一笔的类目网格在窄屏下不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = await sessionWith(twoAccountOps());
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('餐饮'));
    await tester.tap(find.text('餐饮'));
    await tester.pumpAndSettle();

    expect(find.text('午餐'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('记一笔可以记成待收', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('待收'));
    await tester.pumpAndSettle();

    expect(find.text('待收'), findsOneWidget);
    expect(find.text('待还'), findsNothing);
    expect(find.text('待收对象'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, '借出金额（元）'),
      '100.00',
    );

    await tester.tap(find.byKey(const ValueKey('txn-party')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '搜索或新建待收对象'), '示例公司');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('party-create')));
    await tester.pumpAndSettle();

    final submit = find.widgetWithText(FilledButton, '保存');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    final borrow = session.view.borrows.single;
    expect(borrow.externalParty, '示例公司');
    expect(borrow.isPayable, isFalse);
    expect(borrow.outstandingCents, 10000);
    expect(session.view.txns, isEmpty);
    expect(
      session.view.parties.selectable.any((party) => party.name == '示例公司'),
      isTrue,
    );
    expect(find.text('已保存待收'), findsOneWidget);
  });

  testWidgets('记一笔在支出与收入下面分别提供待收和待还', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('待收'));
    await tester.pumpAndSettle();

    expect(find.text('待收对象'), findsOneWidget);
    expect(find.text('借出金额（元）'), findsOneWidget);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('待还'));
    await tester.pumpAndSettle();

    expect(find.text('还款对象'), findsOneWidget);
    expect(find.text('借入金额（元）'), findsOneWidget);
  });

  testWidgets('添加流水里的长账户名下拉在手机宽度内不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2358);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = await sessionWith(longAccountOps());
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('资金转移'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('转出账户'), findsOneWidget);
    expect(find.text('转入账户'), findsOneWidget);
  });

  testWidgets('没有两个账户时资金转移给出提示而不是展开空下拉', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('资金转移'));
    await tester.pumpAndSettle();

    expect(find.text('资金转移至少需要两个账户'), findsOneWidget);
    expect(find.text('转出账户'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('记一笔全屏内容可滚动且底栏不透明', (tester) async {
    final session = await sessionWith(twoAccountOps());
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();

    final page = find.byKey(const ValueKey('add-txn-page'));
    final footer = find.byKey(const ValueKey('add-txn-footer'));
    final scrollbar = find.descendant(
      of: page,
      matching: find.byType(Scrollbar),
    );
    expect(scrollbar, findsOneWidget);
    expect(tester.widget<Scrollbar>(scrollbar).thumbVisibility, isTrue);
    expect(footer, findsOneWidget);
    final footerSurface = tester.widget<Material>(footer);
    expect(footerSurface.color?.a, 1);
    expect(
      find.ancestor(
        of: find.widgetWithText(FilledButton, '保存'),
        matching: find.byType(SingleChildScrollView),
      ),
      findsNothing,
    );

    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('资金转移'));
    await tester.pumpAndSettle();
    expect(find.text('转出账户'), findsOneWidget);
  });

  testWidgets('记一笔直接显示日期与时间，不藏在更多选项里', (tester) async {
    final session = await sessionWith(twoAccountOps());
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();

    expect(find.text('今天'), findsOneWidget);
    expect(find.text('12:00'), findsOneWidget);
    expect(find.text('更多选项'), findsNothing);
  });

  testWidgets('记一笔用滚轴选择时间', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, '12:00'));
    await tester.pumpAndSettle();

    expect(find.text('选择流水时间'), findsOneWidget);
    expect(find.byType(CupertinoDatePicker), findsOneWidget);

    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
  });

  testWidgets('记一笔用滚轴选择日期', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, '今天'));
    await tester.pumpAndSettle();

    expect(find.text('选择流水日期'), findsOneWidget);
    expect(find.byType(CupertinoPicker), findsNWidgets(3));

    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
  });

  testWidgets('记一笔按支出收入不计入组织，并保留周期性占位', (tester) async {
    final session = await sessionWith(twoAccountOps());
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();

    expect(find.text('收支'), findsNothing);
    expect(find.text('待收待还'), findsNothing);
    expect(find.text('支出'), findsOneWidget);
    expect(find.text('收入'), findsOneWidget);
    expect(find.text('不计入'), findsOneWidget);
    expect(find.text('普通支出'), findsNothing);
    expect(find.text('待收'), findsOneWidget);
    // 周期是方式不是类型：记一笔里不再有方式型的选项，
    // 周期性收支去计划层建。
    expect(find.text('周期性支出'), findsNothing);
    expect(find.text('周期性收入'), findsNothing);
    expect(find.text('资金转移'), findsNothing);
    expect(find.text('同时记录资金转移'), findsNothing);
    expect(find.text('金额（元）'), findsOneWidget);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    expect(find.text('普通收入'), findsNothing);
    expect(find.text('待还'), findsOneWidget);
    expect(find.text('周期性收入'), findsNothing);
    expect(find.text('周期性支出'), findsNothing);

    // 不计入本身是默认记法，资金转移只是可选项。
    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    expect(find.text('资金转移'), findsOneWidget);
    expect(find.text('普通收入'), findsNothing);
    expect(find.text('待收'), findsNothing);
    expect(find.text('待还'), findsNothing);
    expect(find.text('金额（元）'), findsOneWidget);
    final transferChip = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('entry-variant-transfer')),
    );
    expect(transferChip.selected, isFalse);

    await tester.tap(find.text('资金转移'));
    await tester.pumpAndSettle();
    expect(find.text('转移金额（元）'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('entry-variant-transfer')),
          )
          .selected,
      isTrue,
    );

    await tester.tap(find.text('资金转移'));
    await tester.pumpAndSettle();
    expect(find.text('金额（元）'), findsOneWidget);
  });

  testWidgets('不选待还时按普通收入保存', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '88.00',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '备注（可选）'),
      '普通收入',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final txn = session.view.txns.single;
    expect(txn.flow, FlowKind.income);
    expect(txn.amountCents, 8800);
    expect(txn.description, '普通收入');
  });

  testWidgets('不选资金转移时按普通不计入保存', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '10.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final txn = session.view.txns.single;
    expect(txn.flow, FlowKind.excluded);
    expect(txn.amountCents, 1000);
    expect(txn.affectsBalance, isFalse);
  });

  testWidgets('选择资金转移后保存两侧流水与补回', (tester) async {
    final session = await sessionWith(twoAccountOps());
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('资金转移'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, '转移金额（元）'),
      '12.50',
    );

    final repay = find.widgetWithText(CheckboxListTile, '需要补回');
    await tester.ensureVisible(repay);
    await tester.tap(repay);
    await tester.pumpAndSettle();

    expect(find.textContaining('需要补入 ¥ 12.50'), findsOneWidget);
    expect(find.textContaining('需要补出 ¥ 12.50'), findsOneWidget);

    final submit = find.widgetWithText(FilledButton, '保存');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(session.view.groups, hasLength(1));
    expect(session.view.borrows.single.outstandingCents, 1250);
    expect(session.view.borrowPositionsCents['acct:招商银行储蓄卡'], 1250);
    expect(session.view.borrowPositionsCents['acct:零钱'], -1250);
    expect(find.text('已保存资金转移'), findsOneWidget);
  });

  testWidgets('点主 icon 可以把现有流水改成资金转移并设置补回', (tester) async {
    final session = await sessionWith(twoAccountOps());
    await pumpHome(tester, session);

    final icon = find.byKey(const ValueKey('txn-tap-icon-txn:r1:1'));
    await scrollHomeTo(tester, icon);
    await tester.tap(icon);
    await tester.pumpAndSettle();

    // 修改分类弹层：先切到「不计入」，再选资金转移。
    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('entry-variant-transfer')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();

    expect(find.text('改为资金转移'), findsOneWidget);
    await tester.tap(find.widgetWithText(CheckboxListTile, '需要补回'));
    await tester.pumpAndSettle();
    expect(find.textContaining('需要补入 ¥ 200.00'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(
      session.view.txns.firstWhere((txn) => txn.id == 'txn:r1:1').flow,
      FlowKind.transfer,
    );
    expect(session.view.groups, hasLength(1));
    expect(session.view.borrows.single.amountCents, 20000);
    expect(session.view.borrowPositionsCents['acct:招商银行储蓄卡'], 20000);
    expect(session.view.borrowPositionsCents['acct:零钱'], -20000);
    expect(find.text('已改为资金转移，需要补回'), findsOneWidget);
  });

  testWidgets('点资金转移行打开普通详情，标题可切换视角', (tester) async {
    final session = await sessionWith(transferOps());
    await pumpHome(tester, session);

    await scrollHomeTo(tester, find.text('招商银行储蓄卡 → 零钱'));
    await tester.tap(find.text('招商银行储蓄卡 → 零钱'));
    await tester.pumpAndSettle();

    expect(find.text('资金转移详情'), findsNothing);
    // 标题是两个账户的页签，正文里不再重复双方列表。
    expect(
      find.byKey(const ValueKey('transfer-tab-acct:招商银行储蓄卡')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('transfer-tab-acct:零钱')), findsOneWidget);
    expect(find.text('资金转移双方'), findsNothing);
    expect(find.text('-¥ 500.00'), findsOneWidget);
    expect(find.text('+¥ 500.00'), findsNothing);
    expect(
      find.byKey(const ValueKey('txn-classification-button')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('transfer-tab-acct:零钱')));
    await tester.pumpAndSettle();
    expect(find.text('+¥ 500.00'), findsOneWidget);
    expect(find.text('-¥ 500.00'), findsNothing);
    expect(find.text('资金转移（收入）'), findsOneWidget);

    // 切到转入侧后删除，仍然是整笔一起移除。
    await tester.tap(find.byKey(const ValueKey('txn-delete')));
    await tester.pumpAndSettle();
    expect(find.text('删除这笔资金转移？'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(session.view.txns, isEmpty);
    expect(find.text('已删除'), findsOneWidget);
  });

  testWidgets('资金转移的收支可以切换成支出，并拆回普通流水', (tester) async {
    final session = await sessionWith(transferOps());
    await pumpHome(tester, session);

    await scrollHomeTo(tester, find.text('招商银行储蓄卡 → 零钱'));
    await tester.tap(find.text('招商银行储蓄卡 → 零钱'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('txn-classification-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('支出'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();

    final out = session.view.txns.firstWhere(
      (txn) => txn.id == 'transfer:t1:out',
    );
    expect(out.flow, FlowKind.expense);
    // 这一侧已不再是资金转移，视角页签收起，标题回到普通流水详情。
    expect(find.text('流水详情'), findsNothing);
    expect(
      find.byKey(const ValueKey('transfer-tab-acct:招商银行储蓄卡')),
      findsNothing,
    );
    expect(find.text('已改为支出'), findsOneWidget);
  });

  testWidgets('账户页保留记一笔并在底部提供添加入口', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();

    expect(find.byTooltip('记一笔'), findsOneWidget);
    expect(find.byKey(const ValueKey('accounts-add-entry')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('accounts-add-entry')));
    await tester.pumpAndSettle();
    expect(find.text('添加账户'), findsWidgets);

    await tester.tap(find.text('信贷账户'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, '账户名称'), '零钱通');
    await tester.enterText(
      find.widgetWithText(TextFormField, '当前欠款（元）'),
      '500.00',
    );
    await tester.tap(find.byKey(const ValueKey('add-account-submit')));
    await tester.pumpAndSettle();

    expect(session.view.txns, isEmpty);
    expect(session.view.accounts, hasLength(1));
    expect(session.view.accounts.single.id, 'acct:零钱通');
    expect(session.view.accounts.single.type, AccountType.creditCard);
    expect(find.text('已添加信贷账户「零钱通」'), findsOneWidget);
  });

  testWidgets('滑到账户页后记一笔与添加账户都可达', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);
    expect(find.byTooltip('记一笔'), findsOneWidget);

    // 首页 → 流水 → 账户，连滑两页。
    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('我的账户'), findsOneWidget);
    expect(find.byTooltip('记一笔'), findsOneWidget);
    expect(find.text('添加账户'), findsOneWidget);
  });

  testWidgets('账户页没有管理入口，点账户直接进入详情', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.text('管理'), findsNothing);
    expect(find.text('合并'), findsNothing);

    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();

    expect(find.text('当前余额'), findsOneWidget);
    expect(find.text('这个账户的流水'), findsOneWidget);
  });

  testWidgets('debug 包可以手动重新处理历史流水', (tester) async {
    final store = MemoryStore();
    final session = LedgerSession(
      store: store,
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    await pumpHome(tester, session);

    expect(find.text('晚饭'), findsNothing);

    await store.append([
      Parsed(
        id: 'p2',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r2',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '零钱',
            occurredAt: DateTime(2026, 11, 9, 18),
            amountCents: 2500,
            direction: Direction.outflow,
            counterparty: '',
            description: '晚饭',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 1,
          ),
        ],
        issues: const [],
      ),
    ], base: await store.version());

    // 绕过会话直接落库：页面仍是旧视图，刷新后才重算。
    expect(find.text('晚饭'), findsNothing);
    expect(session.view.txns, isEmpty);

    await tester.tap(find.byKey(const ValueKey('tray-tab-settings')).first);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('重新处理流水'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('重新处理流水'));
    await tester.drag(
      find.byKey(const ValueKey('settings-list')),
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新处理流水'));
    await tester.pumpAndSettle();

    expect(session.view.txns, hasLength(1));
    expect(find.text('已重新处理 1 笔流水'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    expect(find.text('晚饭'), findsOneWidget);
  });

  testWidgets('详情里可以修改收支状态', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await scrollHomeTo(tester, find.text('张三'));
    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-classification-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('支出'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();

    expect(session.view.txns.single.flow, FlowKind.expense);
    expect(find.text('已改为支出'), findsOneWidget);
  });

  testWidgets('删除流水在详情底部，二次确认后从列表消失', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await scrollHomeTo(tester, find.text('张三'));
    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();

    // 行内菜单不再提供删除。
    expect(find.text('删除流水…'), findsNothing);

    final deleteButton = find.byKey(const ValueKey('txn-delete'));
    await tester.ensureVisible(deleteButton);
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    expect(find.text('删除这笔流水？'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(session.view.txns, isEmpty);
    expect(find.text('张三'), findsNothing);
    expect(find.text('已删除'), findsOneWidget);
  });

  testWidgets('页面识别关闭时首页直接给出提示与开启入口', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(
      tester,
      session,
      capture: pageRunner(session, permissionGranted: false, running: false),
    );
    await tester.pumpAndSettle();

    expect(find.text('页面识别已关闭，自动记账不会生效'), findsOneWidget);
    expect(find.text('开启'), findsOneWidget);
  });

  testWidgets('导入对账请求切回流水页并高亮这批流水', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.text('总资产'), findsOneWidget);

    await pumpHome(
      tester,
      session,
      reveal: const LedgerReveal(txnIds: {'txn:r1:1'}),
    );
    await tester.pumpAndSettle();

    // 去对账落在流水页签：筛选摘要在、总资产卡不在。
    expect(find.text('筛选'), findsOneWidget);
    expect(find.text('总资产'), findsNothing);
    expect(find.byKey(const ValueKey('txn-reveal-txn:r1:1')), findsOneWidget);

    // 等自动取消高亮的计时器走完，避免测试结束时报 pending timer。
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('txn-reveal-txn:r1:1')), findsNothing);
  });

  testWidgets('流水批量模式可改类型并删除', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);
    const txnId = 'txn:r1:1';

    // 批量模式作用于流水页签，先切过去。
    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-toolbar-item-batch')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ValueKey('txn-batch-select-$txnId')));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 笔'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-batch-flow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-batch-flow-expense')));
    await tester.pumpAndSettle();
    expect(
      session.view.txns.singleWhere((txn) => txn.id == txnId).flow,
      FlowKind.expense,
    );

    await tester.tap(find.byKey(ValueKey('txn-batch-select-$txnId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-batch-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-batch-delete-confirm')));
    await tester.pumpAndSettle();

    expect(session.view.txns.where((txn) => txn.id == txnId), isEmpty);
    expect(find.byKey(ValueKey('txn-batch-select-$txnId')), findsNothing);
    expect(find.text('已选 1 笔'), findsNothing);
  });

  testWidgets('待办入口显示未读并进入对账模式', (tester) async {
    final session = await sessionWith(reconcileOps());
    await pumpHome(tester, session);

    expect(find.byKey(const ValueKey('home-toolbar-trigger')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('home-toolbar-item-notifications')),
    );
    await tester.pumpAndSettle();

    expect(find.text('待办'), findsOneWidget);
    expect(find.text('微信账单'), findsOneWidget);

    await tester.tap(find.text('微信账单'));
    await tester.pumpAndSettle();

    expect(find.text('对账进度'), findsOneWidget);
    expect(find.text('已处理 0 / 1'), findsOneWidget);
    expect(find.text('待对账 1 / 1'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('txn-reveal-txn:raw:bill:1')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('reconcile-exit')));
    await tester.pumpAndSettle();
    expect(find.text('还有 1 条未对账'), findsOneWidget);
    await tester.tap(find.text('继续处理'));
    await tester.pumpAndSettle();
    expect(find.text('待对账 1 / 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-reveal-txn:raw:bill:1')));
    await tester.pumpAndSettle();
    expect(find.text('疑似同一笔'), findsOneWidget);
    await tester.tap(find.text('保留这一条'));
    await tester.pumpAndSettle();

    expect(find.text('对账完成'), findsOneWidget);
    expect(find.text('这批账单的 1 条待对账已全部处理。'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reconcile-progress')), findsNothing);
  });

  testWidgets('待办可单条标为已读，也可全部已读', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final session = await sessionWith(reconcileGapOps());
    await pumpHome(tester, session, uiPrefs: prefs);

    Badge badge() => tester.widget<Badge>(
      find.descendant(
        of: find.byKey(const ValueKey('home-toolbar-trigger')),
        matching: find.byType(Badge),
      ),
    );
    expect(badge().isLabelVisible, isTrue);

    await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('home-toolbar-item-notifications')),
    );
    await tester.pumpAndSettle();
    expect(find.text('全部已读'), findsOneWidget);

    const batchTodoId = 'batch:batch:wechat:digest';
    const readKey = ValueKey('reconcile-todo-read-$batchTodoId');
    await tester.tap(find.byKey(readKey));
    await tester.pumpAndSettle();
    expect(find.byKey(readKey), findsNothing);
    expect(find.text('全部已读'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('reconcile-todo-mark-all')));
    await tester.pumpAndSettle();
    expect(find.text('全部已读'), findsNothing);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(badge().isLabelVisible, isFalse);
  });

  testWidgets('对账模式长按拖动到另一条流水上合并', (tester) async {
    final session = await sessionWith(reconcileOps());
    await pumpHome(tester, session);
    await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('home-toolbar-item-notifications')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('微信账单'));
    await tester.pumpAndSettle();

    final bill = find.byKey(const ValueKey('txn-row-txn:raw:bill:1'));
    final page = find.byKey(const ValueKey('txn-row-txn:raw:page:0'));
    final start = tester.getCenter(bill);
    final end = tester.getCenter(page);
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.moveTo(Offset.lerp(start, end, 0.5)!);
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(end);
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.text('已合并为一笔'), findsOneWidget);
    expect(find.text('对账完成'), findsOneWidget);
  });

  testWidgets('对账模式拖到屏幕边缘删除，可撤销恢复', (tester) async {
    final session = await sessionWith(reconcileOps());
    await pumpHome(tester, session);
    await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('home-toolbar-item-notifications')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('微信账单'));
    await tester.pumpAndSettle();

    final bill = find.byKey(const ValueKey('txn-row-txn:raw:bill:1'));
    final start = tester.getCenter(bill);
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.moveTo(Offset(20, start.dy));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.text('已删除这条导入流水'), findsOneWidget);
    expect(find.text('对账完成'), findsOneWidget);

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-toolbar-trigger')), findsOneWidget);
  });

  testWidgets('右上角工具栏可以打开主题编辑', (tester) async {
    final session = await sessionWith(sampleOps());
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final captured = <(ThemePageKind, ThemeComponentKind?)>[];
    await pumpHome(
      tester,
      session,
      uiPrefs: prefs,
      onStartThemeEdit: (page, kind) => captured.add((page, kind)),
    );

    await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-toolbar-item-themeEdit')));
    await tester.pumpAndSettle();

    expect(captured, [(ThemePageKind.home, null)]);
    expect(find.byKey(const ValueKey('home-toolbar-trigger')), findsOneWidget);
  });

  testWidgets('托盘页签读取 navigation 覆盖', (tester) async {
    const theme = '''
{
  "schema": 2,
  "id": "nav-styled",
  "name": "导航",
  "version": 1,
  "light": {"seed": "#123E35"},
  "componentStyles": {
    "light": {
      "appBar": {"height": 64},
      "navigation": {"background": "#112233", "opacity": 0.8, "radius": 20, "height": 96, "iconSize": 26, "fontSize": 13}
    }
  }
}
''';
    final session = await sessionWith(sampleOps());
    await pumpHome(
      tester,
      session,
      theme: buildLedgerTheme(Brightness.light, parseThemeTokens(theme)),
    );

    final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(tester.getSize(find.byType(GlassTabBar)).height, 96);
    expect(bar.barHeight, 80);
    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(appBar.toolbarHeight, 64);
    expect(
      bar.settings!.glassColor.withValues(alpha: 1),
      const Color(0xFF112233),
    );
    expect(bar.barBorderRadius, bar.barHeight / 2);
    expect(bar.iconSize, 26);
    expect(find.byIcon(Icons.receipt_long_outlined), findsWidgets);
    final icon = find.byIcon(Icons.receipt_long_outlined).first;
    expect(IconTheme.of(tester.element(icon)).size, 26);
  });
  testWidgets('长按组件和空白不再进入外观编辑', (tester) async {
    final session = await sessionWith(sampleOps());
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final captured = <(ThemePageKind, ThemeComponentKind?)>[];
    await pumpHome(
      tester,
      session,
      uiPrefs: prefs,
      onStartThemeEdit: (page, kind) => captured.add((page, kind)),
    );

    // 总资产卡在账户页签；先切过去再长按组件。
    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('总资产').first);
    await tester.pump(const Duration(milliseconds: 200));
    expect(captured, isEmpty);

    await tester.tap(find.byKey(const ValueKey('tray-tab-settings')).first);
    await tester.pumpAndSettle();
    final body = tester.getRect(find.byType(TabBarView));
    await tester.longPressAt(Offset(body.left + 4, body.center.dy));
    await tester.pump(const Duration(milliseconds: 200));
    expect(captured, isEmpty);
  });

  testWidgets('背景编辑沿用就地编辑：整页显示，面板换成背景面板', (tester) async {
    final ledger = await sessionWith(sampleOps());
    final edit = ThemeEditSession(
      initial: const ThemeDraft(
        tokens: ThemeTokens(
          id: 'custom',
          name: '我的主题',
          version: 1,
          light: ThemePalette(seed: 0xFF123E35),
          dark: ThemePalette(seed: 0xFF9BD4BD),
        ),
      ),
      editingBrightness: Brightness.light,
    );
    await pumpHome(
      tester,
      ledger,
      editSession: edit,
      themeEditBackgroundOnly: true,
    );
    await tester.pump();

    expect(find.byType(ThemeEditTray), findsOneWidget);
    expect(find.byType(BackgroundEditPanel), findsOneWidget);
    expect(find.text('应用背景'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    // 页面本身仍是首页整页，不是缩小的卡片。
    expect(find.text('本月收支'), findsOneWidget);

    // 左右滑动页面换页签时，编辑目标页跟着走（编辑态底栏被冻结）。
    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expect(edit.page, ThemePageKind.transactions);

    // 收起只留工具条；取景时整个托盘让位，页面完整露出。
    edit.setChromeCollapsed(true);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('theme-edit-tray-compact')),
      findsOneWidget,
    );
    edit.setChromeHidden(true);
    await tester.pump();
    expect(find.byKey(const ValueKey('theme-edit-tray-compact')), findsNothing);
    edit.setChromeHidden(false);
    edit.setChromeCollapsed(false);
    await tester.pump();
    expect(find.byKey(const ValueKey('theme-edit-tray')), findsOneWidget);
  });

  testWidgets('背景编辑态点击页面不选中组件', (tester) async {
    final ledger = await sessionWith(sampleOps());
    final edit = ThemeEditSession(
      initial: const ThemeDraft(
        tokens: ThemeTokens(
          id: 'custom',
          name: '我的主题',
          version: 1,
          light: ThemePalette(seed: 0xFF123E35),
          dark: ThemePalette(seed: 0xFF9BD4BD),
        ),
      ),
      editingBrightness: Brightness.light,
    );
    await pumpHome(
      tester,
      ledger,
      editSession: edit,
      themeEditBackgroundOnly: true,
    );
    await tester.pump();

    await tester.tap(find.text('本月收支'), warnIfMissed: false);
    await tester.pump();
    expect(edit.selected, isNull);
  });

  testWidgets('背景面板选页会同步切换真实页签', (tester) async {
    final ledger = await sessionWith(sampleOps());
    final edit = ThemeEditSession(
      initial: const ThemeDraft(
        tokens: ThemeTokens(
          id: 'custom',
          name: '我的主题',
          version: 1,
          light: ThemePalette(seed: 0xFF123E35),
          dark: ThemePalette(seed: 0xFF9BD4BD),
        ),
      ),
      editingBrightness: Brightness.light,
    );
    await pumpHome(
      tester,
      ledger,
      editSession: edit,
      themeEditBackgroundOnly: true,
    );
    await tester.pump();

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('background-scope')),
        matching: find.text('当前页面'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('background-page-selector')),
        matching: find.text('规划'),
      ),
    );
    await tester.pumpAndSettle();

    final tabs = tester.widget<TabBarView>(find.byType(TabBarView));
    expect(tabs.controller!.index, 4);
    expect(edit.page, ThemePageKind.planning);
  });

  testWidgets('首页按返回先提示，再按一次才退出应用', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(
      calls.where((call) => call.method == 'SystemNavigator.pop'),
      isEmpty,
    );
    expect(find.text('再按一次返回键退出应用'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(
      calls.where((call) => call.method == 'SystemNavigator.pop'),
      hasLength(1),
    );
  });

  testWidgets('其他页签按返回先回到首页页签，不退出应用', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);
    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.text('总资产'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('本月收支'), findsOneWidget);
    expect(find.text('总资产'), findsNothing);
    expect(find.text('我的账户'), findsNothing);
    expect(find.text('再按一次返回键退出应用'), findsNothing);
  });

  testWidgets('编辑态按返回结束编辑而不是退出应用', (tester) async {
    final session = await sessionWith(sampleOps());
    var cancelled = false;
    final edit = ThemeEditSession(
      initial: const ThemeDraft(
        tokens: ThemeTokens(
          id: 'custom',
          name: '我的主题',
          version: 1,
          light: ThemePalette(seed: 0xFF123E35),
          dark: ThemePalette(seed: 0xFF9BD4BD),
        ),
      ),
      editingBrightness: Brightness.light,
    );
    await pumpHome(
      tester,
      session,
      editSession: edit,
      onCancelThemeEdit: () => cancelled = true,
    );
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(cancelled, isTrue);
    expect(find.text('再按一次返回键退出应用'), findsNothing);
  });

  testWidgets('未匹配收款可从行尾菜单添加流水并消掉通知', (tester) async {
    final session = await sessionWith([
      WechatTransferEvent(
        id: 'transfer-notice',
        deviceId: 'dev',
        recordedAt: t0,
        eventKind: WechatTransferEventKind.confirmed,
        direction: WechatTransferDirection.outgoing,
        amountCents: 100,
        counterparty: '方筱艳',
        occurredAt: DateTime(2026, 11, 5, 11, 59, 50),
        receivedAt: DateTime(2026, 11, 5, 12),
        sourceRawId: 'raw:confirm',
        parserVersion: 1,
      ),
    ]);
    await pumpHome(tester, session);

    await tester.tap(find.text('微信转账').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加流水'));
    await tester.pumpAndSettle();

    expect(find.text('记一笔'), findsOneWidget);
    expect(find.text('1.00'), findsOneWidget);
    final account = find.widgetWithText(TextFormField, '账户');
    await tester.ensureVisible(account);
    await tester.enterText(account, '零钱');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final handled = session.evidence.decisions
        .whereType<WechatTransferHandled>()
        .single;
    expect(handled.sourceRawIds, ['raw:confirm']);
    expect(session.view.txns.single.description, '微信转账');
    expect(session.view.txns.single.amountCents, 100);
  });
}

List<Op> reconcileGapOps() {
  return [
    for (final op in reconcileOps())
      if (op is ImportBatchRecorded)
        ImportBatchRecorded(
          id: op.id,
          deviceId: op.deviceId,
          recordedAt: op.recordedAt,
          batchId: op.batchId,
          source: op.source,
          rangeStart: DateTime(2026, 11, 4),
          rangeEnd: DateTime(2026, 11, 6),
          rows: op.rows,
          newTxns: op.newTxns,
          merged: op.merged,
          issues: op.issues,
          rejectedReason: op.rejectedReason,
          rawId: op.rawId,
          pendingRows: op.pendingRows,
        )
      else
        op,
  ];
}

List<Op> reconcileOps() {
  const pageRaw = 'raw:page';
  const billRaw = 'raw:bill';
  TxnDraft makeDraft({
    required int row,
    required DateTime at,
    required String externalId,
  }) => TxnDraft(
    accountHint: '零钱',
    occurredAt: at,
    amountCents: 1200,
    direction: Direction.outflow,
    counterparty: '便利店',
    description: '矿泉水',
    externalId: externalId,
    status: TxnStatus.ok,
    flowHint: FlowHint.none,
    rowIndex: row,
    timeExplicit: true,
    channel: 'wechat',
  );
  return [
    RawCaptured(
      id: pageRaw,
      deviceId: 'dev',
      recordedAt: t0,
      source: CaptureKind.wechatPage,
      payload: '',
      occurredAt: t0,
      meta: const {},
    ),
    Parsed(
      id: 'page-parsed',
      deviceId: 'dev',
      recordedAt: t0,
      rawId: pageRaw,
      parserVersion: 1,
      drafts: [
        makeDraft(
          row: 0,
          at: t0.add(const Duration(minutes: 2)),
          externalId: 'ORDER-1',
        ),
      ],
      issues: const [],
    ),
    RawCaptured(
      id: billRaw,
      deviceId: 'dev',
      recordedAt: t0,
      source: CaptureKind.csvWechat,
      payload: '',
      occurredAt: t0,
      meta: const {},
    ),
    Parsed(
      id: 'bill-parsed',
      deviceId: 'dev',
      recordedAt: t0,
      rawId: billRaw,
      parserVersion: 1,
      drafts: [makeDraft(row: 1, at: t0, externalId: 'TXN-1')],
      issues: const [],
    ),
    ImportBatchRecorded(
      id: 'batch-op',
      deviceId: 'dev',
      recordedAt: t0,
      batchId: 'batch:wechat:digest',
      source: CaptureKind.csvWechat,
      rangeStart: DateTime(2026, 11, 5),
      rangeEnd: DateTime(2026, 11, 5),
      rows: 1,
      newTxns: 1,
      merged: 0,
      issues: 0,
      rejectedReason: null,
      rawId: billRaw,
      pendingRows: const [1],
    ),
  ];
}
