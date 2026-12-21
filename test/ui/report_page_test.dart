import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/pages/report_page.dart';
import 'package:flowledger/ui/pages/report_view_page.dart';

final t0 = DateTime(2026, 11, 10, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

TxnDraft draft({
  required DateTime at,
  required int amount,
  required Direction direction,
  required String account,
  required int row,
  String counterparty = '',
  String description = '',
}) => TxnDraft(
  accountHint: account,
  occurredAt: at,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: null,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: row,
);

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

List<Op> advanceOps() => [
  Parsed(
    id: 'pa',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'ra',
    parserVersion: 1,
    drafts: [
      draft(
        at: DateTime(2026, 11, 1, 12),
        amount: 10000,
        direction: Direction.outflow,
        account: '零钱',
        counterparty: '某酒店',
        description: '差旅住宿',
        row: 1,
      ),
    ],
    issues: const [],
  ),
  Borrowed(
    id: 'adv',
    deviceId: 'dev',
    recordedAt: t0,
    fromAccountId: 'acct:零钱',
    toAccountId: null,
    amountCents: 10000,
    borrowedAt: DateTime(2026, 11, 1, 12),
    dueAt: DateTime(2026, 12, 1),
    reason: '差旅报销',
    advanceKind: AdvanceKind.reimbursement,
    originTxnId: 'txn:ra:1',
    externalParty: '示例公司',
  ),
  TxnAdded(
    id: 'in',
    deviceId: 'dev',
    recordedAt: t0,
    accountHint: '零钱',
    occurredAt: DateTime(2026, 11, 20, 12),
    amountCents: 12000,
    direction: Direction.inflow,
    flow: FlowKind.income,
    counterparty: '示例公司',
    description: '报销到账',
  ),
];

List<Op> sampleOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      draft(
        at: DateTime(2026, 11, 5, 12),
        amount: 1200,
        direction: Direction.outflow,
        account: '零钱',
        counterparty: '便利店',
        description: '矿泉水',
        row: 1,
      ),
      draft(
        at: DateTime(2026, 11, 5, 13),
        amount: 8850,
        direction: Direction.outflow,
        account: '招商银行储蓄卡(1234)',
        counterparty: '超市',
        description: '水果',
        row: 2,
      ),
      draft(
        at: DateTime(2026, 11, 6, 9),
        amount: 20000,
        direction: Direction.inflow,
        account: '零钱',
        counterparty: '张三',
        description: '转账',
        row: 3,
      ),
      draft(
        at: DateTime(2026, 10, 1, 10),
        amount: 1000,
        direction: Direction.outflow,
        account: '零钱',
        counterparty: '旧账单',
        description: '测试',
        row: 4,
      ),
    ],
    issues: const [],
  ),
];

List<Op> categorizedOps() => [
  TxnAdded(
    id: 'e1',
    deviceId: 'dev',
    recordedAt: t0,
    accountHint: '零钱',
    occurredAt: DateTime(2026, 11, 5, 12),
    amountCents: 5000,
    direction: Direction.outflow,
    flow: FlowKind.expense,
    counterparty: '午饭商户',
    description: '',
    categoryId: 'cat:expense.food.lunch',
  ),
  TxnAdded(
    id: 'e2',
    deviceId: 'dev',
    recordedAt: t0,
    accountHint: '零钱',
    occurredAt: DateTime(2026, 11, 6, 12),
    amountCents: 3000,
    direction: Direction.outflow,
    flow: FlowKind.expense,
    counterparty: '晚饭商户',
    description: '',
    categoryId: 'cat:expense.food.dinner',
  ),
  TxnAdded(
    id: 'e3',
    deviceId: 'dev',
    recordedAt: t0,
    accountHint: '零钱',
    occurredAt: DateTime(2026, 11, 7, 12),
    amountCents: 2000,
    direction: Direction.outflow,
    flow: FlowKind.expense,
    counterparty: '出行商户',
    description: '',
    categoryId: 'cat:expense.transport.taxi',
  ),
  TxnAdded(
    id: 'i1',
    deviceId: 'dev',
    recordedAt: t0,
    accountHint: '零钱',
    occurredAt: DateTime(2026, 11, 8, 12),
    amountCents: 10000,
    direction: Direction.inflow,
    flow: FlowKind.income,
    counterparty: '发薪公司',
    description: '',
    categoryId: 'cat:income.salary.wage',
  ),
];

Widget reportViewPage(LedgerSession session) =>
    MaterialApp(home: ReportViewPage(session: session));

Widget page(LedgerSession session, {bool batchMode = false}) => MaterialApp(
  home: Scaffold(
    body: ReportPage(
      session: session,
      editTxn: EditTxnUseCase(session: session),
      batchMode: batchMode,
    ),
  ),
);

void main() {
  testWidgets('报表页默认按月展示占比，趋势图默认收起', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = await sessionWith(sampleOps());
    await tester.pumpWidget(page(session));
    await tester.pumpAndSettle();

    expect(find.text('表格'), findsNothing);
    expect(
      find.byKey(const ValueKey('report-section-summary')),
      findsOneWidget,
    );
    expect(find.text('收入'), findsWidgets);
    expect(find.text('支出'), findsWidgets);
    expect(find.textContaining('200.00'), findsWidgets);
    // 报表单位只用月：周期文案按月写出。
    expect(find.textContaining('2026年10月 - 2026年11月'), findsOneWidget);
    // 趋势折线图默认不占首屏。
    expect(find.byKey(const ValueKey('report-trend-line-chart')), findsNothing);
    expect(
      find.byKey(const ValueKey('report-account-pie-chart')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('report-category-pie-chart')),
      findsOneWidget,
    );
    expect(find.text('全部支出排行'), findsOneWidget);

    // 时间口径由流水页顶栏筛选弹窗提供，报表不再自带周期切换。
    expect(find.byKey(const ValueKey('report-unit-day')), findsNothing);
    expect(find.byKey(const ValueKey('report-period-prev')), findsNothing);

    final categoryLabel = find.byKey(const ValueKey('report-category-label-0'));
    await tester.ensureVisible(categoryLabel);
    await tester.pumpAndSettle();
    await tester.tap(categoryLabel);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-category-selection')),
      findsOneWidget,
    );
    // 再点一次同一类收起。
    await tester.tap(categoryLabel);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-category-selection')),
      findsNothing,
    );
  });

  testWidgets('报表更多菜单可切换展示趋势图、类目占比与账户占比', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = await sessionWith(sampleOps());
    await tester.pumpWidget(reportViewPage(session));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('report-trend-line-chart')), findsNothing);
    expect(
      find.byKey(const ValueKey('report-category-pie-chart')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-section-trend')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-trend-line-chart')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-section-category')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-category-pie-chart')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('report-category-kind-expense')),
      findsNothing,
    );
  });

  testWidgets('类目饼图切换大类/详细与收入/支出，排行跟随选中类目', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = await sessionWith(categorizedOps());
    await tester.pumpWidget(page(session));
    await tester.pumpAndSettle();

    // 默认：支出 + 大类；收起状态列出范围内全部支出排行（从高到低）。
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-category-label-0')),
        matching: find.text('餐饮'),
      ),
      findsOneWidget,
    );
    expect(find.text('全部支出排行'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-rank-row-0')),
        matching: find.text('午饭商户'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-rank-row-2')),
        matching: find.text('出行商户'),
      ),
      findsOneWidget,
    );

    // 点第一类展开类目详情与类目下排行，再点一次收起。
    final foodLabel = find.byKey(const ValueKey('report-category-label-0'));
    await tester.ensureVisible(foodLabel);
    await tester.pumpAndSettle();
    await tester.tap(foodLabel);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-category-selection')),
      findsOneWidget,
    );
    expect(find.text('餐饮 · 排行'), findsOneWidget);
    expect(find.byKey(const ValueKey('report-rank-row-2')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-rank-row-1')),
        matching: find.text('晚饭商户'),
      ),
      findsOneWidget,
    );

    await tester.tap(foodLabel);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-category-selection')),
      findsNothing,
    );
    expect(find.text('全部支出排行'), findsOneWidget);
    expect(find.byKey(const ValueKey('report-rank-row-2')), findsOneWidget);

    // 切到详细：按小类拆分饼图。
    final detailToggle = find.byKey(
      const ValueKey('report-category-granularity-detail'),
    );
    await tester.ensureVisible(detailToggle);
    await tester.pumpAndSettle();
    await tester.tap(detailToggle);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-category-label-0')),
        matching: find.text('餐饮 / 午餐'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-category-label-2')),
        matching: find.text('交通 / 打车'),
      ),
      findsOneWidget,
    );

    // 切到收入：饼图和排行都换成收入口径。
    final incomeToggle = find.byKey(
      const ValueKey('report-category-kind-income'),
    );
    await tester.ensureVisible(incomeToggle);
    await tester.pumpAndSettle();
    await tester.tap(incomeToggle);
    await tester.pumpAndSettle();
    expect(find.text('全部收入排行'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-category-label-0')),
        matching: find.text('工资 / 工资'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-rank-row-0')),
        matching: find.text('发薪公司'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('report-rank-row-1')), findsNothing);
  });

  testWidgets('收支类型可以批量归类未分类流水', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = await sessionWith(sampleOps());
    await tester.pumpWidget(page(session));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('report-section-classify')));
    await tester.pumpAndSettle();
    expect(find.textContaining('笔未分类'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('report-classify-txn:r1:4')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-classify-apply')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('餐饮'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    final updated = session.view.txnsOf().firstWhere(
      (txn) => txn.id == 'txn:r1:4',
    );
    expect(updated.categoryId, 'cat:expense.food');
    expect(find.text('已归类 1 笔'), findsOneWidget);
  });

  testWidgets('报表分类单行进入选择页，只修改类型', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = await sessionWith(sampleOps());
    await tester.pumpWidget(page(session));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('report-section-classify')));
    await tester.pumpAndSettle();
    final pick = find.byKey(const ValueKey('report-classify-pick-txn:r1:4'));
    for (var attempt = 0; attempt < 6 && !tester.any(pick); attempt++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -260));
      await tester.pumpAndSettle();
    }
    await tester.tap(pick, warnIfMissed: false);
    await tester.pumpAndSettle();
    // 进入独立选择页后选择类目，保存成功自动返回。
    await tester.tap(find.text('餐饮').last, warnIfMissed: false);
    await tester.pumpAndSettle();

    final txn = session.view.txnsOf().firstWhere(
      (item) => item.id == 'txn:r1:4',
    );
    expect(txn.categoryId, 'cat:expense.food');
    expect(txn.amountCents, 1000);
    expect(txn.accountId, 'acct:零钱');
    expect(txn.flow, FlowKind.expense);
    expect(txn.counterparty, '旧账单');
  });

  testWidgets('报表批量模式默认打开收支类型页', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = await sessionWith(sampleOps());
    await tester.pumpWidget(page(session, batchMode: true));
    await tester.pumpAndSettle();

    expect(find.textContaining('笔未分类'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('report-section-classify')),
      findsOneWidget,
    );
  });

  testWidgets('报表图表在窄屏下不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await sessionWith(sampleOps());
    await tester.pumpWidget(page(session));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('report-account-pie-chart')),
      findsOneWidget,
    );
  });

  testWidgets('流水汇总不再显示垫付收回段', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = await sessionWith(advanceOps());
    await tester.pumpWidget(page(session));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('report-section-advances')), findsNothing);
    expect(find.text('垫付收回'), findsNothing);
    expect(
      find.byKey(const ValueKey('report-section-summary')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('report-section-classify')),
      findsOneWidget,
    );
  });
  testWidgets('退出批量后汇总页恢复报表而不是停留在归类', (tester) async {
    final session = await sessionWith([
      Parsed(
        id: 'p',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r',
        parserVersion: 1,
        drafts: [
          draft(
            at: DateTime(2026, 11, 10, 10),
            amount: 1200,
            direction: Direction.outflow,
            account: '零钱',
            row: 1,
          ),
        ],
        issues: const [],
      ),
    ]);

    await tester.pumpWidget(page(session, batchMode: true));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-section-classify')),
      findsOneWidget,
    );

    await tester.pumpWidget(page(session));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('report-section-summary')),
      findsOneWidget,
    );
  });
}
