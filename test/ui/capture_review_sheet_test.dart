import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/capture_review_sheet.dart';
import 'package:flowledger/ui/widgets/recurring_params_dialog.dart';
import 'package:flowledger/ui/widgets/txn_edit_sheets.dart';

import 'phone_viewport.dart';

final _at = DateTime(2026, 12, 14, 10, 30);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _at;
}

final class _SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'review-${_next++}';
}

Future<LedgerSession> _session({
  int count = 1,
  List<Op> extraOps = const [],
}) async {
  final store = MemoryStore();
  final ops = <Op>[];
  for (var i = 0; i < count; i++) {
    final suffix = count == 1 ? '' : '-$i';
    final occurredAt = _at.subtract(Duration(minutes: i));
    final amountCents = 1200 + i * 100;
    ops.addAll([
      RawCaptured(
        id: 'raw-manual$suffix',
        deviceId: 'dev',
        recordedAt: occurredAt,
        source: CaptureKind.alipayPage,
        payload: '支付成功 ¥${amountCents / 100} 收款方：便利店$suffix',
        occurredAt: occurredAt,
        meta: const {'manual': 'true'},
      ),
      Parsed(
        id: 'parsed-manual$suffix',
        deviceId: 'dev',
        recordedAt: occurredAt,
        rawId: 'raw-manual$suffix',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '支付宝余额',
            occurredAt: occurredAt,
            amountCents: amountCents,
            direction: Direction.outflow,
            counterparty: '便利店$suffix',
            description: '支付宝页面',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
          ),
        ],
        issues: const [],
      ),
    ]);
  }
  ops.addAll(extraOps);
  await store.append(ops, base: 0);
  final session = LedgerSession(
    store: store,
    clock: _FixedClock(),
    idGen: _SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

Future<LedgerSession> _ambiguousSession() async {
  final store = MemoryStore();
  await store.append([
    RawCaptured(
      id: 'raw-ambiguous',
      deviceId: 'dev',
      recordedAt: _at,
      source: CaptureKind.alipayPage,
      payload: '交易成功 -1.80 订单金额 2.00 现金抵价券 -0.20',
      occurredAt: _at,
      meta: const {'manual': 'true'},
    ),
    Parsed(
      id: 'parsed-ambiguous',
      deviceId: 'dev',
      recordedAt: _at,
      rawId: 'raw-ambiguous',
      parserVersion: 19,
      drafts: [
        TxnDraft(
          accountHint: '工商银行储蓄卡（5590）',
          occurredAt: _at,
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
  ], base: 0);
  final session = LedgerSession(
    store: store,
    clock: _FixedClock(),
    idGen: _SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

void main() {
  testWidgets('金额不唯一时在待入账卡片里选择，选择前不会计入猜测金额', (tester) async {
    usePhoneHeight(tester);
    final session = await _ambiguousSession();
    final txn = session.view.captureReviewTxns.single;
    expect(txn.amountCents, 0);
    expect(txn.amountCandidatesCents, [180, 200]);

    await _openSheet(tester, session, accountTrackingEnabled: false);

    expect(find.text('识别到多个金额'), findsOneWidget);
    expect(
      find.byKey(ValueKey('capture-review-amount-option-${txn.id}-180')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('capture-review-amount-option-${txn.id}-200')),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('入账'));
    await tester.pumpAndSettle();
    expect(find.text('请选择实际支付金额'), findsWidgets);
    expect(session.view.captureReviewTxns, hasLength(1));
    expect(session.view.txnsOf().single.amountCents, 0);

    await tester.tap(
      find.byKey(ValueKey('capture-review-amount-option-${txn.id}-180')),
    );
    await tester.pumpAndSettle();
    expect(find.text('已选 -¥ 1.80'), findsOneWidget);

    await tester.tap(find.byTooltip('入账'));
    await tester.pumpAndSettle();
    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txnsOf().single.amountCents, 180);
  });

  testWidgets('待入账卡片在说明输入完成后回车自动入账', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showCaptureReviewSheet(
                  context,
                  session: session,
                  editTxn: EditTxnUseCase(session: session),
                  accountTrackingEnabled: true,
                ),
                child: const Text('打开待入账'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开待入账'));
    await tester.pumpAndSettle();

    expect(find.text('对方'), findsOneWidget);
    expect(find.text('说明'), findsOneWidget);
    expect(find.text('类目'), findsOneWidget);
    expect(find.text('预算'), findsOneWidget);
    // 复核卡片不再把「支付页面记账」这类采集来源当作说明展示。
    expect(find.textContaining('支付页面'), findsNothing);

    await tester.enterText(
      find.byKey(ValueKey('capture-review-counterparty-${txn.id}')),
      '街角咖啡',
    );
    await tester.enterText(
      find.byKey(ValueKey('capture-review-description-${txn.id}')),
      '早餐',
    );
    final description = find.byKey(
      ValueKey('capture-review-description-${txn.id}'),
    );
    await tester.showKeyboard(description);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txnsOf().single.counterparty, '街角咖啡');
    expect(session.view.txnsOf().single.description, '早餐');
    expect(
      find.byKey(ValueKey('capture-review-confirm-${txn.id}')),
      findsNothing,
    );
    expect(find.text('没有待入账流水'), findsNothing);
    expect(find.text('打开待入账'), findsOneWidget);
  });

  testWidgets('待入账表单内容与卡片上下边保持均衡留白', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final card = tester.getRect(
      find.byKey(ValueKey('capture-review-card-${txn.id}')),
    );
    final first = tester.getRect(
      find.byKey(ValueKey('capture-review-amount-${txn.id}')),
    );
    final last = tester.getRect(
      find.byKey(ValueKey('capture-review-description-${txn.id}')),
    );
    final topGap = first.top - card.top;
    final bottomGap = card.bottom - last.bottom;

    expect(topGap, greaterThanOrEqualTo(12));
    expect(bottomGap, closeTo(topGap, 1));
  });

  testWidgets('带账户选择的待入账表单也保持均衡的上下留白', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(tester, session, accountTrackingEnabled: true);

    final card = tester.getRect(
      find.byKey(ValueKey('capture-review-card-${txn.id}')),
    );
    final first = tester.getRect(
      find.byKey(ValueKey('capture-review-amount-${txn.id}')),
    );
    final last = tester.getRect(
      find.byKey(ValueKey('capture-review-account-${txn.id}')),
    );
    final topGap = first.top - card.top;
    final bottomGap = card.bottom - last.bottom;

    expect(topGap, greaterThanOrEqualTo(12));
    expect(bottomGap, closeTo(topGap, 1));
  });

  testWidgets('待入账可以直接纠正识别错的收支方向', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(tester, session, accountTrackingEnabled: false);

    await tester.tap(find.byKey(ValueKey('capture-review-category-${txn.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('entry-primary-group')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('entry-variant-receivable')),
      findsNothing,
    );

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(session.view.txnsOf().single.flow, FlowKind.income);
    expect(
      tester
          .widget<Text>(find.byKey(ValueKey('capture-review-flow-${txn.id}')))
          .data,
      '收入',
    );
  });

  testWidgets('待入账右上角的三个规划入口与流水详情一致', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final advanceActions = AdvanceActions(
      markReimbursable: ({
        required txnId,
        required externalParty,
        dueAt,
        reason,
        settleToOrigin = true,
        budgetId,
      }) async {},
      markPayable: ({
        required txnId,
        required externalParty,
        dueAt,
        reason,
        settleToOrigin = true,
      }) async {},
      settle: ({required borrowId, required amountCents, txnId}) async {},
      close: (_) async {},
      cancel: (_) async {},
    );
    final recurringActions = RecurringActions(
      createFromTxn: (_) async => 'rule-1',
      revise: (_, __) async {},
      stop: (_, {required effectiveFrom}) async {},
    );
    await _openSheet(
      tester,
      session,
      accountTrackingEnabled: false,
      advanceActions: advanceActions,
      recurringActions: recurringActions,
    );

    expect(
      find.byKey(const ValueKey('capture-review-actions-menu')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('capture-review-actions-menu')));
    await tester.pumpAndSettle();
    expect(find.text('待收'), findsOneWidget);
    expect(find.text('分期'), findsOneWidget);
    expect(find.text('周期'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('capture-review-installment')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('recurring-save')), findsOneWidget);
  });

  testWidgets('选择计入总预算不改掉上方已经选好的类目', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(tester, session, accountTrackingEnabled: false);

    await tester.tap(find.byKey(ValueKey('capture-review-category-${txn.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('餐饮'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('餐饮'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('capture-review-budget-${txn.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('计入总预算').last);
    await tester.pumpAndSettle();

    expect(find.text('餐饮'), findsOneWidget);
    await tester.tap(find.byTooltip('入账'));
    await tester.pumpAndSettle();
    expect(
      session.view.txnsOf().single.categoryId,
      'cat:expense.food',
      reason: '总预算覆盖全部类目，选择它不应该清空流水类目',
    );
  });

  testWidgets('选择绑定类目的预算会同步到上方类目', (tester) async {
    usePhoneHeight(tester);
    final session = await _session(
      extraOps: [
        BudgetPlanCreated(
          id: 'budget-food-created',
          deviceId: 'dev',
          recordedAt: DateTime(2026, 12, 1),
          planId: 'budget-food',
          period: BudgetPeriodUnit.month,
          anchorDate: DateTime(2026, 12, 1),
          version: BudgetPlanVersion(
            effectiveFrom: DateTime(2026, 12, 1),
            direction: PlanDirection.outflow,
            scope: BudgetScope.category,
            categoryId: 'cat:expense.food',
            allocatedCents: 100000,
          ),
        ),
      ],
    );
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(tester, session, accountTrackingEnabled: false);

    await tester.tap(find.byKey(ValueKey('capture-review-category-${txn.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('交通'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('交通'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('capture-review-budget-${txn.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('餐饮').last);
    await tester.pumpAndSettle();

    expect(find.text('餐饮'), findsNWidgets(2));
    await tester.tap(find.byTooltip('入账'));
    await tester.pumpAndSettle();
    expect(session.view.txnsOf().single.categoryId, 'cat:expense.food');
  });

  testWidgets('左滑删除最后一条后自动返回，仍可撤销恢复', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    expect(find.text('剩余 1 笔'), findsOneWidget);

    final bounds = tester.getRect(
      find.byKey(const ValueKey('capture-review-stack-top')),
    );
    await _flick(tester, bounds, -320);
    // 只推进卡片飞出与页面退场；让 6 秒撤销倒计时仍处于可点击阶段。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txnsOf().where((txn) => txn.isEffective), isEmpty);
    expect(find.byKey(const ValueKey('capture-review-stack')), findsNothing);
    expect(find.text('打开待入账'), findsOneWidget);

    await tester.tap(find.byType(SnackBarAction).last);
    await tester.pumpAndSettle();
    expect(session.view.captureReviewTxns, hasLength(1));
  });

  testWidgets('右滑按识别方向入账并清掉页面模板说明', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final bounds = tester.getRect(
      find.byKey(const ValueKey('capture-review-stack-top')),
    );
    await _flick(tester, bounds, 320);
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txnsOf().single.counterparty, '便利店');
    expect(session.view.txnsOf().single.description, '');
    expect(session.view.txnsOf().single.flow, FlowKind.expense);
    expect(session.view.txnsOf().single.direction, Direction.outflow);
    expect(find.text('打开待入账'), findsOneWidget);
  });

  testWidgets('慢速拖动松手弹回，待入账保留', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final bounds = tester.getRect(
      find.byKey(const ValueKey('capture-review-stack-top')),
    );
    final center = Offset(bounds.center.dx, bounds.top + 42);
    final gesture = await tester.startGesture(center);
    for (var i = 1; i <= 5; i++) {
      await gesture.moveBy(
        const Offset(-30, 0),
        timeStamp: Duration(milliseconds: i * 300),
      );
    }
    await gesture.up(timeStamp: const Duration(milliseconds: 1560));
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, hasLength(1));
    expect(session.view.txnsOf().single.needsReview, isTrue);
  });

  testWidgets('底部按钮代替滑动：右键入账', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    await tester.tap(find.byTooltip('入账'));
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txnsOf().single.flow, FlowKind.expense);
  });

  testWidgets('最后一张卡片入账后飞出，收起时不回弹闪动', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(tester, session, accountTrackingEnabled: false);

    const stackKey = ValueKey('capture-review-stack');
    final card = find.byKey(ValueKey('capture-review-card-${txn.id}'));
    final positions = <double>[];
    await tester.tap(find.byTooltip('入账'));
    for (
      var frame = 0;
      frame < 50 && find.byKey(stackKey).evaluate().isNotEmpty;
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
      if (card.evaluate().isNotEmpty) {
        positions.add(tester.getRect(card).center.dx);
      }
    }

    expect(positions, isNotEmpty);
    for (var i = 1; i < positions.length; i++) {
      expect(
        positions[i],
        greaterThanOrEqualTo(positions[i - 1] - 0.5),
        reason: '最后一张卡片应一直向右飞出，退场途中不能回到中间',
      );
    }
  });

  testWidgets('底部按钮代替滑动：左键删除', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txnsOf(), isEmpty);
  });

  testWidgets('金额最大，日期时间居中显示并可分别编辑', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final card = tester.getRect(
      find.byKey(ValueKey('capture-review-card-${txn.id}')),
    );
    final amount = find.byKey(ValueKey('capture-review-amount-text-${txn.id}'));
    final date = find.byKey(ValueKey('capture-review-date-${txn.id}'));
    final time = find.byKey(ValueKey('capture-review-time-${txn.id}'));

    expect(
      tester.widget<Text>(amount).style?.fontSize,
      32,
      reason: '金额必须是卡片里字号最大的内容',
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey('capture-review-amount-${txn.id}')),
        matching: find.byIcon(Icons.edit_outlined),
      ),
      findsNothing,
      reason: '金额本身可点即可，不再在数字旁重复放编辑图标',
    );
    final amountRect = tester.getRect(amount);
    final dateRect = tester.getRect(date);
    final timeRect = tester.getRect(time);
    expect((amountRect.center.dx - card.center.dx).abs(), lessThan(4));
    expect(
      ((dateRect.left + timeRect.right) / 2 - card.center.dx).abs(),
      lessThan(4),
    );
    expect(dateRect.top, greaterThan(amountRect.bottom));

    await tester.tap(date);
    await tester.pumpAndSettle();
    expect(find.text('选择流水日期'), findsOneWidget);
    expect(find.byType(CupertinoPicker), findsNWidgets(3));
    final dayPicker = tester.widget<CupertinoPicker>(
      find.byType(CupertinoPicker).last,
    );
    dayPicker.scrollController!.jumpToItem(
      dayPicker.scrollController!.selectedItem + 1,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    await tester.tap(time);
    await tester.pumpAndSettle();
    expect(find.text('选择流水时间'), findsOneWidget);
    final minutePicker = tester.widget<CupertinoPicker>(
      find.byType(CupertinoPicker).last,
    );
    minutePicker.scrollController!.jumpToItem(
      minutePicker.scrollController!.selectedItem + 1,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    final description = find.byKey(
      ValueKey('capture-review-description-${txn.id}'),
    );
    await tester.showKeyboard(description);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final updated = session.view.txnsOf().single;
    expect(
      updated.occurredAt.year != _at.year || updated.occurredAt.day != _at.day,
      isTrue,
    );
    expect(
      updated.occurredAt.hour != _at.hour ||
          updated.occurredAt.minute != _at.minute,
      isTrue,
    );
  });

  testWidgets('后卡从上方露出：第二张露出约四分之一金额，第三张只露顶边', (tester) async {
    usePhoneHeight(tester);
    final session = await _session(count: 3);
    await _openSheet(tester, session, accountTrackingEnabled: false);
    final txns = session.view.captureReviewTxns;
    expect(txns, hasLength(3));

    Rect cardRect(int index) => tester.getRect(
      find.byKey(ValueKey('capture-review-card-${txns[index].id}')),
    );
    final top = cardRect(0);
    final second = cardRect(1);
    final third = cardRect(2);

    expect(top.top - second.top, closeTo(26, 0.5));
    expect(second.top - third.top, closeTo(9, 0.5));

    final secondAmount = tester.getRect(
      find.byKey(ValueKey('capture-review-amount-text-${txns[1].id}')),
    );
    final visibleAmount = (top.top - secondAmount.top).clamp(
      0.0,
      secondAmount.height,
    );
    expect(visibleAmount / secondAmount.height, closeTo(0.25, 0.06));

    final thirdAmount = tester.getRect(
      find.byKey(ValueKey('capture-review-amount-text-${txns[2].id}')),
    );
    expect(thirdAmount.top, greaterThan(second.top));

    final card = tester.widget<DecoratedBox>(
      find.byKey(ValueKey('capture-review-card-${txns.first.id}')),
    );
    final decoration = card.decoration as ShapeDecoration;
    expect(decoration.shadows, hasLength(2));
    expect(decoration.shadows!.first.blurRadius, greaterThanOrEqualTo(48));
    expect(decoration.shadows!.first.color.a, greaterThan(0));
  });

  testWidgets('卡片外壳到位后内容再柔和显现，不瞬间弹出', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;
    await _pumpReviewHost(tester, session, accountTrackingEnabled: false);

    await tester.tap(find.text('打开待入账'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final reveal = find.byKey(ValueKey('capture-review-content-${txn.id}'));
    expect(tester.widget<FadeTransition>(reveal).opacity.value, 0);

    await tester.pump(const Duration(milliseconds: 100));
    final midway = tester.widget<FadeTransition>(reveal).opacity.value;
    expect(midway, greaterThan(0));
    expect(midway, lessThan(1));

    await tester.pumpAndSettle();
    expect(tester.widget<FadeTransition>(reveal).opacity.value, 1);
  });

  testWidgets('上滑复核页直接退出，不留下无卡片的空壳', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final amount = tester.getCenter(
      find.byKey(ValueKey('capture-review-amount-${txn.id}')),
    );
    final gesture = await tester.startGesture(amount);
    for (var i = 1; i <= 5; i++) {
      await gesture.moveBy(
        const Offset(0, -24),
        timeStamp: Duration(milliseconds: i * 16),
      );
    }
    await gesture.up(timeStamp: const Duration(milliseconds: 88));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('capture-review-stack')), findsNothing);
    expect(find.text('打开待入账'), findsOneWidget);
  });

  testWidgets('不再显示返回按钮，底部操作按钮保持同尺寸', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    expect(find.byTooltip('返回'), findsNothing);
    final delete = tester.getSize(find.byTooltip('删除'));
    final confirm = tester.getSize(find.byTooltip('入账'));
    expect(delete, const Size(58, 58));
    expect(confirm, delete);
  });

  testWidgets('不压暗背景，点击卡片外的空白区域直接收起', (tester) async {
    usePhoneHeight(tester);
    final dpr = tester.view.devicePixelRatio;
    tester.view.padding = FakeViewPadding(top: 47 * dpr, bottom: 34 * dpr);
    addTearDown(tester.view.resetPadding);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final screen =
        Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
    expect(find.byKey(const ValueKey('capture-review-scrim')), findsNothing);
    expect(
      tester.getRect(find.byKey(const ValueKey('capture-review-dismiss-area'))),
      screen,
    );
    expect(find.byTooltip('返回'), findsNothing);

    await tester.tapAt(Offset(12, screen.height / 2));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('capture-review-stack')), findsNothing);
    expect(find.text('打开待入账'), findsOneWidget);
  });
}

Future<void> _openSheet(
  WidgetTester tester,
  LedgerSession session, {
  required bool accountTrackingEnabled,
  AdvanceActions? advanceActions,
  RecurringActions? recurringActions,
}) async {
  await _pumpReviewHost(
    tester,
    session,
    accountTrackingEnabled: accountTrackingEnabled,
    advanceActions: advanceActions,
    recurringActions: recurringActions,
  );
  await tester.tap(find.text('打开待入账'));
  await tester.pumpAndSettle();
}

Future<void> _pumpReviewHost(
  WidgetTester tester,
  LedgerSession session, {
  required bool accountTrackingEnabled,
  AdvanceActions? advanceActions,
  RecurringActions? recurringActions,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLedgerTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => showCaptureReviewSheet(
                context,
                session: session,
                editTxn: EditTxnUseCase(session: session),
                accountTrackingEnabled: accountTrackingEnabled,
                advanceActions: advanceActions,
                recurringActions: recurringActions,
              ),
              child: const Text('打开待入账'),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 带时间戳的快速手势：让水平速度超过卡堆的飞出阈值。
Future<void> _flick(WidgetTester tester, Rect bounds, double dxTotal) async {
  final center = Offset(bounds.center.dx, bounds.top + 42);
  final gesture = await tester.startGesture(center);
  for (var i = 1; i <= 5; i++) {
    await gesture.moveBy(
      Offset(dxTotal / 5, 0),
      timeStamp: Duration(milliseconds: i * 16),
    );
  }
  await gesture.up(timeStamp: const Duration(milliseconds: 88));
}
