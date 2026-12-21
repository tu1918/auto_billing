import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';

import '../support/capture_test_support.dart';

import 'package:flowledger/application/capture/capture_runner.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/account_prefs.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/smart_repayment_plans.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/application/usecases/link_paths.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/application/usecases/merge_txns.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/money.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/home_strips.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/page_shell.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_funding.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/store/account_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ui/ledger_reveal.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/background_preset_page.dart';
import 'package:flowledger/ui/widgets/theme_edit_tray.dart';
import 'package:flowledger/ui/widgets/txn_month_section.dart';
import 'package:flowledger/ui/widgets/txn_filter_panel.dart';
import 'package:flowledger/ui/widgets/txns_view.dart';
import 'package:flowledger/ui/pages/home_page.dart';
import 'package:flowledger/ui/pages/open_items_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/page_themes.dart';
import 'package:flowledger/ui/widgets/add_txn_dialog.dart';
import 'package:flowledger/ui/widgets/glass_effect.dart';
import 'package:flowledger/ui/widgets/ledger_glass_surface.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'fake_device_bridge.dart';
import 'phone_viewport.dart';
import '../support/planning_test_support.dart';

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

  @override
  TxnSource get source => TxnSource.page;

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
      recognizers: legacyRecognitionRegistry(
        notify: parseNotifyEvent,
        sms: parseSmsEvent,
        page: parsePaymentPageEvent,
        method: parsePaymentMethodEvent,
      ),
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

List<Op> captureReviewOps() => [
  ...sampleOps(),
  RawCaptured(
    id: 'raw-manual',
    deviceId: 'dev',
    recordedAt: t0,
    source: CaptureKind.alipayPage,
    payload: '支付成功 ¥12.00 收款方：便利店',
    occurredAt: t0,
    meta: const {'manual': 'true'},
  ),
  Parsed(
    id: 'parsed-manual',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'raw-manual',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '支付宝余额',
        occurredAt: t0,
        amountCents: 1200,
        direction: Direction.outflow,
        counterparty: '便利店',
        description: '支付宝页面',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 0,
      ),
    ],
    issues: const [],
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

/// 垫付结算关联到一条不存在的流水：待确认项没有可点的流水 id。
List<Op> advanceIssueOps() => [
  Parsed(
    id: 'p-adv',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r-adv',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '零钱',
        occurredAt: DateTime(2026, 11, 9, 12),
        amountCents: 10000,
        direction: Direction.outflow,
        counterparty: '某酒店',
        description: '差旅住宿',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 1,
      ),
    ],
    issues: const [],
  ),
  AccountClaimed(
    id: 'c-adv',
    deviceId: 'dev',
    recordedAt: t0,
    accountId: 'acct:零钱',
    name: '微信零钱',
    type: AccountType.wechatWallet,
    openingBalanceCents: 0,
  ),
  Borrowed(
    id: 'adv',
    deviceId: 'dev',
    recordedAt: t0,
    fromAccountId: 'acct:零钱',
    toAccountId: null,
    amountCents: 10000,
    dueAt: null,
    reason: '报销垫付',
    advanceKind: AdvanceKind.reimbursement,
    originTxnId: 'txn:r-adv:1',
    externalParty: '甲公司',
  ),
  BorrowRepaid(
    id: 'rep-adv',
    deviceId: 'dev',
    recordedAt: t0,
    borrowId: 'adv',
    amountCents: 10000,
    txnId: 'txn:missing:1',
    settledAt: t0,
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

List<Op> scrollableOps() => [
  ...sampleOps(),
  Parsed(
    id: 'scroll-fixture',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'scroll-fixture',
    parserVersion: 1,
    drafts: [
      for (var i = 0; i < 40; i++)
        TxnDraft(
          accountHint: '零钱',
          occurredAt: DateTime(2026, 11, 6, 10, i),
          amountCents: 100 + i,
          direction: Direction.outflow,
          counterparty: '滚动流水 $i',
          description: '滚动流水 $i',
          externalId: 'scroll-$i',
          status: TxnStatus.ok,
          flowHint: FlowHint.none,
          rowIndex: i + 2,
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
  double liquidStrength = defaultLiquidGlassStrength,
  bool accountTrackingEnabled = true,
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
    accountTrackingEnabled: accountTrackingEnabled,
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
  // 托盘依赖全局档位；液态强度只影响托盘材质。
  final glassNotifier = ValueNotifier(glassMode);
  final strengthNotifier = ValueNotifier(liquidStrength);
  addTearDown(glassNotifier.dispose);
  addTearDown(strengthNotifier.dispose);
  home = LiquidGlassStrengthScope(
    notifier: strengthNotifier,
    child: GlassEffectScope(notifier: glassNotifier, child: home),
  );
  await tester.pumpWidget(MaterialApp(theme: theme, home: home));
}

Future<void> _openAddTxnActions(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('add-txn-actions-menu')));
  await tester.pumpAndSettle();
}

/// 读出一枚下拉当前显示的文案。
String _selectValue(WidgetTester tester, String key) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(Text),
      ),
    )
    .map((widget) => widget.data ?? '')
    .where((data) => data.isNotEmpty)
    .join();

/// 打开一枚下拉并选中其中一项。
Future<void> _pickSelect(WidgetTester tester, String key, String label) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('筛选的三个维度都是下拉，菜单里挑一项', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-tool-filter')));
    await tester.pumpAndSettle();

    // 时间下拉展开后是一层菜单，不再把所有选项铺成排片。
    await tester.tap(find.byKey(const ValueKey('txn-filter-time')));
    await tester.pumpAndSettle();
    expect(find.text('近 90 天'), findsOneWidget);
    await tester.tap(find.text('近 90 天').last);
    await tester.pumpAndSettle();
    expect(_selectValue(tester, 'txn-filter-time'), '近 90 天');

    // 平台下拉同样展开菜单，选中后弹窗仍然开着，方便继续调其他维度。
    await tester.tap(find.byKey(const ValueKey('txn-filter-platform')));
    await tester.pumpAndSettle();
    expect(find.text('美团'), findsOneWidget);
    await tester.tap(find.text('美团').last);
    await tester.pumpAndSettle();
    expect(_selectValue(tester, 'txn-filter-platform'), '美团');
    expect(find.byKey(const ValueKey('txn-filter-panel')), findsOneWidget);

    // 类目下拉至少给“全部 / 未分类”两个选项。
    await tester.tap(find.byKey(const ValueKey('txn-filter-category')));
    await tester.pumpAndSettle();
    expect(find.text('未分类'), findsOneWidget);
    await tester.tap(find.text('未分类').last);
    await tester.pumpAndSettle();
    expect(_selectValue(tester, 'txn-filter-category'), '未分类');

    await tester.tap(find.byKey(const ValueKey('txn-filter-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('txn-filter-panel')), findsNothing);
  });

  testWidgets('时间下拉选自定义时弹出日期范围，取消后退回原条件', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-tool-filter')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('txn-filter-time')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自定义').last);
    await tester.pumpAndSettle();

    // 日期范围选择器盖在筛选弹窗上面。
    expect(find.text('选择流水时间范围'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pumpAndSettle();

    // 没选成区间，时间仍然是“全部”。
    expect(_selectValue(tester, 'txn-filter-time'), '全部');
    expect(find.byKey(const ValueKey('txn-filter-panel')), findsOneWidget);
  });

  testWidgets('规划页顶上的时间范围选择器控制整个区间', (tester) async {
    final (session, _) = await planningSession();
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '下月房租',
      amountCents: 500000,
      expectedAt: DateTime(2026, 12, 5),
    );
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-planning')));
    await tester.pumpAndSettle();
    expect(find.text('下月房租'), findsNothing);
    expect(
      find.byKey(const ValueKey('planning-range-selector')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('planning-range-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-range-nextMonth')));
    await tester.pumpAndSettle();

    // 页面顶上的药丸跟着换成次月；图里不再重复一遍月份字样。
    expect(find.text('12月1日 – 12月31日'), findsWidgets);
    expect(find.text('下月房租'), findsWidgets);
  });

  testWidgets('规划页上滑后，顶栏日历按钮接管时间范围', (tester) async {
    final (session, _) = await planningSession();
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-planning')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('planning-range-navbar')), findsNothing);

    // 上滑：页面顶上的选择器滚出屏幕后，顶栏左侧出现日历按钮。
    await tester.drag(
      find.byKey(const ValueKey('planning-summary-calendar-card')),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('planning-range-navbar')), findsOneWidget);

    // 日历按钮展开同一份范围菜单。
    await tester.tap(find.byKey(const ValueKey('planning-range-navbar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-range-nextMonth')));
    await tester.pumpAndSettle();

    // 回到顶部：页面顶上的选择器同步显示新区间。
    await tester.tap(find.byTooltip('返回顶部'));
    await tester.pumpAndSettle();
    expect(find.text('12月1日 – 12月31日'), findsWidgets);
  });

  testWidgets('规划页的日历按钮跟着滚动进度连续长出来', (tester) async {
    final (session, _) = await planningSession();
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-planning')));
    await tester.pumpAndSettle();
    // 还没滚动时顶栏没有日历按钮。
    expect(find.byKey(const ValueKey('planning-range-navbar')), findsNothing);

    // 滑一段：按钮已经在药丸里，但只亮了一半，不是硬换。
    var half = 0.0;
    for (var i = 0; i < 6 && half <= 0; i++) {
      await tester.drag(
        find.byKey(const ValueKey('planning-summary-calendar-card')),
        const Offset(0, -30),
      );
      await tester.pump();
      if (find
          .byKey(const ValueKey('planning-range-navbar'))
          .evaluate()
          .isEmpty) {
        continue;
      }
      half = tester
          .widget<Opacity>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('planning-range-navbar')),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity;
    }
    expect(half, greaterThan(0));
    expect(half, lessThan(1));

    // 同一段滚动里，页面顶上的药丸也在化掉：两处共用一条进度。
    final fade = tester.widget<Opacity>(
      find
          .descendant(
            of: find.byKey(const ValueKey('planning-range-collapse-fade')),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(fade.opacity, lessThan(1));

    // 滑到底：按钮完全亮起。
    await tester.drag(
      find.byKey(const ValueKey('planning-summary-calendar-card')),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    final full = tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('planning-range-navbar')),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;
    expect(full, 1);
  });

  testWidgets('规划页的时间范围按钮与回顶键住在同一颗药丸里', (tester) async {
    final (session, _) = await planningSession();
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-planning')));
    await tester.pumpAndSettle();

    // 页面顶上的药丸在收起过程中化掉，交接是连续的。
    await tester.drag(
      find.byKey(const ValueKey('planning-summary-calendar-card')),
      const Offset(0, -60),
    );
    await tester.pumpAndSettle();
    final fade = tester.widget<Opacity>(
      find
          .descendant(
            of: find.byKey(const ValueKey('planning-range-collapse-fade')),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(fade.opacity, lessThan(1));

    await tester.drag(
      find.byKey(const ValueKey('planning-summary-calendar-card')),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('planning-range-navbar')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-tool-scrollTop')), findsOneWidget);

    // 两颗按钮属于同一颗玻璃药丸：按压时整颗一起膨胀。
    final rangePill = find.ancestor(
      of: find.byKey(const ValueKey('planning-range-navbar')),
      matching: find.byType(GlassButtonGroup),
    );
    final scrollTopPill = find.ancestor(
      of: find.byKey(const ValueKey('page-tool-scrollTop')),
      matching: find.byType(GlassButtonGroup),
    );
    expect(rangePill, findsOneWidget);
    expect(scrollTopPill, findsOneWidget);
    expect(tester.element(rangePill), same(tester.element(scrollTopPill)));

    // 药丸里弹出的面板就是那份范围菜单，「自定义」照旧弹区间日历。
    await tester.tap(find.byKey(const ValueKey('planning-range-navbar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('planning-range-panel')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('planning-range-custom')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('自定义区间'), findsOneWidget);
  });

  testWidgets('规划页签托盘右侧按钮创建计划', (tester) async {
    final (session, _) = await planningSession();
    await PlanningUseCase(session: session).addFutureFlow(
      kind: PlanKind.expense,
      title: '房租',
      amountCents: 100000,
      expectedAt: DateTime(2026, 12, 20),
    );
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-planning')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('appbar-planning')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('appbar-planning')),
        matching: find.byKey(const ValueKey('planning-range-selector')),
      ),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('planning-add-plan')), findsNothing);
    expect(find.byKey(const ValueKey('plan-add')), findsNothing);
    expect(find.byTooltip('创建计划'), findsOneWidget);

    await tester.tap(find.byTooltip('创建计划'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plan-create-savingPlan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-editor-page')), findsOneWidget);
  });

  testWidgets('规划右上角更多操作打开智能还款计划管理', (tester) async {
    final (session, _) = await planningSession();
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-planning')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('planning-menu-smart-repayment')),
    );
    await tester.pumpAndSettle();

    expect(find.text('智能还款计划'), findsOneWidget);
    expect(find.text('还没有还款计划'), findsOneWidget);
    expect(find.byKey(const ValueKey('smart-repayment-add')), findsOneWidget);
  });

  testWidgets('账户关闭时各主视图都不露出账户入口、名称或报表', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, accountTrackingEnabled: false);

    expect(find.textContaining('账户'), findsNothing);
    expect(find.text('流水'), findsWidgets);
    expect(find.text('设置'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('账户'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('page-tool-txnSummary')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-account-pie-chart')),
      findsNothing,
    );
    expect(find.textContaining('账户'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('tray-tab-planning')).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('账户'), findsNothing);
  });

  testWidgets('账户关闭时记一笔不显示账户和资金转移', (tester) async {
    final session = await sessionWith(sampleOps());
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () => showAddTxnDialog(
              context,
              view: session.view,
              now: t0,
              accountTrackingEnabled: false,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('账户'), findsNothing);
    await _openAddTxnActions(tester);
    expect(find.text('待收'), findsOneWidget);
    expect(find.text('分期'), findsOneWidget);
    expect(find.text('周期'), findsOneWidget);
    expect(find.text('资金转移'), findsNothing);
  });

  testWidgets('首页只放本月收支与明细，总资产在账户页签，筛选在流水页签', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    expect(find.text('寄己记'), findsNothing);
    expect(find.byIcon(Icons.menu_book_rounded), findsNothing);
    expect(
      find.byKey(const ValueKey('page-tool-openSettings')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('home-toggle-amounts')), findsOneWidget);
    expect(find.text('本月收支'), findsOneWidget);
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('自动记账采集'), findsNothing);
    expect(find.text('总资产'), findsNothing);
    expect(find.byKey(const ValueKey('home-view-all')), findsOneWidget);

    // 流水页签：筛选是顶栏玻璃工具组里的一颗功能按钮，内容区不再内嵌
    // 筛选卡；点开后由液态玻璃弹窗承载时间 / 平台 / 类目三组条件。
    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    final filterButton = find.byKey(const ValueKey('page-tool-filter'));
    expect(filterButton, findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(GlassButtonGroup),
        matching: filterButton,
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('txn-filter-card')), findsNothing);
    expect(find.byType(TxnFilterPanel), findsNothing);

    await tester.tap(filterButton);
    await tester.pumpAndSettle();
    expect(find.byType(GlassPopover), findsOneWidget);
    expect(find.byKey(const ValueKey('txn-filter-panel')), findsOneWidget);
    // 时间 / 平台 / 类目各是一枚下拉，默认都是“不限”。
    expect(find.byKey(const ValueKey('txn-filter-time')), findsOneWidget);
    expect(find.byKey(const ValueKey('txn-filter-platform')), findsOneWidget);
    expect(find.byKey(const ValueKey('txn-filter-category')), findsOneWidget);
    expect(_selectValue(tester, 'txn-filter-time'), '全部');
    expect(_selectValue(tester, 'txn-filter-platform'), '全部');
    expect(_selectValue(tester, 'txn-filter-category'), '全部');
    expect(
      find.descendant(of: filterButton, matching: find.byType(Badge)),
      findsNothing,
    );

    // 选中条件后顶栏按钮出现角标；弹窗内的“清除”一次还原三个维度。
    await _pickSelect(tester, 'txn-filter-time', '上月');
    expect(
      find.descendant(of: filterButton, matching: find.byType(Badge)),
      findsOneWidget,
    );
    expect(_selectValue(tester, 'txn-filter-time'), '上月');
    await tester.tap(find.byKey(const ValueKey('txn-filter-reset')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: filterButton, matching: find.byType(Badge)),
      findsNothing,
    );
    expect(_selectValue(tester, 'txn-filter-time'), '全部');
    await tester.tap(find.byKey(const ValueKey('txn-filter-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('txn-filter-panel')), findsNothing);

    // 账户页签：总资产卡搬到这里。
    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.text('总资产'), findsOneWidget);
    // 首页保活时提示条也会出现同样的数字，所以放宽到「至少一处」。
    expect(find.text('¥ 300.00'), findsWidgets);
  });

  testWidgets('流水页顶栏提供筛选与批量，下滑收起托盘', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);
    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    final controller = tray.minimizeController!;
    expect(controller.resolvedBehavior, GlassBarMinimizeBehavior.onScrollDown);

    final control = find.byKey(const ValueKey('tray-control'));
    final expandedHeight = tester.getSize(control).height;
    controller.minimize();
    await tester.pumpAndSettle();
    final minimizedHeight = tester.getSize(control).height;
    expect(minimizedHeight, lessThan(expandedHeight));
    // 收起态玻璃条高 44pt，与顶部工具同尺寸；外层另有上下各 8pt 内距。
    expect(minimizedHeight, 60);

    controller.expand();
    await tester.pumpAndSettle();
    expect(tester.getSize(control).height, expandedHeight);
  });

  testWidgets('流水搜索在托盘上方展开，收起托盘后收进两个圆钮之间', (tester) async {
    usePhoneHeight(tester);
    final session = await sessionWith(scrollableOps());
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('搜索流水'), findsOneWidget);

    final bar = find.byKey(const ValueKey('txn-search-bar'));
    final trayControl = find.byKey(const ValueKey('tray-control'));
    final logicalWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;

    // 展开态：搜索栏从托盘上沿向上让出来，托盘仍保留在下面。
    await tester.tap(find.byTooltip('搜索流水'));
    await tester.pump();
    final trayTop = tester.getRect(trayControl).top;
    final startBottom = tester.getRect(bar).bottom;
    await tester.pump(const Duration(milliseconds: 100));
    final middleBottom = tester.getRect(bar).bottom;
    await tester.pumpAndSettle();
    final endBottom = tester.getRect(bar).bottom;
    expect(startBottom, closeTo(trayTop, 1));
    expect(middleBottom, lessThan(startBottom));
    expect(endBottom, lessThan(middleBottom));
    expect(endBottom, closeTo(trayTop - 8, 1));
    expect(trayControl, findsOneWidget);
    final expandedBar = tester.getRect(bar);
    expect(expandedBar.left, closeTo(20, 1));
    expect(expandedBar.right, closeTo(logicalWidth - 20, 1));
    expect(expandedBar.height, closeTo(50, 1));
    expect(tester.widget<GlassSearchBar>(bar).showsCancelButton, isTrue);
    expect(find.text('搜索金额、商户、说明或日期'), findsOneWidget);

    final editable = find.descendant(
      of: bar,
      matching: find.byType(EditableText),
    );
    await tester.enterText(editable, '滚动流水 33');
    await tester.pump();
    expect(find.textContaining('1 笔 · 全部平台'), findsOneWidget);
    expect(find.text('滚动流水 33'), findsWidgets);
    expect(find.text('滚动流水 34'), findsNothing);

    // 收起沿用更短的缓入，结束后查询清空，列表恢复完整结果。
    final search = tester.widget<GlassSearchBar>(bar);
    search.onCancel!();
    await tester.pump(const Duration(milliseconds: 90));
    expect(bar, findsOneWidget);
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    expect(find.textContaining('41 笔 · 全部平台'), findsOneWidget);

    // 托盘收起后再打开搜索：搜索栏收进两枚圆钮之间，不再盖住托盘。
    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    tray.minimizeController!.minimize();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索流水'));
    await tester.pump();
    final reveal = find.byKey(const ValueKey('txn-search-reveal'));
    final startWidth = tester.getSize(reveal).width;
    await tester.pump(const Duration(milliseconds: 100));
    final middleWidth = tester.getSize(reveal).width;
    await tester.pumpAndSettle();
    final endWidth = tester.getSize(reveal).width;
    expect(startWidth, lessThan(middleWidth));
    expect(middleWidth, lessThan(endWidth));

    final collapsedTray = tester.getRect(trayControl);
    final dockedBar = tester.getRect(bar);
    expect(dockedBar.height, closeTo(44, 1));
    expect(dockedBar.left, closeTo(collapsedTray.left + 20 + 44 + 8, 1));
    expect(dockedBar.right, closeTo(collapsedTray.right - 20 - 44 - 8, 1));
    expect(dockedBar.center.dy, closeTo(collapsedTray.center.dy, 1));
    expect(endWidth, closeTo(dockedBar.width, 1));
    // 右侧圆钮就是退出口，搜索栏里不再重复一颗取消钮；占位提示也跟着收短。
    expect(tester.widget<GlassSearchBar>(bar).showsCancelButton, isFalse);
    expect(find.text('搜索金额、商户、说明'), findsOneWidget);
    expect(find.byTooltip('收起搜索'), findsOneWidget);

    // 托盘重新展开：搜索栏回到托盘上方；再收起又回到圆钮之间。
    tray.minimizeController!.expand();
    await tester.pumpAndSettle();
    final reExpandedTray = tester.getRect(trayControl);
    final reExpandedBar = tester.getRect(bar);
    expect(reExpandedBar.height, closeTo(50, 1));
    expect(reExpandedBar.bottom, closeTo(reExpandedTray.top - 8, 1));
    expect(tester.widget<GlassSearchBar>(bar).showsCancelButton, isTrue);

    tray.minimizeController!.minimize();
    await tester.pumpAndSettle();
    final reCollapsedTray = tester.getRect(trayControl);
    final reCollapsedBar = tester.getRect(bar);
    expect(reCollapsedBar.height, closeTo(44, 1));
    expect(reCollapsedBar.center.dy, closeTo(reCollapsedTray.center.dy, 1));
    expect(reCollapsedBar.left, closeTo(72, 1));
  });

  testWidgets('流水搜索在键盘弹起时悬在键盘上方，键盘收起后按托盘形态归位', (tester) async {
    usePhoneHeight(tester);
    final session = await sessionWith(scrollableOps());
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索流水'));
    await tester.pumpAndSettle();

    final bar = find.byKey(const ValueKey('txn-search-bar'));
    final trayControl = find.byKey(const ValueKey('tray-control'));
    final dpr = tester.view.devicePixelRatio;
    final screenHeight = tester.view.physicalSize.height / dpr;
    final screenWidth = tester.view.physicalSize.width / dpr;
    expect(trayControl, findsOneWidget);

    // 键盘弹起：搜索栏贴着键盘上方，托盘留在键盘后面不跟着浮上来。
    tester.view.viewInsets = FakeViewPadding(bottom: 300 * dpr);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final aboveKeyboard = tester.getRect(bar);
    expect(aboveKeyboard.bottom, closeTo(screenHeight - 300 - 8, 1));
    expect(aboveKeyboard.left, closeTo(20, 1));
    expect(aboveKeyboard.right, closeTo(screenWidth - 20, 1));
    expect(aboveKeyboard.height, closeTo(50, 1));
    expect(tester.widget<GlassSearchBar>(bar).showsCancelButton, isTrue);
    expect(trayControl, findsNothing);

    // 键盘收起：回到托盘上方。
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    final backAboveTray = tester.getRect(bar);
    expect(
      backAboveTray.bottom,
      closeTo(tester.getRect(trayControl).top - 8, 1),
    );
    expect(trayControl, findsOneWidget);
  });

  testWidgets('托盘收起时键盘弹起，搜索栏仍悬在键盘上方，键盘收起后回到两个圆钮之间', (tester) async {
    usePhoneHeight(tester);
    final session = await sessionWith(scrollableOps());
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    tray.minimizeController!.minimize();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索流水'));
    await tester.pumpAndSettle();

    final bar = find.byKey(const ValueKey('txn-search-bar'));
    final trayControl = find.byKey(const ValueKey('tray-control'));
    final dpr = tester.view.devicePixelRatio;
    final screenHeight = tester.view.physicalSize.height / dpr;
    final screenWidth = tester.view.physicalSize.width / dpr;
    final dockedBar = tester.getRect(bar);
    expect(dockedBar.left, closeTo(72, 1));

    tester.view.viewInsets = FakeViewPadding(bottom: 300 * dpr);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final aboveKeyboard = tester.getRect(bar);
    expect(aboveKeyboard.bottom, closeTo(screenHeight - 300 - 8, 1));
    expect(aboveKeyboard.left, closeTo(20, 1));
    expect(aboveKeyboard.right, closeTo(screenWidth - 20, 1));
    expect(aboveKeyboard.height, closeTo(50, 1));
    expect(tester.widget<GlassSearchBar>(bar).showsCancelButton, isTrue);
    expect(trayControl, findsNothing);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    final backBetweenButtons = tester.getRect(bar);
    final collapsedTray = tester.getRect(trayControl);
    expect(backBetweenButtons.left, closeTo(72, 1));
    expect(backBetweenButtons.right, closeTo(screenWidth - 72, 1));
    expect(backBetweenButtons.center.dy, closeTo(collapsedTray.center.dy, 1));
    expect(tester.widget<GlassSearchBar>(bar).showsCancelButton, isFalse);
  });

  testWidgets('切换汇总视图时按钮位置不变，筛选条件两边共用', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();

    // 明细态从顶栏玻璃弹窗选「上月」，关闭弹窗后再记下切换按钮的位置。
    await tester.tap(find.byKey(const ValueKey('page-tool-filter')));
    await tester.pumpAndSettle();
    await _pickSelect(tester, 'txn-filter-time', '上月');
    await tester.tap(find.byKey(const ValueKey('txn-filter-done')));
    await tester.pumpAndSettle();
    final toggleBefore = tester.getCenter(
      find.byKey(const ValueKey('page-tool-txnSummary')),
    );

    await tester.tap(find.byKey(const ValueKey('page-tool-txnSummary')));
    await tester.pumpAndSettle();

    // 汇总态：同一格显示「明细」，位置不跳；弹窗里仍是上月。
    final toggleAfter = tester.getCenter(
      find.byKey(const ValueKey('page-tool-txnDetail')),
    );
    expect(toggleAfter, toggleBefore);
    await tester.tap(find.byKey(const ValueKey('page-tool-filter')));
    await tester.pumpAndSettle();
    expect(_selectValue(tester, 'txn-filter-time'), '上月');
    expect(
      find.byKey(const ValueKey('report-section-summary')),
      findsOneWidget,
    );

    // 汇总视图里改平台筛选，切回明细仍是同一份条件。
    await _pickSelect(tester, 'txn-filter-platform', '微信');
    expect(_selectValue(tester, 'txn-filter-platform'), '微信');
    expect(find.textContaining('计入 0 笔'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('txn-filter-done')));
    await tester.pumpAndSettle();

    // 明细 / 汇总的右下角都保持搜索；汇总筛选仍和时间条件共用。
    final summaryTray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(summaryTray.trailingButton!.label, '搜索流水');
    expect(find.byTooltip('搜索流水'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-tool-filter')));
    await tester.pumpAndSettle();
    expect(_selectValue(tester, 'txn-filter-time'), '上月');
    await tester.tap(find.byKey(const ValueKey('txn-filter-done')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('page-tool-txnDetail')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-tool-filter')));
    await tester.pumpAndSettle();
    expect(_selectValue(tester, 'txn-filter-platform'), '微信');
    await tester.tap(find.byKey(const ValueKey('txn-filter-done')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<GlassTabBar>(find.byType(GlassTabBar))
          .trailingButton!
          .label,
      '搜索流水',
    );
  });

  testWidgets('流水页形态记在界面偏好里，下次打开仍是汇总', (tester) async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.setTxnsViewMode(TxnViewMode.summary);
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, uiPrefs: prefs);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-section-summary')),
      findsOneWidget,
    );

    // 切回明细后偏好也跟着更新，下一次打开才会停在最后的视图。
    await tester.tap(find.byKey(const ValueKey('page-tool-txnDetail')));
    await tester.pumpAndSettle();
    expect(prefs.txnsViewMode, TxnViewMode.detail);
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

  testWidgets('主层顶栏删除图标和标题，托盘页签使用页面种子色', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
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
          ThemePageKind.planning: ThemePageTokens(lightSeed: 0xFF3568B8),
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

    expect(find.byIcon(Icons.menu_book_rounded), findsNothing);
    expect(find.text('寄己记'), findsNothing);
    expect(find.text('流水'), findsWidgets);
    expect(find.byKey(const ValueKey('tray-action')), findsOneWidget);

    // 打开时在首页页签：没有单独覆盖，用全局种子色。
    final homeSeed = seedOf(ThemePageKind.home);
    expect(selectedTabColor(const ValueKey('tray-tab-home')), homeSeed);

    // 切到流水页签后，整套种子色跟着换。
    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    final txnSeed = seedOf(ThemePageKind.transactions);
    expect(txnSeed, const Color(0xFFB3472E));
    expect(
      themes
          .themeFor(ThemePageKind.transactions, Brightness.light)
          .colorScheme
          .primary,
      isNot(txnSeed),
    );
    expect(selectedTabColor(const ValueKey('tray-tab-txns')), txnSeed);

    // 规划页签有自己的种子色。
    await tester.tap(find.byKey(const ValueKey('tray-tab-planning')).first);
    await tester.pumpAndSettle();
    final planningSeed = seedOf(ThemePageKind.planning);
    expect(planningSeed, const Color(0xFF3568B8));
    expect(planningSeed, isNot(txnSeed));
    expect(selectedTabColor(const ValueKey('tray-tab-planning')), planningSeed);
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

    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.text('净资产'), findsOneWidget);
    expect(find.text('总资产'), findsOneWidget);
    expect(find.text('总负债'), findsOneWidget);
  });

  testWidgets('顶部页签骨架使用顶部页签与浮动记一笔', (tester) async {
    final store = MemoryUiPrefsStore()..pageShell = PageShell.topTabs;
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, uiPrefs: prefs);

    expect(find.byKey(const ValueKey('shell-top-tabs')), findsOneWidget);
    expect(find.byKey(const ValueKey('tray-tab-txns')), findsNothing);
    expect(find.byIcon(Icons.menu_book_rounded), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('shell-top-tabs')),
        matching: find.text('规划'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('planning-add-plan')), findsNothing);
    expect(find.byKey(const ValueKey('plan-add')), findsNothing);
    expect(find.byKey(const ValueKey('appbar-create-plan')), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-add-budget')), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('shell-top-tabs')),
        matching: find.text('流水'),
      ),
    );
    await tester.pumpAndSettle();
    // 报表并入流水页：切到汇总形态后报表内容可见。
    await tester.tap(find.byKey(const ValueKey('page-tool-txnSummary')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-section-summary')),
      findsOneWidget,
    );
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
    expect(find.byIcon(Icons.menu_book_rounded), findsNothing);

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
    expect(find.text('净收支'), findsNothing);
    final amountToggle = find.byKey(const ValueKey('home-toggle-amounts'));
    expect(find.byTooltip('隐藏金额'), findsOneWidget);
    await tester.tap(amountToggle);
    await tester.pump();

    expect(find.text('¥ ••••••'), findsWidgets);
    expect(session.view.assetsCents, 30000);
    await tester.tap(amountToggle);
    await tester.pump();
    expect(find.text('¥ ••••••'), findsNothing);

    // 账户页的总资产卡与首页共用同一个隐藏开关。
    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.text('总资产'), findsOneWidget);
    final accountAmountToggle = find.byKey(
      const ValueKey('page-tool-toggleAmounts'),
    );
    expect(find.byTooltip('隐藏金额'), findsNothing);
    await tester.tap(accountAmountToggle);
    await tester.pump();
    expect(find.text('¥ ••••••'), findsWidgets);
    await tester.tap(accountAmountToggle);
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
    final settingsBar = find.byType(AppBar);
    expect(settingsBar, findsOneWidget);
    expect(
      find.descendant(of: settingsBar, matching: find.text('设置')),
      findsOneWidget,
    );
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

  testWidgets('常规与三个液态强度共用同一托盘结构和静态布局', (tester) async {
    final session = await sessionWith(sampleOps());

    await pumpHome(tester, session, glassMode: GlassEffectMode.regular);
    expect(find.byType(GlassTabBar), findsOneWidget);
    expect(find.byType(BottomAppBar), findsNothing);
    final regularSize = tester.getSize(find.byType(GlassTabBar));

    for (final strength in const [0.0, 0.5, 1.0]) {
      await pumpHome(
        tester,
        session,
        glassMode: GlassEffectMode.liquid,
        liquidStrength: strength,
      );
      expect(find.byType(GlassTabBar), findsOneWidget);
      expect(find.byType(BottomAppBar), findsNothing);
      expect(tester.getSize(find.byType(GlassTabBar)), regularSize);
    }
  });

  testWidgets('待入账打开时底部托盘在顶层互斥变形为两个操作按钮', (tester) async {
    final session = await sessionWith(captureReviewOps());
    await pumpHome(
      tester,
      session,
      glassMode: GlassEffectMode.liquid,
      accountTrackingEnabled: false,
    );

    final homeBar = find.byType(GlassTabBar);
    final actions = find.byKey(const ValueKey('capture-review-actions'));
    final topTools = find.byKey(const ValueKey('page-toolbar'));
    final leadingTools = find.byKey(const ValueKey('page-toolbar-leading'));
    final entry = find.byKey(const ValueKey('home-capture-review'));
    expect(homeBar, findsOneWidget);
    expect(topTools, findsOneWidget);
    expect(leadingTools, findsOneWidget);

    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pump();

    // 先在首页顶层把托盘收成液滴，再卸载底栏并推入待入账路由。
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      expect(homeBar, findsOneWidget);
      expect(actions, findsNothing);
    }
    // 路由入场时托盘已完全卸载；之后每一帧都只能有其中一种玻璃组件。
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      expect(
        homeBar.evaluate().isNotEmpty && actions.evaluate().isNotEmpty,
        isFalse,
        reason: '第 $i 帧不能出现两个玻璃组件重叠',
      );
    }
    await tester.pumpAndSettle();

    expect(homeBar, findsNothing);
    expect(actions, findsOneWidget);
    // 首页顶栏的玻璃工具也必须退出，不能隔着透明路由和顶层操作按钮重叠。
    expect(topTools, findsNothing);
    expect(leadingTools, findsNothing);
    final delete = find.byTooltip('删除');
    final confirm = find.byTooltip('入账');
    expect(delete, findsOneWidget);
    expect(confirm, findsOneWidget);
    expect(tester.getRect(delete).overlaps(tester.getRect(confirm)), isFalse);

    // 顶栏里的操作按钮仍驱动同一组卡片。
    await tester.tap(confirm);
    await tester.pump();
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      expect(
        homeBar.evaluate().isNotEmpty && actions.evaluate().isNotEmpty,
        isFalse,
        reason: '退出第 $i 帧不能出现两个玻璃组件重叠',
      );
    }
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(find.text('没有待入账流水'), findsNothing);
    expect(find.text('打开待入账'), findsNothing);
    expect(actions, findsNothing);
    expect(homeBar, findsOneWidget);
    expect(topTools, findsOneWidget);
    expect(leadingTools, findsOneWidget);
  });

  testWidgets('首页是独立圆钮，其余四项位于药丸托盘', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(tray.tabs, hasLength(5));
    expect(tray.barBorderRadius, tray.barHeight / 2);
    expect(tray.indicatorBorderRadius, tray.barBorderRadius);
    expect(tray.extraButton, isNull);
    expect(tray.trailingButton, isNotNull);
    expect(tray.selectedIndex, 0);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    final after = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(after.selectedIndex, 1);
  });

  testWidgets('顶栏操作组与底部托盘共用水平边距和控件高度', (tester) async {
    tester.view.physicalSize = const Size(390, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    final toolbar = find.byKey(const ValueKey('page-toolbar'));

    expect(tray.horizontalPadding, 20);
    expect(appBar.actionsPadding, const EdgeInsets.only(right: 20));
    // 顶栏为左侧工具预留的槽宽必须等于工具真实宽度 + 左边距，
    // 否则要么裁掉按钮，要么把标题从正中挤开。
    final leading = find.byKey(const ValueKey('page-toolbar-leading'));
    expect(appBar.leadingWidth, 20 + tester.getSize(leading).width);
    expect(tester.getSize(toolbar).height, 44);
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffold.extendBodyBehindAppBar, isTrue);
    final blur = tester.widget<LedgerGlassSurface>(
      find.byKey(const ValueKey('ledger-app-bar-blur')),
    );
    expect(blur.blurSigma, 24);
    expect(blur.opacity, 0.24);

    final rect = tester.getRect(toolbar);
    expect(rect.right, 370);
    final trayRect = tester.getRect(find.byType(GlassTabBar));
    expect(tester.view.physicalSize.height - trayRect.bottom, 3);
  });

  testWidgets('顶栏单枚工具是正圆，多枚拼成等高药丸', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await sessionWith(scrollableOps());
    await pumpHome(tester, session);

    final groups = tester
        .widgetList<GlassButtonGroup>(find.byType(GlassButtonGroup))
        .toList();
    expect(groups, isNotEmpty);
    for (final group in groups) {
      final size = tester.getSize(find.byWidget(group));
      if (size.width > size.height) {
        // 药丸：高度与单枚圆钮一致，端点是半圆。
        expect(size.width % size.height, 0);
      }
      expect(size.height, size.shortestSide);
      // 横向内距与纵向相等，槽位才是正方形，单枚工具看起来是圆而不是椭圆。
      final padding = group.itemPadding as EdgeInsets;
      expect(padding.left, padding.top);
      expect(padding.right, padding.bottom);
    }

    final single = groups.firstWhere(
      (group) => tester.getSize(find.byWidget(group)).width <= 44,
    );
    final singleSize = tester.getSize(find.byWidget(single));
    expect(singleSize, const Size(44, 44));
  });

  testWidgets('顶栏工具按压膨胀不被槽位裁切', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await sessionWith(scrollableOps());
    await pumpHome(tester, session);

    final leading = find.byKey(const ValueKey('page-toolbar-leading'));
    // 玻璃按钮点按时会向槽位外长 17pt。leading 槽若包一层窄 ClipRect，
    // 圆钮就会被切出一条直边。AppBar 自带的整条 ClipRect 不影响按钮，
    // 这里要求 leading 的所有裁切祖先都必须是整条 AppBar 的宽度。
    final clipAncestors = find.ancestor(
      of: leading,
      matching: find.byType(ClipRect),
    );
    expect(clipAncestors, findsWidgets);
    for (var i = 0; i < clipAncestors.evaluate().length; i++) {
      expect(
        tester.getSize(clipAncestors.at(i)).width,
        greaterThan(200),
        reason: '顶栏工具必须允许按压膨胀画出 leading 槽位',
      );
    }
  });

  testWidgets('左上角两个工具共用一颗玻璃药丸，按压时整体膨胀', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await sessionWith(scrollableOps());
    await pumpHome(tester, session);

    await tester.drag(
      find.byType(CustomScrollView).hitTestable().first,
      const Offset(0, -320),
    );
    await tester.pumpAndSettle();

    final leading = find.byKey(const ValueKey('page-toolbar-leading'));
    final groups = find.descendant(
      of: leading,
      matching: find.byType(GlassButtonGroup),
    );
    // 回顶与设置必须在同一颗玻璃壳里；两颗独立药丸按压时会互相压盖，
    // 无法形成 iOS 液态玻璃的自动融合。
    expect(groups, findsOneWidget);
    expect(tester.widget<GlassButtonGroup>(groups).items!.length, 2);
    expect(tester.getSize(groups), const Size(88, 44));
  });

  testWidgets('返回顶部按钮带过渡出现，标题始终居中', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await sessionWith(scrollableOps());
    await pumpHome(tester, session);

    final leading = find.byKey(const ValueKey('page-toolbar-leading'));
    // 回顶钮在展开/收起期间保持挂载，靠药丸宽度、透明度、缩放过渡出现；
    // 若改成条件插入，按钮就会是硬切。这里用中间态证明它真的在插值。
    expect(tester.getSize(leading).width, 44);

    final scrollView = find.byType(CustomScrollView).hitTestable().first;
    await tester.drag(scrollView, const Offset(0, -320));
    // 逐帧采样：宽度必须连续爬升，中间出现严格介于隐藏态与展开态之间的值，
    // 才说明按钮是过渡出现的。若是条件插入或瞬变，只会看到 44 直接跳 88。
    final ramp = <double>[];
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      ramp.add(tester.getSize(leading).width);
    }
    expect(ramp.first, greaterThanOrEqualTo(44));
    expect(ramp.last, 88);
    final between = ramp.where((w) => w > 44 && w < 88);
    expect(between.length, greaterThanOrEqualTo(2), reason: 'ramp=$ramp');
    // 渐显与缩放层存在，按钮才会淡入而不是硬出现。
    expect(
      find.descendant(of: leading, matching: find.byType(FadeTransition)),
      findsWidgets,
    );
    expect(
      find.descendant(of: leading, matching: find.byType(ScaleTransition)),
      findsWidgets,
    );

    // 回到顶部时同样要过渡收起，而不是瞬移。
    await tester.tap(find.byKey(const ValueKey('page-tool-scrollTop')));
    final shrink = <double>[];
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      shrink.add(tester.getSize(leading).width);
    }
    expect(
      shrink.where((w) => w < 88 && w > 44).length,
      greaterThanOrEqualTo(2),
      reason: 'shrink=$shrink',
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(leading).width, 44);
  });

  testWidgets('流水页滚动后回顶钮出现且标题保持居中', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await sessionWith(scrollableOps());
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    final leading = find.byKey(const ValueKey('page-toolbar-leading'));
    await tester.drag(
      find.byType(CustomScrollView).hitTestable().first,
      const Offset(0, -320),
    );
    await tester.pumpAndSettle();
    // 流水页左侧：筛选、批量与回顶钮共用一颗三格药丸。
    expect(tester.getSize(leading).width, 132);
    final appBar = tester.widget<AppBar>(find.byType(AppBar).first);
    expect(appBar.leadingWidth, 20 + 132);
    final txnTitle = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('流水'),
    );
    expect(tester.getCenter(txnTitle).dx, closeTo(195, 0.5));
  });

  testWidgets('金额显隐只有顶栏一个入口', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    expect(find.byTooltip('隐藏金额'), findsOneWidget);
    expect(find.byTooltip('显示金额'), findsNothing);
    expect(find.byKey(const ValueKey('home-toggle-amounts')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-tool-toggleAmounts')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('page-tool-toggleAmounts')),
      findsOneWidget,
    );
    expect(find.byTooltip('隐藏金额'), findsNothing);
  });

  testWidgets('根页签标题居中，页面工具分居左右', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    final title = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('首页'),
    );
    expect(tester.getCenter(title).dx, closeTo(195, 0.5));
    expect(find.byKey(const ValueKey('page-toolbar-leading')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-toolbar')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();

    final txnTitle = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('流水'),
    );
    expect(tester.getCenter(txnTitle).dx, closeTo(195, 0.5));
    expect(find.byKey(const ValueKey('page-toolbar-leading')), findsOneWidget);
  });

  testWidgets('首页左上角设置原地展开，内容配置立即反映在首页', (tester) async {
    usePhoneHeight(tester);
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, uiPrefs: prefs);

    expect(
      find.byKey(const ValueKey('page-tool-openSettings')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('home-toggle-amounts')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-budget-footer')), findsNothing);
    expect(find.textContaining('消费未设上限'), findsOneWidget);

    // 设置不换页：仍在标题为「首页」的同一页，顶部原地长出首页设置卡。
    await tester.tap(find.byKey(const ValueKey('page-tool-openSettings')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('首页')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('home-inline-settings-close')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('settings-list')), findsNothing);
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-home-calendar')),
    );
    await tester.tap(find.byKey(const ValueKey('settings-home-calendar')));
    await tester.pumpAndSettle();
    expect(prefs.homeStrips.showCalendar, isTrue);

    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-home-flow-year')),
    );
    await tester.tap(find.byKey(const ValueKey('settings-home-flow-year')));
    await tester.pumpAndSettle();
    expect(prefs.homeStrips.flowPeriod, HomeFlowPeriod.year);

    expect(
      find.byKey(const ValueKey('planning-calendar-card')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('page-tool-openSettings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-home-content')), findsNothing);
    await tester.drag(
      find.byType(CustomScrollView).hitTestable().first,
      const Offset(0, -680),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TxnMonthHeader), findsOneWidget);
  });

  testWidgets('收支卡底部展示预算进度和今日可用预算', (tester) async {
    usePhoneHeight(tester);
    final session = await sessionWith(sampleOps());
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(t0.year, t0.month, 1),
    );
    await pumpHome(tester, session);

    expect(find.byKey(const ValueKey('home-budget-footer')), findsOneWidget);
    expect(find.text('预算进度'), findsOneWidget);
    expect(find.text('今日可用'), findsOneWidget);
    expect(find.textContaining('¥ 0.00 / ¥ 2000.00'), findsOneWidget);
    expect(find.text('暂时没有预算，点击去创建'), findsNothing);
  });

  testWidgets('首页今日可用与规划页预算日均口径一致', (tester) async {
    usePhoneHeight(tester);
    final session = await sessionWith(sampleOps());
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(t0.year, t0.month, 1),
    );
    await pumpHome(tester, session);

    final envelope = session.budgetNow.envelopes.single;
    expect(envelope.dailyAvailableCents, 200000 ~/ 26);
    expect(
      find.text('¥ ${Money(envelope.dailyAvailableCents!)}'),
      findsOneWidget,
    );
  });

  testWidgets('首页预算卡片显示节奏偏离', (tester) async {
    usePhoneHeight(tester);
    final session = await sessionWith(sampleOps());
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(t0.year, t0.month, 1),
      dailyPaceCents: 5000,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 20000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(t0.year, t0.month, 2),
    );
    await pumpHome(tester, session);

    // t0 = 11 月 5 号：已过 5 天应花 250 元，实际花 200 元 → 低于节奏 ¥ 50。
    expect(find.textContaining('低于节奏'), findsOneWidget);
    expect(find.textContaining('¥ 50.00'), findsWidgets);
  });

  testWidgets('回顶按钮融入左侧工具组，首页与流水页都能回到顶部', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await sessionWith(scrollableOps());
    await pumpHome(tester, session);

    Future<ScrollController> scrollAndRevealTopButton() async {
      final scrollView = find.byType(CustomScrollView).hitTestable().first;
      final controller = tester
          .widget<CustomScrollView>(scrollView)
          .controller!;
      await tester.drag(scrollView, const Offset(0, -320));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(80));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('page-toolbar-leading')),
          matching: find.byKey(const ValueKey('page-tool-scrollTop')),
        ),
        findsOneWidget,
      );
      return controller;
    }

    final homeController = await scrollAndRevealTopButton();
    await tester.tap(find.byKey(const ValueKey('page-tool-scrollTop')));
    await tester.pumpAndSettle();
    expect(homeController.offset, 0);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    final txnController = await scrollAndRevealTopButton();
    final txnTitle = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('流水'),
    );
    expect(tester.getCenter(txnTitle).dx, closeTo(195, 0.5));
    await tester.tap(find.byKey(const ValueKey('page-tool-scrollTop')));
    await tester.pumpAndSettle();
    expect(txnController.offset, 0);
  });

  testWidgets('滚动后标题和工具栏保持固定尺寸', (tester) async {
    final session = await sessionWith(scrollableOps());
    await pumpHome(tester, session);

    final toolbar = find.byKey(const ValueKey('page-toolbar'));
    final title = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('首页'),
    );
    final titleSize = tester.getSize(title);
    final toolbarSize = tester.getSize(toolbar);

    await tester.drag(
      find.byType(CustomScrollView).hitTestable().first,
      const Offset(0, -320),
    );
    await tester.pumpAndSettle();

    expect(tester.getSize(title), titleSize);
    expect(tester.getSize(toolbar), toolbarSize);
  });

  testWidgets('液态玻璃托盘在静止状态也使用完整折射背景', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session, glassMode: GlassEffectMode.liquid);

    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(tray.quality, GlassQuality.premium);
    expect(tray.backgroundQuality, GlassQuality.premium);
  });

  testWidgets('液态玻璃强度读取主题包声明的光学参数', (tester) async {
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
      liquidStrength: 0.0,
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

  testWidgets('底栏提供首页、流水、账户、规划、设置五个页签', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);

    expect(find.byKey(const ValueKey('tray-tab-home')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-txns')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-accounts')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-planning')), findsWidgets);
    expect(find.byKey(const ValueKey('tray-tab-settings')), findsWidgets);
    // 报表不再是独立页签。
    expect(find.byKey(const ValueKey('tray-tab-reports')), findsNothing);

    // 首页圆钮只用图标；其余四个托盘页签显示文案。
    bool tabLabel(String label) => find
        .descendant(
          of: find.byKey(const ValueKey('tray-control')),
          matching: find.text(label),
        )
        .evaluate()
        .isNotEmpty;
    final tray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(tray.trailingButton!.label, '记一笔');
    expect(tabLabel('流水'), isTrue);
    expect(tabLabel('账户'), isTrue);
    expect(tabLabel('规划'), isTrue);
    expect(tabLabel('设置'), isTrue);

    // 报表并入流水页：切到汇总形态后报表内容可见。
    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-tool-txnSummary')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-section-summary')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('report-trend-line-chart')),
      findsOneWidget,
    );
    // 汇总态的右下角仍是搜索，时间条件统一收在顶栏筛选里。
    final summaryTray = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(summaryTray.trailingButton!.label, '搜索流水');
    // 汇总形态下托盘文案跟着换：图标变图表，文案也变「报表」。
    expect(tabLabel('报表'), isTrue);
    expect(tabLabel('流水'), isFalse);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tray-tab-txns')),
        matching: find.byIcon(Icons.bar_chart_outlined),
      ),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tray-tab-txns')),
        matching: find.byIcon(Icons.receipt_long_outlined),
      ),
      findsNothing,
    );
    // 切回明细后右下角仍保持搜索。
    await tester.tap(find.byKey(const ValueKey('page-tool-txnDetail')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<GlassTabBar>(find.byType(GlassTabBar))
          .trailingButton!
          .label,
      '搜索流水',
    );
    // 明细形态下托盘文案也回到「流水」。
    expect(tabLabel('流水'), isTrue);
    expect(tabLabel('报表'), isFalse);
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

  testWidgets('垫付待确认没有可点流水时带去往来页处理', (tester) async {
    final session = await sessionWith(advanceIssueOps());
    await pumpHome(tester, session);

    expect(find.text('1 项待确认'), findsOneWidget);
    await tester.tap(find.text('去处理'));
    await tester.pumpAndSettle();

    expect(find.byType(OpenItemsPage), findsOneWidget);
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
    expect(session.view.txnsOf(), hasLength(1));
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

    expect(session.view.txnsOf(), hasLength(1));
    expect(session.view.txnsOf().single.id, 'txn:r1:2');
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
    expect(session.view.txnsOf(), hasLength(2));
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

    expect(session.view.txnsOf(), hasLength(1));
    expect(find.text('地铁'), findsOneWidget);
    expect(find.text('-¥ 12.50'), findsOneWidget);
  });

  testWidgets('账户功能关闭时记一笔支出会直接进入智能还款计划', (tester) async {
    final session = await sessionWith(const []);
    await session.setAccountTrackingEnabled(false);
    await SmartRepaymentPlanUseCase(session: session)
        .configure(profileId: huabeiRepaymentPlanId, title: '花呗');
    await pumpHome(tester, session, accountTrackingEnabled: false);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    // 智能还款计划收在右上角「更多操作 → 待还」里。
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-payable')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('txn-smart-repayment-$huabeiRepaymentPlanId')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '88.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final txn = session.view.txnsOf().single;
    final occurrence = session.smartRepaymentPlans.occurrences.single;
    expect(txn.accountId, huabeiPlanAccountId);
    expect(occurrence.profileId, huabeiRepaymentPlanId);
    expect(occurrence.remainingCents, 8800);
    expect(find.textContaining('记入智能还款计划失败'), findsNothing);
  });

  testWidgets('账户功能开启时记一笔支出可直接进入负债账户', (tester) async {
    final session = await sessionWith(const []);
    await SmartRepaymentPlanUseCase(session: session)
        .configure(profileId: huabeiRepaymentPlanId, title: '花呗');
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-payable')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('txn-smart-repayment-$huabeiRepaymentPlanId')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '66.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final txn = session.view.txnsOf().single;
    expect(txn.accountKind, AccountKind.debt);
    expect(session.view.balancesCents[huabeiPlanAccountId], -6600);
    expect(session.smartRepaymentPlans.occurrences.single.remainingCents, 6600);
    expect(find.textContaining('记入智能还款计划失败'), findsNothing);
  });

  for (final trackingEnabled in [false, true]) {
    testWidgets('${trackingEnabled ? '开启' : '关闭'}账户功能时可在已有支出详情记入花呗', (
      tester,
    ) async {
      final session = await sessionWith(const []);
      if (!trackingEnabled) {
        await session.setAccountTrackingEnabled(false);
      }
      await SmartRepaymentPlanUseCase(session: session)
          .configure(profileId: huabeiRepaymentPlanId, title: '花呗');
      await AddTxnUseCase(session: session)(
        accountHint: trackingEnabled ? '零钱' : null,
        amountCents: 6600,
        flow: FlowKind.expense,
        direction: Direction.outflow,
        occurredAt: t0,
        description: '原始支出',
      );
      await pumpHome(tester, session, accountTrackingEnabled: trackingEnabled);

      await tester.tap(find.text('原始支出'));
      await tester.pumpAndSettle();
      // 智能还款计划从右上角「待还」进入，不混在账户下拉里。
      await tester.tap(find.byKey(const ValueKey('txn-actions-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('txn-mark-payable')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('txn-smart-repayment-$huabeiRepaymentPlanId')),
      );
      await tester.pumpAndSettle();

      final txn = session.view.txnsOf().single;
      expect(txn.accountId, huabeiPlanAccountId);
      expect(txn.accountKind, AccountKind.debt);
      expect(
        session.smartRepaymentPlans.occurrences.single.remainingCents,
        6600,
      );
      if (trackingEnabled) {
        expect(session.view.balancesCents[huabeiPlanAccountId], -6600);
      }
      expect(find.text('已加入花呗还款计划'), findsOneWidget);
    });
  }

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

    final txn = session.view.txnsOf().single;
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
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-receivable')));
    await tester.pumpAndSettle();

    expect(find.text('待收对象'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, '借出金额（元）'),
      '100.00',
    );

    await tester.tap(find.byKey(const ValueKey('txn-party')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '搜索或新建往来对象'), '示例公司');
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
    expect(session.view.txnsOf(), isEmpty);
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
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-receivable')));
    await tester.pumpAndSettle();

    expect(find.text('待收对象'), findsOneWidget);
    expect(find.text('借出金额（元）'), findsOneWidget);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-payable')));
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
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-transfer')));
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
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-transfer')));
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
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-transfer')));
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

  testWidgets('记一笔把待收、分期、周期统一收进右上角规划菜单', (tester) async {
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
    expect(find.text('待收'), findsNothing);
    expect(find.text('待还'), findsNothing);
    expect(find.text('分期'), findsNothing);
    expect(find.text('周期'), findsNothing);
    expect(find.text('资金转移'), findsNothing);
    expect(find.text('金额（元）'), findsOneWidget);

    await _openAddTxnActions(tester);
    expect(find.text('待收'), findsOneWidget);
    expect(find.text('待还'), findsOneWidget);
    expect(find.text('分期'), findsOneWidget);
    expect(find.text('周期'), findsOneWidget);
    expect(find.text('资金转移'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-installment')));
    await tester.pumpAndSettle();
    expect(find.text('金额（元）'), findsOneWidget);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    expect(find.text('普通收入'), findsNothing);
    await _openAddTxnActions(tester);
    expect(find.text('待还'), findsOneWidget);
    expect(find.text('分期'), findsOneWidget);
    expect(find.text('周期'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-recurring')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    expect(find.text('普通收入'), findsNothing);
    expect(find.text('待收'), findsNothing);
    expect(find.text('待还'), findsNothing);
    expect(find.text('金额（元）'), findsOneWidget);

    await _openAddTxnActions(tester);
    expect(find.text('待收'), findsNothing);
    expect(find.text('分期'), findsNothing);
    expect(find.text('周期'), findsNothing);
    expect(find.text('资金转移'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-transfer')));
    await tester.pumpAndSettle();
    expect(find.text('转移金额（元）'), findsOneWidget);

    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-transfer')));
    await tester.pumpAndSettle();
    expect(find.text('金额（元）'), findsOneWidget);
  });

  testWidgets('记一笔选择分期后保存流水并继续设置分期计划', (tester) async {
    final session = await sessionWith(twoAccountOps());
    await pumpHome(tester, session);
    final beforeIds = session.view.txnsOf().map((txn) => txn.id).toSet();

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-installment')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, '金额（元）'),
      '1200.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final created = session.view.txnsOf().singleWhere(
      (txn) => !beforeIds.contains(txn.id),
    );
    expect(find.byKey(const ValueKey('recurring-save')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('recurring-occurrences')),
      '12',
    );
    await tester.tap(find.byKey(const ValueKey('recurring-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('创建周期失败'), findsNothing);
    final rule = session.planning.rules.single;
    expect(rule.versions.single.kind, PlanKind.expense);
    expect(rule.versions.single.sourceTxnId, created.id);
    expect(rule.versions.single.endDate, isNotNull);
  });

  testWidgets('创建时可以把待收和分期组合成同一笔分期欠条', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-receivable')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '借出金额（元）'),
      '1200.00',
    );
    await tester.tap(find.byKey(const ValueKey('txn-party')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '搜索或新建往来对象'), '分期对象');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('party-create')));
    await tester.pumpAndSettle();

    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-installment')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('recurring-save')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('recurring-occurrences')),
      '12',
    );
    await tester.tap(find.byKey(const ValueKey('recurring-save')));
    await tester.pumpAndSettle();

    final borrow = session.view.borrows.single;
    final rule = session.planning.rules.single;
    expect(rule.versions.single.kind, PlanKind.receivable);
    expect(rule.versions.single.advanceId, borrow.id);
    expect(rule.versions.single.endDate, isNotNull);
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

    final txn = session.view.txnsOf().single;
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

    final txn = session.view.txnsOf().single;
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
    await _openAddTxnActions(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-transfer')));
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
      session.view.txnsOf().firstWhere((txn) => txn.id == 'txn:r1:1').flow,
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

    expect(session.view.txnsOf(), isEmpty);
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

    final out = session.view.txnsOf().firstWhere(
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

  testWidgets('账户页托盘提供添加账户并在底部提供添加入口', (tester) async {
    final session = await sessionWith(const []);
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();

    expect(find.byTooltip('添加账户'), findsOneWidget);
    expect(find.byKey(const ValueKey('accounts-add-entry')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('accounts-add-entry')));
    await tester.pumpAndSettle();
    expect(find.text('添加资金账户'), findsOneWidget);
    expect(find.text('信贷账户'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '微信零钱'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('funding-account-name')),
      '零钱通',
    );
    await tester.enterText(
      find.byKey(const ValueKey('funding-account-opening')),
      '500.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();

    expect(session.view.txnsOf(), isEmpty);
    expect(session.view.accounts, hasLength(1));
    expect(session.view.accounts.single.id, 'acct:零钱通');
    expect(session.view.accounts.single.type, AccountType.wechatWallet);
    expect(find.text('已添加资金账户「零钱通」'), findsOneWidget);
  });

  testWidgets('滑到账户页后添加账户仍可达', (tester) async {
    final session = await sessionWith(sampleOps());
    await pumpHome(tester, session);
    expect(find.byTooltip('记一笔'), findsOneWidget);

    // 首页 → 流水 → 账户，连滑两页。
    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('我的账户'), findsOneWidget);
    expect(find.byTooltip('添加账户'), findsOneWidget);
    expect(find.text('添加账户'), findsWidgets);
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
    expect(session.view.txnsOf(), isEmpty);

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

    expect(session.view.txnsOf(), hasLength(1));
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

    expect(session.view.txnsOf().single.flow, FlowKind.expense);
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

    expect(session.view.txnsOf(), isEmpty);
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

    // 去对账落在流水页签：顶栏筛选入口在、总资产卡不在。
    expect(find.byKey(const ValueKey('page-tool-filter')), findsOneWidget);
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
    await tester.tap(find.byKey(const ValueKey('page-tool-batch')));
    await tester.pumpAndSettle();

    // 进入批量态后，普通顶栏和导航托盘整体换成批量工具，不保留筛选、
    // 汇总或底部普通导航等无关入口。
    expect(find.byKey(const ValueKey('txn-batch-toolbar')), findsOneWidget);
    expect(find.byKey(const ValueKey('tray-control')), findsNothing);
    expect(find.byKey(const ValueKey('page-tool-filter')), findsNothing);
    expect(find.byKey(const ValueKey('page-tool-txnSummary')), findsNothing);
    expect(find.byKey(const ValueKey('page-tool-batchExit')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-tool-batchFlow')), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('txn-batch-select-$txnId')));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 笔'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-batch-flow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-batch-flow-expense')));
    await tester.pumpAndSettle();
    expect(
      session.view.txnsOf().singleWhere((txn) => txn.id == txnId).flow,
      FlowKind.expense,
    );

    await tester.tap(find.byKey(ValueKey('txn-batch-select-$txnId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-batch-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-batch-delete-confirm')));
    await tester.pumpAndSettle();

    expect(session.view.txnsOf().where((txn) => txn.id == txnId), isEmpty);
    expect(find.byKey(ValueKey('txn-batch-select-$txnId')), findsNothing);
    expect(find.text('已选 1 笔'), findsNothing);
  });

  testWidgets('流水批量模式可把混合收支关联到同一个计划', (tester) async {
    final dpr = tester.view.devicePixelRatio;
    tester.view.physicalSize = Size(390 * dpr, 844 * dpr);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 16, 12));
    await ClaimAccountUseCase(session: session)(
      name: '零钱',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final addTxn = AddTxnUseCase(session: session);
    await addTxn(
      accountHint: '零钱',
      amountCents: 2000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 9),
      description: '午饭',
    );
    await addTxn(
      accountHint: '零钱',
      amountCents: 3000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 15, 19),
      description: '晚饭',
    );
    await addTxn(
      accountHint: '零钱',
      amountCents: 8000,
      flow: FlowKind.income,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 12, 15, 20),
      description: '退款到账',
    );
    final plans = PlanBudgetUseCase(session: session);
    final period = PlanBudgetPeriod(
      start: DateTime(2027, 1, 1),
      end: DateTime(2027, 1, 31),
    );
    final food = await plans.create(
      CreatePlanBudget(
        title: '下月餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 10000,
        period: period,
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await plans.create(
      CreatePlanBudget(
        title: '本月收入',
        direction: PlanBudgetDirection.inflow,
        amountCents: 100000,
        period: period,
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final txnIds = session.view.txnsOf().map((txn) => txn.id).toList();
    await pumpHome(tester, session);

    await tester.tap(find.byKey(const ValueKey('tray-tab-txns')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-tool-batch')));
    await tester.pumpAndSettle();
    for (final id in txnIds) {
      await tester.tap(find.byKey(ValueKey('txn-batch-select-$id')));
    }
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('txn-batch-plan-link')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('txn-batch-plan-link-node:${food.id}')),
      findsOneWidget,
    );
    expect(find.text('关联 3 笔'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-batch-plan-link-confirm')));
    await tester.pumpAndSettle();

    expect(session.planFunding.settlements, hasLength(3));
    expect(
      session.planFunding.settlements.every((item) => item.nodeId == food.id),
      isTrue,
    );
    expect(
      session.planFunding.settlements
          .where((item) => item.kind == PlanSettlementKind.incomeReceived)
          .map((item) => item.amountCents),
      [8000],
    );
    expect(
      session.planFunding.settlements
          .where((item) => item.kind == PlanSettlementKind.expensePaid)
          .fold<int>(0, (sum, item) => sum + item.amountCents),
      5000,
    );
    expect(find.text('已关联 3 笔流水'), findsOneWidget);
    expect(find.text('已选 0 笔'), findsOneWidget);
  });

  testWidgets('待办入口显示未读并进入对账模式', (tester) async {
    final session = await sessionWith(reconcileOps());
    await pumpHome(tester, session);

    expect(
      find.byKey(const ValueKey('page-tool-notifications')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('page-tool-notifications')));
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
        of: find.byKey(const ValueKey('page-tool-notifications')),
        matching: find.byType(Badge),
      ),
    );
    expect(badge().isLabelVisible, isTrue);

    await tester.tap(find.byKey(const ValueKey('page-tool-notifications')));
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
    expect(
      find
          .descendant(
            of: find.byKey(const ValueKey('page-tool-notifications')),
            matching: find.byType(Badge),
          )
          .evaluate()
          .isEmpty,
      isTrue,
    );
  });

  testWidgets('对账模式长按拖动到另一条流水上合并', (tester) async {
    final session = await sessionWith(reconcileOps());
    await pumpHome(tester, session);
    await tester.tap(find.byKey(const ValueKey('page-tool-notifications')));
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

    expect(find.text('已合并'), findsOneWidget);
    expect(find.byKey(const ValueKey('ledger-undo-progress')), findsOneWidget);
    expect(find.text('对账完成'), findsOneWidget);
  });

  testWidgets('对账模式拖到屏幕边缘删除，可撤销恢复', (tester) async {
    final session = await sessionWith(reconcileOps());
    await pumpHome(tester, session);
    await tester.tap(find.byKey(const ValueKey('page-tool-notifications')));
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
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('已删除流水'), findsOneWidget);
    expect(find.byKey(const ValueKey('ledger-undo-progress')), findsOneWidget);
    expect(
      tester.widget<SnackBar>(find.byType(SnackBar)).duration,
      const Duration(seconds: 6),
    );
    expect(find.text('对账完成'), findsOneWidget);

    await tester.tap(find.text('完成'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-tool-trigger')), findsOneWidget);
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

    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-tool-item-themeEdit')));
    await tester.pumpAndSettle();

    expect(captured, [(ThemePageKind.home, null)]);
    expect(find.byKey(const ValueKey('page-tool-trigger')), findsOneWidget);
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

    expect(find.byType(ThemeEditTray), findsNothing);
    expect(find.byType(BackgroundPresetPage), findsOneWidget);
    expect(find.text('背景预设'), findsOneWidget);
    // 页面本身仍是首页整页，不是缩小的卡片。
    expect(find.text('本月收支'), findsOneWidget);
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

    await tester.tap(find.byKey(const ValueKey('background-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('规划').last);
    await tester.pumpAndSettle();

    final tabs = tester.widget<TabBarView>(find.byType(TabBarView));
    expect(tabs.controller!.index, 3);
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
    expect(session.view.txnsOf().single.description, '微信转账');
    expect(session.view.txnsOf().single.amountCents, 100);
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
