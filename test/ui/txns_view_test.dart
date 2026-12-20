import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';
import 'package:flowledger/ui/ledger_reveal.dart';
import 'package:flowledger/ui/widgets/source_badge.dart';
import 'package:flowledger/ui/widgets/txn_day_section.dart';
import 'package:flowledger/ui/widgets/txn_edit_sheets.dart';
import 'package:flowledger/ui/widgets/txns_view.dart';

import 'phone_viewport.dart';

final now = DateTime(2026, 11, 8, 12);

TxnDraft draft({
  required DateTime at,
  required int amount,
  required Direction direction,
  required String account,
  required int row,
  String counterparty = '',
  String description = '',
  String? externalId,
  PaymentLayer layer = PaymentLayer.leg,
}) => TxnDraft(
  accountHint: account,
  occurredAt: at,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: externalId,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: row,
  layer: layer,
);

LedgerView sampleView() => derive(
  fold([
    Parsed(
      id: 'p1',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'r1',
      parserVersion: 1,
      drafts: [
        draft(
          at: DateTime(2026, 11, 6, 9),
          amount: 20000,
          direction: Direction.inflow,
          account: '零钱',
          row: 1,
          counterparty: '张三',
          description: '转账',
        ),
        draft(
          at: DateTime(2026, 11, 5, 12),
          amount: 1200,
          direction: Direction.outflow,
          account: '零钱',
          row: 2,
          counterparty: '便利店',
          description: '矿泉水',
        ),
        draft(
          at: DateTime(2026, 11, 5, 13, 20),
          amount: 8850,
          direction: Direction.outflow,
          account: '招商银行储蓄卡(1234)',
          row: 3,
          counterparty: '超市',
          description: '水果',
        ),
        draft(
          at: DateTime(2026, 10, 1, 10),
          amount: 1000,
          direction: Direction.outflow,
          account: '零钱',
          row: 4,
          counterparty: '旧账单',
          description: '测试',
        ),
      ],
      issues: const [],
    ),
  ]),
);

/// 同一天里各有一条微信与支付宝流水，用来验证平台标记与筛选。
LedgerView platformView() => derive(
  fold([
    RawCaptured(
      id: 'rw',
      deviceId: 'dev',
      recordedAt: now,
      source: CaptureKind.csvWechat,
      payload: '',
      occurredAt: null,
      meta: const {},
    ),
    Parsed(
      id: 'pw',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'rw',
      parserVersion: 1,
      drafts: [
        draft(
          at: DateTime(2026, 11, 6, 9),
          amount: 20000,
          direction: Direction.inflow,
          account: '零钱',
          row: 1,
          counterparty: '张三',
        ),
      ],
      issues: const [],
    ),
    RawCaptured(
      id: 'ra',
      deviceId: 'dev',
      recordedAt: now,
      source: CaptureKind.csvAlipay,
      payload: '',
      occurredAt: null,
      meta: const {},
    ),
    Parsed(
      id: 'pa',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'ra',
      parserVersion: 1,
      drafts: [
        draft(
          at: DateTime(2026, 11, 6, 10),
          amount: 500,
          direction: Direction.outflow,
          account: '支付宝余额',
          row: 1,
          counterparty: '便利店',
        ),
      ],
      issues: const [],
    ),
  ]),
);

LedgerView unresolvedAmountView() => derive(
  fold([
    Parsed(
      id: 'p-ambiguous',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'raw-ambiguous',
      parserVersion: 19,
      drafts: [
        TxnDraft(
          accountHint: '工商银行储蓄卡(5590)',
          occurredAt: DateTime(2026, 11, 6, 8, 23, 54),
          amountCents: 0,
          amountCandidatesCents: const [180, 200],
          direction: Direction.outflow,
          counterparty: '南京交通一卡通有限公司',
          description: '支付宝页面',
          externalId: null,
          status: TxnStatus.ok,
          flowHint: FlowHint.none,
          rowIndex: 0,
        ),
      ],
      issues: const [],
    ),
  ]),
);

/// 同额同账户的两条流水：自动规则判为「疑似同一笔」。
LedgerView mergeCandidateView() => derive(
  fold([
    Parsed(
      id: 'p1',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'r1',
      parserVersion: 1,
      drafts: [
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 1200,
          direction: Direction.outflow,
          account: '零钱',
          row: 1,
          counterparty: '便利店',
          description: '午饭',
        ),
        draft(
          at: DateTime(2026, 11, 9, 10, 1),
          amount: 1200,
          direction: Direction.outflow,
          account: '零钱',
          row: 2,
          counterparty: '便利店',
          description: '午饭',
        ),
      ],
      issues: const [],
    ),
  ]),
);

/// 一笔资金转移的两侧：派生层应把两条腿配成一组。
LedgerView transferGroupView() => derive(
  fold([
    Parsed(
      id: 'p1',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'r1',
      parserVersion: 1,
      drafts: [
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 5000,
          direction: Direction.outflow,
          account: '零钱',
          row: 1,
          counterparty: '支付宝余额',
          description: '转出到余额',
        ),
        draft(
          at: DateTime(2026, 11, 9, 10, 0, 20),
          amount: 5000,
          direction: Direction.inflow,
          account: '支付宝余额',
          row: 2,
          counterparty: '零钱',
          description: '转入',
        ),
      ],
      issues: const [],
    ),
  ]),
);

LedgerView chainedTransferView() => derive(
  fold([
    Parsed(
      id: 'p1',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'r1',
      parserVersion: 2,
      drafts: [
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 20000,
          direction: Direction.inflow,
          account: '账户余额',
          row: 1,
          counterparty: '支付宝小荷包(生活费)',
          description: '支付宝小荷包-转出',
          externalId: 'T1',
        ),
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 20000,
          direction: Direction.outflow,
          account: '账户余额',
          row: 2,
          counterparty: '支付宝小荷包(小猫基金)',
          description: '支付宝小荷包-转入',
          externalId: 'T2',
        ),
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 20000,
          direction: Direction.outflow,
          account: '支付宝小荷包(生活费)',
          row: 3,
          description: '转出',
          externalId: 'T1',
        ),
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 20000,
          direction: Direction.inflow,
          account: '支付宝小荷包(小猫基金)',
          row: 4,
          description: '转入',
          externalId: 'T2',
        ),
      ],
      issues: const [],
    ),
  ]),
);

/// 两笔等额订单抢一条支付：派生层不替用户选，产出路径候选。
LedgerView pathCandidateView() => derive(
  fold([
    Parsed(
      id: 'p1',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'r1',
      parserVersion: 1,
      drafts: [
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 3000,
          direction: Direction.outflow,
          account: '美团',
          row: 1,
          counterparty: '美团外卖',
          layer: PaymentLayer.order,
        ),
        draft(
          at: DateTime(2026, 11, 9, 10, 1),
          amount: 3000,
          direction: Direction.outflow,
          account: '京东',
          row: 2,
          counterparty: '京东商城',
          layer: PaymentLayer.order,
        ),
        draft(
          at: DateTime(2026, 11, 9, 10, 2),
          amount: 3000,
          direction: Direction.outflow,
          account: '支付宝余额',
          row: 3,
          counterparty: '支付宝',
          layer: PaymentLayer.payment,
        ),
      ],
      issues: const [],
    ),
  ]),
);

/// 18 个月里每月一笔，用来验证「滚到目标日」确实发生了滚动。
LedgerView revealView() {
  final drafts = <TxnDraft>[];
  for (var i = 0; i < 18; i++) {
    final month = DateTime(2025, 6 + i);
    drafts.add(
      draft(
        at: DateTime(month.year, month.month, 15, 10),
        amount: 1000 + i,
        direction: Direction.outflow,
        account: '零钱',
        row: i + 1,
        counterparty: '商户${i + 1}',
      ),
    );
  }
  return derive(
    fold([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: now,
        rawId: 'r1',
        parserVersion: 1,
        drafts: drafts,
        issues: const [],
      ),
    ]),
  );
}

Future<TxnFilterController> pumpTxns(
  WidgetTester tester,
  LedgerView view, {
  void Function(Txn txn)? onTxnTap,
  void Function(Txn txn, FlowKind flow)? onSetFlow,
  void Function(List<Txn> candidates)? onMergeTap,
  void Function(List<List<String>> candidatePaths)? onPathTap,
  TxnRowActions? rowActions,
  VoidCallback? onAddTxn,
  VoidCallback? onImport,
  LedgerReveal? reveal,
  VoidCallback? onRevealDismiss,
  StatsBasis basis = StatsBasis.economic,
  TxnFilterController? filterController,
}) async {
  final controller = filterController ?? TxnFilterController();
  usePhoneHeight(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TxnsView(
          view: view,
          now: now,
          basis: basis,
          filterController: controller,
          onTxnTap: onTxnTap,
          onSetFlow: onSetFlow,
          onMergeTap: onMergeTap,
          onPathTap: onPathTap,
          rowActions: rowActions,
          onAddTxn: onAddTxn,
          onImport: onImport,
          reveal: reveal,
          onRevealDismiss: onRevealDismiss,
        ),
      ),
    ),
  );
  return controller;
}

Txn txnWithSources({
  required String id,
  required Set<TxnSource> sources,
  int amount = 1200,
  String account = '零钱',
  String counterparty = '便利店',
  String description = '矿泉水',
  FlowKind flow = FlowKind.expense,
}) => Txn(
  id: id,
  accountId: 'acct:$account',
  occurredAt: DateTime(2026, 11, 9, 12),
  amountCents: amount,
  direction: Direction.outflow,
  counterparty: counterparty,
  description: description,
  externalId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: sources,
  groupId: null,
  rawId: 'r$id',
  rowIndex: 0,
);

Future<void> pumpDaySection(WidgetTester tester, List<Txn> txns) async {
  await pumpDaySectionWith(tester, txns, rowActions: null);
}

Future<void> pumpDaySectionWith(
  WidgetTester tester,
  List<Txn> txns, {
  TxnRowActions? rowActions,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TxnDaySection(
          day: DateTime(2026, 11, 9),
          txns: txns,
          accountNames: const {'acct:零钱': '零钱'},
          rowActions: rowActions,
        ),
      ),
    ),
  );
}

/// 行内直接操作的桩：默认什么都不做，只有传入的回调会被记录。
TxnRowActions rowActionsFor({
  void Function(Txn txn)? classify,
  void Function(Txn txn)? editAmount,
  void Function(Txn txn)? markAdvance,
  void Function(Txn txn, TransferGroup? group)? recurring,
  void Function(Txn txn, TransferGroup? group)? delete,
  RecurringRule? Function(Txn txn)? recurringRuleOf,
}) => TxnRowActions(
  classify: (txn) async => classify?.call(txn),
  editAmount: (txn) async => editAmount?.call(txn),
  markAdvance: (txn) async => markAdvance?.call(txn),
  recurring: (txn, group) async => recurring?.call(txn, group),
  delete: (txn, group) async => delete?.call(txn, group),
  recurringRuleOf: recurringRuleOf ?? (_) => null,
);

void main() {
  testWidgets('待选金额只进入待入账卡片，不在普通流水里显示成 0 元', (tester) async {
    final view = unresolvedAmountView();
    expect(view.txnsOf().single.needsAmountChoice, isTrue);

    await pumpTxns(tester, view);

    expect(find.textContaining('南京交通一卡通有限公司'), findsNothing);
    expect(find.textContaining('-¥ 0.00'), findsNothing);
  });

  testWidgets('按日倒序、组内按时间倒序，日头显示当日收支', (tester) async {
    await pumpTxns(tester, sampleView());

    expect(find.text('周五'), findsOneWidget);
    expect(find.text('周四'), findsNWidgets(2));
    // 左上角筛选概览与当天日头都会显示合计，同文案可能出现多次。
    expect(find.text('收入 ¥ 200.00'), findsWidgets);
    expect(find.text('支出 ¥ 100.50'), findsOneWidget);
    expect(find.text('支出 ¥ 10.00'), findsOneWidget);

    final day6 = tester
        .getTopLeft(find.byKey(const ValueKey('txn-day-header-2026-11-6')))
        .dy;
    final day5 = tester
        .getTopLeft(find.byKey(const ValueKey('txn-day-header-2026-11-5')))
        .dy;
    final day1 = tester
        .getTopLeft(find.byKey(const ValueKey('txn-day-header-2026-10-1')))
        .dy;
    expect(day6, lessThan(day5));
    expect(day5, lessThan(day1));

    final shop = tester.getTopLeft(find.text('超市')).dy;
    final store = tester.getTopLeft(find.text('便利店')).dy;
    expect(shop, lessThan(store));
  });

  testWidgets('月份页签显示当月收支，并可整体折叠', (tester) async {
    await pumpTxns(tester, sampleView());

    expect(find.text('2026'), findsNWidgets(2));
    expect(find.text('2 天 · 3 笔'), findsOneWidget);
    expect(find.text('1 天 · 1 笔'), findsOneWidget);
    expect(find.text('收 ¥ 200.00'), findsOneWidget);
    expect(find.text('支 ¥ 100.50'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-month-header-2026-11')));
    await tester.pumpAndSettle();

    expect(find.text('超市'), findsNothing);
    expect(find.text('便利店'), findsNothing);
    expect(find.text('2 天 · 3 笔'), findsOneWidget);
    expect(find.text('旧账单'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-month-header-2026-11')));
    await tester.pumpAndSettle();

    expect(find.text('超市'), findsOneWidget);
  });

  testWidgets('点击日期可以折叠和展开当天流水', (tester) async {
    await pumpTxns(tester, sampleView());

    expect(find.text('超市'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('txn-day-header-2026-11-5')));
    await tester.pumpAndSettle();
    expect(find.text('超市'), findsNothing);
    expect(find.text('便利店'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('txn-day-header-2026-11-5')));
    await tester.pumpAndSettle();
    expect(find.text('超市'), findsOneWidget);
  });

  testWidgets('按时间筛选：上月只保留上月流水，本月排除旧流水', (tester) async {
    final filter = await pumpTxns(tester, sampleView());

    filter.setPreset(TxnRangePreset.lastMonth);
    await tester.pumpAndSettle();
    expect(find.text('旧账单'), findsOneWidget);
    expect(find.text('超市'), findsNothing);
    expect(find.text('1 笔 · 全部平台 · 全部类目'), findsOneWidget);
    expect(find.text('2026-10-01 至 2026-10-31'), findsOneWidget);

    filter.setPreset(TxnRangePreset.thisMonth);
    await tester.pumpAndSettle();
    expect(find.text('旧账单'), findsNothing);
    expect(find.text('超市'), findsOneWidget);
    expect(find.text('3 笔 · 全部平台 · 全部类目'), findsOneWidget);
    expect(find.text('2026-11-01 至 2026-11-30'), findsOneWidget);
  });

  testWidgets('微信与支付宝流水分别标记，并可按平台筛选', (tester) async {
    final filter = await pumpTxns(tester, platformView());

    final wechatRow = find.ancestor(
      of: find.text('张三'),
      matching: find.byType(ListTile),
    );
    final alipayRow = find.ancestor(
      of: find.text('便利店'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: wechatRow, matching: find.text('微信')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: alipayRow, matching: find.text('支付宝')),
      findsOneWidget,
    );

    filter.setPlatform(TxnPlatform.wechat);
    await tester.pumpAndSettle();
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('便利店'), findsNothing);
    expect(find.text('1 笔 · 微信 · 全部类目'), findsOneWidget);
    expect(find.text('全部时间'), findsOneWidget);

    filter.setPlatform(TxnPlatform.alipay);
    await tester.pumpAndSettle();
    expect(find.text('张三'), findsNothing);
    expect(find.text('便利店'), findsOneWidget);
    expect(find.text('1 笔 · 支付宝 · 全部类目'), findsOneWidget);
    expect(find.text('全部时间'), findsOneWidget);

    filter.setPlatform(null);
    await tester.pumpAndSettle();
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('便利店'), findsOneWidget);
  });

  testWidgets('筛选结果为空时给出去全部流水的入口', (tester) async {
    final view = derive(
      fold([
        Parsed(
          id: 'p1',
          deviceId: 'dev',
          recordedAt: now,
          rawId: 'r1',
          parserVersion: 1,
          drafts: [
            draft(
              at: DateTime(2026, 11, 6, 9),
              amount: 20000,
              direction: Direction.inflow,
              account: '零钱',
              row: 1,
              counterparty: '张三',
            ),
          ],
          issues: const [],
        ),
      ]),
    );

    final filter = await pumpTxns(tester, view);

    filter.setPreset(TxnRangePreset.lastMonth);
    await tester.pumpAndSettle();
    expect(find.text('没有符合条件的流水'), findsOneWidget);

    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.text('张三'), findsOneWidget);
  });

  testWidgets('空账本提供导入和记一笔入口', (tester) async {
    var imports = 0;
    var additions = 0;
    await pumpTxns(
      tester,
      LedgerView.empty(),
      onImport: () => imports++,
      onAddTxn: () => additions++,
    );

    expect(find.text('还没有流水'), findsOneWidget);
    expect(find.text('先在首页导入微信、支付宝、京东或美团账单。'), findsOneWidget);
    await tester.tap(find.text('导入账单'));
    await tester.tap(find.text('手动记一笔'));
    expect(imports, 1);
    expect(additions, 1);
  });

  testWidgets('V-10 多来源流水显示支付页面记账', (tester) async {
    await pumpDaySection(tester, [
      txnWithSources(id: 't1', sources: {TxnSource.notify, TxnSource.page}),
    ]);

    expect(find.textContaining('支付页面记账'), findsWidgets);
    expect(find.textContaining('通知自动记账'), findsOneWidget);
    expect(find.textContaining('支付页面记账+通知自动记账'), findsOneWidget);
  });

  testWidgets('V-11 只有通知时显示通知自动记账', (tester) async {
    await pumpDaySection(tester, [
      txnWithSources(id: 't1', sources: {TxnSource.notify}),
    ]);

    expect(find.textContaining('通知自动记账'), findsOneWidget);
    expect(find.textContaining('支付页面记账'), findsNothing);
  });

  testWidgets('V-12 超过三个来源才折叠多余标签', (tester) async {
    await pumpDaySection(tester, [
      txnWithSources(
        id: 't1',
        sources: {
          TxnSource.manual,
          TxnSource.csv,
          TxnSource.page,
          TxnSource.notify,
        },
      ),
    ]);

    expect(find.textContaining('手动记账+账单导入+支付页面记账+1'), findsOneWidget);
    expect(find.textContaining('通知自动记账'), findsNothing);
  });

  testWidgets('V-14 折叠的来源只写在副标题里，不再挂长按提示', (tester) async {
    await pumpDaySection(tester, [
      txnWithSources(
        id: 't1',
        sources: {
          TxnSource.manual,
          TxnSource.csv,
          TxnSource.page,
          TxnSource.notify,
        },
      ),
    ]);

    expect(find.textContaining('手动记账+账单导入+支付页面记账+1'), findsOneWidget);
    // 副标题挂 Tooltip 后，移动端长按会弹出「手动记账」之类的来源提示，
    // 并吃掉整行的长按操作。完整来源在详情页里看。
    expect(
      find.descendant(
        of: find.byType(ListTile),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
    );
  });

  testWidgets('长按副标题的时间、账户文字也能打开行操作单', (tester) async {
    Txn? deleted;
    await pumpDaySectionWith(tester, [
      txnWithSources(id: 't1', sources: const {TxnSource.manual}),
    ], rowActions: rowActionsFor(delete: (txn, _) => deleted = txn));

    await tester.longPress(find.textContaining('12:00'));
    await tester.pumpAndSettle();

    expect(find.text('删除'), findsOneWidget);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(deleted?.id, 't1');
  });

  test('V-13 来源文案', () {
    expect(sourceLabel(TxnSource.page), '支付页面记账');
    expect(sourceLabel(TxnSource.notify), '通知自动记账');
    expect(sourceLabel(TxnSource.sms), '短信自动记账');
    expect(sourceLabel(TxnSource.csv), '账单导入');
    expect(sourceLabel(TxnSource.pouch), '小荷包导入');
    expect(sourceLabel(TxnSource.marketplace), '平台订单');
    expect(sourceLabel(TxnSource.manual), '手动记账');
  });

  testWidgets('点主 icon 直接打开修改类型', (tester) async {
    Txn? picked;
    await pumpDaySectionWith(tester, [
      txnWithSources(id: 't1', sources: const {TxnSource.manual}),
    ], rowActions: rowActionsFor(classify: (txn) => picked = txn));

    await tester.tap(find.byKey(const ValueKey('txn-tap-icon-t1')));
    await tester.pumpAndSettle();

    expect(picked?.id, 't1');
  });

  testWidgets('点金额直接修改金额', (tester) async {
    Txn? picked;
    await pumpDaySectionWith(tester, [
      txnWithSources(id: 't1', sources: const {TxnSource.manual}),
    ], rowActions: rowActionsFor(editAmount: (txn) => picked = txn));

    await tester.tap(find.byKey(const ValueKey('txn-tap-amount-t1')));
    await tester.pumpAndSettle();

    expect(picked?.id, 't1');
  });

  testWidgets('长按流水弹出待收、周期事件与删除', (tester) async {
    Txn? deleted;
    await pumpDaySectionWith(tester, [
      txnWithSources(id: 't1', sources: const {TxnSource.manual}),
    ], rowActions: rowActionsFor(delete: (txn, _) => deleted = txn));

    await tester.longPress(find.byKey(const ValueKey('txn-row-t1')));
    await tester.pumpAndSettle();

    expect(find.text('待收'), findsOneWidget);
    expect(find.text('周期事件'), findsOneWidget);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(deleted?.id, 't1');
  });

  testWidgets('已标记垫付与周期事件的流水在主 icon 下显示副 icon', (tester) async {
    final txn = txnWithSources(
      id: 't1',
      sources: const {TxnSource.manual},
    ).copyWith(advanceId: 'advance:t1');
    await pumpDaySectionWith(
      tester,
      [txn],
      rowActions: rowActionsFor(
        recurringRuleOf: (item) => item.id == 't1'
            ? RecurringRule(
                id: 'rule:t1',
                anchorDate: DateTime(2026, 11, 1),
                versions: [
                  RecurringRuleVersion(
                    effectiveFrom: DateTime(2026, 11, 1),
                    kind: PlanKind.expense,
                    title: '午饭',
                    amount: AmountPolicy.fixed(1200),
                    recurrence: const RecurrenceSpec(
                      interval: 1,
                      unit: RecurrenceUnit.month,
                    ),
                    timingCertainty: TimingCertainty.fixed,
                    commitment: CommitmentKind.committed,
                    sourceTxnId: 't1',
                  ),
                ],
              )
            : null,
      ),
    );

    expect(find.byKey(const ValueKey('txn-badge-advance-t1')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('txn-badge-recurring-t1')),
      findsOneWidget,
    );
  });

  testWidgets('归属于负债账户的消费支出在列表主图标下显示负债徽标', (tester) async {
    final txn = txnWithSources(
      id: 'huabei',
      sources: const {TxnSource.manual},
    ).copyWith(accountId: huabeiPlanAccountId, accountKind: AccountKind.debt);

    await pumpDaySection(tester, [txn]);

    expect(find.byKey(const ValueKey('txn-badge-debt-huabei')), findsOneWidget);
    expect(find.byTooltip('计入负债'), findsOneWidget);
  });

  testWidgets('不计入用中性金额并显式标注', (tester) async {
    await pumpDaySection(tester, [
      txnWithSources(
        id: 't1',
        sources: {TxnSource.manual},
        flow: FlowKind.excluded,
      ),
    ]);

    expect(find.textContaining('不计入'), findsOneWidget);
    expect(find.text('¥ 12.00'), findsOneWidget);
    expect(find.text('-¥ 12.00'), findsNothing);
  });

  testWidgets('疑似同一笔 chip 把整组候选交给调用方', (tester) async {
    List<String>? ids;
    await pumpTxns(
      tester,
      mergeCandidateView(),
      onMergeTap: (candidates) => ids = [for (final txn in candidates) txn.id],
    );

    expect(find.text('疑似同一笔'), findsNWidgets(2));
    await tester.tap(find.widgetWithText(ActionChip, '疑似同一笔').first);
    await tester.pumpAndSettle();

    expect(ids, hasLength(2));
  });

  testWidgets('路径待确认 chip 把候选路径交给调用方', (tester) async {
    List<List<String>>? paths;
    await pumpTxns(
      tester,
      pathCandidateView(),
      onPathTap: (candidatePaths) => paths = candidatePaths,
    );

    expect(find.text('路径待确认'), findsWidgets);
    await tester.tap(find.widgetWithText(ActionChip, '路径待确认').first);
    await tester.pumpAndSettle();

    expect(paths, hasLength(2));
    expect(paths!.map((path) => path.first).toSet(), {'txn:r1:1', 'txn:r1:2'});
  });

  testWidgets('点击流水行把整笔交给详情回调', (tester) async {
    Txn? picked;
    await pumpTxns(tester, sampleView(), onTxnTap: (txn) => picked = txn);

    await tester.tap(find.text('便利店'));
    await tester.pumpAndSettle();

    expect(picked, isNotNull);
    expect(picked!.counterparty, '便利店');
    expect(picked!.amountCents, 1200);
  });

  testWidgets('点候选 chip 不会同时触发行点击', (tester) async {
    var detailTaps = 0;
    var mergeTaps = 0;
    await pumpTxns(
      tester,
      mergeCandidateView(),
      onTxnTap: (_) => detailTaps++,
      onMergeTap: (_) => mergeTaps++,
    );

    await tester.tap(find.widgetWithText(ActionChip, '疑似同一笔').first);
    await tester.pumpAndSettle();

    expect(mergeTaps, 1);
    expect(detailTaps, 0);
  });

  testWidgets('转账的两条腿折叠成一组，计数按一组算', (tester) async {
    final view = transferGroupView();
    expect(view.groups, hasLength(1));

    await pumpTxns(tester, view);

    expect(find.text('零钱 → 支付宝余额'), findsOneWidget);
    expect(find.text('资金转移'), findsOneWidget);
    expect(find.text('1 笔 · 全部平台 · 全部类目'), findsOneWidget);
    expect(find.text('全部时间'), findsOneWidget);
    expect(find.text('转出到余额'), findsNothing);
    expect(find.text('转入'), findsNothing);
  });

  testWidgets('点转账组打开转出侧详情，不在列表里展开第二条流水', (tester) async {
    Txn? picked;
    await pumpTxns(
      tester,
      transferGroupView(),
      onTxnTap: (txn) => picked = txn,
    );

    await tester.tap(find.text('零钱 → 支付宝余额'));
    await tester.pumpAndSettle();

    expect(picked, isNotNull);
    // 详情拿转出侧作锚点，双方由详情自己补齐。
    expect(picked!.accountId, 'acct:零钱');
    expect(picked!.direction, Direction.outflow);
    expect(find.textContaining('转出到余额'), findsNothing);
    expect(find.textContaining('转入'), findsNothing);
  });

  testWidgets('转账行长按修改状态，作用于转出侧', (tester) async {
    Txn? picked;
    FlowKind? pickedFlow;
    await pumpTxns(
      tester,
      transferGroupView(),
      onSetFlow: (txn, flow) {
        picked = txn;
        pickedFlow = flow;
      },
      rowActions: rowActionsFor(),
    );

    expect(find.byTooltip('更多操作'), findsNothing);
    await tester.longPress(find.text('零钱 → 支付宝余额'));
    await tester.pumpAndSettle();
    expect(find.text('修改状态'), findsOneWidget);

    await tester.tap(find.text('支出'));
    await tester.pumpAndSettle();

    expect(picked!.accountId, 'acct:零钱');
    expect(picked!.direction, Direction.outflow);
    expect(pickedFlow, FlowKind.expense);
  });

  testWidgets('资金转移在列表里只显示一笔金额，不计当日收支', (tester) async {
    await pumpTxns(tester, transferGroupView());

    expect(find.text('收入 ¥ 50.00'), findsNothing);
    expect(find.text('支出 ¥ 50.00'), findsNothing);
    expect(find.text('无收支，仅转账、理财或校准'), findsOneWidget);
    expect(find.text('¥ 50.00'), findsOneWidget);
    expect(find.text('-¥ 50.00'), findsNothing);
    expect(find.text('+¥ 50.00'), findsNothing);
  });

  testWidgets('账户详情里资金转移计入这个账户自己的当日收支', (tester) async {
    final view = transferGroupView();
    final txns = view.txnsOf().where((txn) => txn.accountId == 'acct:零钱').toList();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TxnDaySection(
            day: DateTime(2026, 11, 9),
            txns: txns,
            accountNames: const {},
            showAccountName: false,
            includeTransfersInTotals: true,
          ),
        ),
      ),
    );

    expect(find.text('支出 ¥ 50.00'), findsOneWidget);
    expect(find.text('收入 ¥ 50.00'), findsNothing);
    expect(find.text('-¥ 50.00'), findsOneWidget);
  });

  testWidgets('过路转账折叠成一组，点开的是转出侧', (tester) async {
    final view = chainedTransferView();
    expect(view.groups, hasLength(1));
    expect(view.groups.single.txnIds, hasLength(4));

    Txn? picked;
    await pumpTxns(tester, view, onTxnTap: (txn) => picked = txn);

    expect(find.text('支付宝小荷包(生活费) → 支付宝小荷包(小猫基金)'), findsOneWidget);
    expect(find.text('1 笔 · 全部平台 · 全部类目'), findsOneWidget);
    expect(find.text('全部时间'), findsOneWidget);

    await tester.tap(find.text('支付宝小荷包(生活费) → 支付宝小荷包(小猫基金)'));
    await tester.pumpAndSettle();

    expect(picked, isNotNull);
    expect(picked!.accountId, 'acct:支付宝小荷包(生活费)');
    expect(picked!.direction, Direction.outflow);
    // 中间腿作为路径证据只在详情里显示，不再铺进列表。
    expect(find.textContaining('支付宝小荷包-转出'), findsNothing);
    expect(find.textContaining('支付宝小荷包-转入'), findsNothing);
  });

  testWidgets('未识别账户的流水在列表里标记未读', (tester) async {
    final view = LedgerView(
      accounts: const [
        Account(
          id: 'acct:零钱',
          displayName: '零钱',
          type: AccountType.wechatWallet,
          claimed: false,
          openingBalanceCents: 0,
          countsAsAsset: false,
        ),
      ],
      txns: [
        Txn(
          id: 'txn:r1:0',
          accountId: 'acct:零钱',
          occurredAt: DateTime(2026, 11, 6, 9),
          amountCents: 1200,
          direction: Direction.outflow,
          counterparty: '便利店',
          description: '微信支付通知',
          externalId: null,
          status: TxnStatus.ok,
          flow: FlowKind.expense,
          sources: const {TxnSource.notify},
          groupId: null,
          rawId: 'r1',
          rowIndex: 0,
          accountInferred: true,
        ),
      ],
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {'acct:零钱': 0},
      netInvestedCents: const {},
    );

    await pumpTxns(tester, view);

    expect(find.text('未读'), findsOneWidget);
    expect(find.textContaining('1 笔未读'), findsOneWidget);
  });

  testWidgets('去对账清掉筛选、滚到目标日并临时高亮', (tester) async {
    final view = revealView();
    final target = view.txnsOf().reduce(
      (a, b) => a.occurredAt.isBefore(b.occurredAt) ? a : b,
    );
    expect(target.occurredAt, DateTime(2025, 6, 15, 10));
    var dismissed = false;
    final filterController = TxnFilterController();

    await pumpTxns(
      tester,
      view,
      onRevealDismiss: () => dismissed = true,
      filterController: filterController,
    );
    filterController.setPreset(TxnRangePreset.thisMonth);
    await tester.pumpAndSettle();
    final dayHeader = find.byKey(const ValueKey('txn-day-header-2025-6-15'));
    expect(dayHeader, findsNothing);

    await pumpTxns(
      tester,
      view,
      reveal: LedgerReveal(txnIds: {target.id}),
      onRevealDismiss: () => dismissed = true,
      filterController: filterController,
    );
    await tester.pumpAndSettle();

    // 时间筛选被清掉（否则目标日不会出现），目标日进入视口。
    expect(dayHeader, findsOneWidget);
    final dy = tester.getTopLeft(dayHeader).dy;
    expect(dy, greaterThanOrEqualTo(0));
    expect(dy, lessThan(600));

    // 目标行加了一层高亮底色。
    final highlighted = find.byKey(ValueKey('txn-reveal-${target.id}'));
    expect(highlighted, findsOneWidget);
    final tile = tester.widget<ListTile>(
      find.descendant(of: highlighted, matching: find.byType(ListTile)),
    );
    expect(tile.tileColor, isNotNull);

    // 自上而下的定位不算用户操作，不应提前清掉高亮。
    expect(dismissed, isFalse);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(dismissed, isTrue);
  });

  testWidgets('垫付流水在两种视角下都不冒充普通消费支出', (tester) async {
    final view = derive(
      fold([
        Parsed(
          id: 'p1',
          deviceId: 'dev',
          recordedAt: now,
          rawId: 'r1',
          parserVersion: 1,
          drafts: [
            draft(
              at: DateTime(2026, 11, 6, 9),
              amount: 10000,
              direction: Direction.outflow,
              account: '零钱',
              row: 1,
              counterparty: '某酒店',
              description: '差旅住宿',
            ),
          ],
          issues: const [],
        ),
        Borrowed(
          id: 'adv',
          deviceId: 'dev',
          recordedAt: now,
          fromAccountId: 'acct:零钱',
          toAccountId: null,
          amountCents: 10000,
          dueAt: DateTime(2026, 12, 6),
          reason: '差旅报销',
          advanceKind: AdvanceKind.reimbursement,
          originTxnId: 'txn:r1:1',
          externalParty: '示例公司',
        ),
      ]),
    );

    await pumpTxns(tester, view);
    expect(find.text('支出 ¥ 100.00'), findsNothing);

    // 切换入口在设置页；流水页只读口径，不重复放切换控件。
    expect(find.text('统计口径'), findsNothing);
    expect(find.text('资金池现金'), findsNothing);

    await pumpTxns(tester, view, basis: StatsBasis.cashFlow);
    expect(find.text('支出 ¥ 100.00'), findsNothing);
  });
}
