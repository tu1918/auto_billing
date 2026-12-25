import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_funding.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_funding.dart';
import 'package:flowledger/domain/projection/ledger_projection.dart';
import 'package:flowledger/infra/store/sqlite_event_store.dart';

final class _Clock implements Clock {
  _Clock(this.value);

  DateTime value;

  @override
  DateTime now() => value;
}

final class _Ids implements IdGen {
  var _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<(LedgerSession, _Clock, SqliteEventStore)> _openSession(
  Directory directory,
  _Clock clock,
  _Ids ids,
) async {
  final store = SqliteEventStore(
    file: File('${directory.path}/ledger.sqlite3'),
    legacyLogFile: File('${directory.path}/absent.jsonl'),
    clock: clock.now,
  );
  final session = LedgerSession(
    store: store,
    projectionStore: store,
    clock: clock,
    idGen: ids,
    deviceId: 'test',
  );
  await session.load();
  return (session, clock, store);
}

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'flowledger_projection_rebuild_',
    );
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('核心投影持久化到正规化表，删除流水后失效并可自动重建', () async {
    final clock = _Clock(DateTime(2026, 11, 22, 12, 1));
    final ids = _Ids();
    final (session, _, store) = await _openSession(directory, clock, ids);
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    await AddTxnUseCase(session: session)(
      accountHint: '日常账户',
      amountCents: 2000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: clock.value,
      description: '午饭',
    );
    final txn = session.view.txnsOf().single;
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 11, 22),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanFundingUseCase(session: session)
        .linkExistingExpense(nodeId: plan.id, txnId: txn.id, amountCents: 2000);
    expect(session.projection.effectivePaidCentsOf(plan.id), 2000);
    final eventCount = await store.version();
    expect(session.projection.metadata.appliedOpSeq, eventCount);

    var db = sqlite3.open('${directory.path}/ledger.sqlite3');
    expect(db.select('SELECT COUNT(*) AS n FROM txn_current').single['n'], 1);
    expect(db.select('SELECT COUNT(*) AS n FROM plan_current').single['n'], 1);
    expect(
      db
          .select('SELECT COUNT(*) AS n FROM plan_settlement_current')
          .single['n'],
      1,
    );
    expect(
      db
          .select('SELECT applied_op_seq, status FROM projection_meta')
          .single['applied_op_seq'],
      eventCount,
    );
    expect(
      db.select('SELECT status FROM projection_meta').single['status'],
      'ready',
    );
    db.dispose();
    await store.close();

    final reopened = await _openSession(directory, clock, ids);
    final second = reopened.$1;
    final secondStore = reopened.$3;
    expect(second.projection.effectivePaidCentsOf(plan.id), 2000);
    await DeleteTxnUseCase(session: second)(txn.id);
    expect(
      second.projection.txnById(txn.id)?.lifecycle,
      ProjectionEntityStatus.deleted,
    );
    expect(second.projection.effectivePaidCentsOf(plan.id), 0);
    final afterDeleteCount = await secondStore.version();
    await secondStore.close();

    db = sqlite3.open('${directory.path}/ledger.sqlite3');
    db.execute("UPDATE projection_meta SET status = 'invalid'");
    db.dispose();

    final rebuilt = await _openSession(directory, clock, ids);
    expect(rebuilt.$1.projection.effectivePaidCentsOf(plan.id), 0);
    expect(rebuilt.$1.projection.metadata.appliedOpSeq, afterDeleteCount);
    await rebuilt.$3.close();
    db = sqlite3.open('${directory.path}/ledger.sqlite3');
    expect(
      db.select('SELECT status FROM projection_meta').single['status'],
      'ready',
    );
    expect(
      db
          .select('SELECT applied_op_seq FROM projection_meta')
          .single['applied_op_seq'],
      afterDeleteCount,
    );
    db.dispose();
  });

  test('历史结算引用已消失流水时写正规化投影不触发外键失败', () async {
    final clock = _Clock(DateTime(2026, 11, 22, 12, 1));
    final ids = _Ids();
    final (session, _, store) = await _openSession(directory, clock, ids);
    final plan = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 5000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 11, 22),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await session.run((tx) async {
      tx.append(
        (opId, now) => PlanFundingSettlementConfirmed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          settlement: PlanSettlementConfirmed(
            id: opId,
            kind: PlanSettlementKind.expensePaid,
            nodeId: plan.id,
            accountId: unassignedAccountId,
            amountCents: 3000,
            occurredOn: DateTime(2026, 11, 23),
            ledgerTxnId: 'txn:missing',
          ),
        ),
      );
    });

    final loaded = await store.load();
    expect(loaded, isNotNull);
    expect(loaded!.txnById('txn:missing'), isNotNull);
    expect(
      loaded.txnById('txn:missing')?.lifecycle,
      ProjectionEntityStatus.deleted,
    );
    expect(loaded.effectivePaidCentsOf(plan.id), 0);
    await store.close();
  });
}
