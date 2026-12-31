// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/application/usecases/write_off.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/add_txn_dialog.dart';
import 'package:flowledger/ui/widgets/txn_detail_sheet.dart';
import 'package:flowledger/ui/widgets/txn_plan_link.dart';
import 'package:flowledger/ui/widgets/txn_write_off.dart';
import 'package:integration_test/integration_test.dart';

final _at = DateTime(2026, 12, 16, 10, 30);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _at;
}

final class _SeqIdGen implements IdGen {
  var _next = 0;

  @override
  String newId() => 'it-${_next++}';
}

Future<void> _settle(WidgetTester tester, {int ms = 350}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<LedgerSession> _session() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: _FixedClock(),
    idGen: _SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

TxnDetailActions _noopActions() => (
  setFlow: (_) async {},
  setTransfer: ({
    String? fromAccountId,
    String? toAccountId,
    required bool needsRepay,
  }) async {},
  setAccount: (_) async {},
  setCounterparty: (_) async {},
  setCategory: (_) async {},
  setDetails: ({String? title, int? amountCents, String? description}) async {},
  delete: () async {},
  onChanged: null,
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('关联计划不显示周期期次，核销仍可选周期期次（iPhone 17 尺寸）', (tester) async {
    final session = await _session();
    final budget = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final recurrence = PlanRecurrenceUseCase(session: session);
    final ruleId = await recurrence.create(
      CreatePlanRecurrence(
        title: '每月房租',
        direction: PlanBudgetDirection.outflow,
        amountCents: 300000,
        unit: PlanRecurrenceUnit.month,
        anchorDate: DateTime(2026, 12, 1),
        defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
      ),
    );
    await recurrence.materialize(
      MaterializePlanRecurrence(
        ruleId: ruleId,
        throughDay: DateTime(2027, 1, 31),
      ),
    );
    final occurrence = session.planRecurrences.occurrencesOf(ruleId).first;
    expect(occurrence.period.start, occurrence.period.end);
    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 300000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: _at,
      description: '房租',
    );
    final txn = session.view.txnsOf().single;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton(
                    onPressed: () => showAddTxnDialog(
                      context,
                      view: session.view,
                      now: session.now,
                      accountTrackingEnabled: false,
                      planCandidates: (flow, occurredAt) =>
                          planCandidatesForEntry(
                            session,
                            flow: flow,
                            occurredAt: occurredAt,
                          ),
                    ),
                    child: const Text('打开记一笔'),
                  ),
                  FilledButton(
                    onPressed: () => showTxnDetailSheet(
                      context,
                      txn: txn,
                      view: session.view,
                      actions: _noopActions(),
                      planLinkActions: txnPlanLinkActionsFor(session),
                    ),
                    child: const Text('打开流水详情'),
                  ),
                  FilledButton(
                    onPressed: () => showWriteOffObjectPicker(
                      context,
                      income: false,
                      objects: writeOffObjects(
                        session,
                        direction: WriteOffDirection.payable,
                      ),
                      amountCents: 300000,
                    ),
                    child: const Text('打开核销'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // 记一笔的关联计划：只有预算，没有周期计划期次。
    await tester.tap(find.text('打开记一笔'));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('add-txn-plan-picker')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('linked-plan-options')), findsOneWidget);
    expect(
      find.byKey(ValueKey('plan-node-option:${budget.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('plan-node-option:${occurrence.nodeId}')),
      findsNothing,
    );
    expect(find.text('每月房租'), findsNothing);
    expect(find.byKey(const ValueKey('linked-plan-load-more')), findsNothing);
    await tester.tap(find.byTooltip('关闭'));
    await _settle(tester);
    await tester.tap(find.byTooltip('返回'));
    await _settle(tester);

    // 流水详情的关联计划同样不列周期期次。
    await tester.tap(find.text('打开流水详情'));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('txn-plan-link')));
    await _settle(tester);
    expect(
      find.byKey(ValueKey('plan-node-option:${budget.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('plan-node-option:${occurrence.nodeId}')),
      findsNothing,
    );
    expect(find.text('每月房租'), findsNothing);
    await tester.tapAt(const Offset(20, 60));
    await _settle(tester);
    await tester.tap(find.byTooltip('关闭'));
    await _settle(tester);

    // 核销待还：周期计划期次仍在候选里，可以核销。
    await tester.tap(find.text('打开核销'));
    await _settle(tester);
    expect(find.text('核销待还'), findsOneWidget);
    // 同一周期规则的各期次合成一个对象（标题是规则名）。
    expect(find.text('每月房租'), findsOneWidget);
    // 点对象：按金额自动匹配，期次条目展开并进入选中态。
    await tester.tap(find.text('每月房租'));
    await _settle(tester);
    expect(
      find.byKey(ValueKey('write-off-item-${occurrence.nodeId}')),
      findsOneWidget,
    );
  });
}
