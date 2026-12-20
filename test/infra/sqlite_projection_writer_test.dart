import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_funding.dart';
import 'package:flowledger/domain/projection/ledger_projection.dart';
import 'package:flowledger/infra/store/sqlite_event_store.dart';

final at = DateTime.utc(2026, 12, 20, 13);

RawCaptured eventOp([String id = 'event']) => RawCaptured(
  id: id,
  deviceId: 'dev',
  recordedAt: at,
  source: CaptureKind.bankSms,
  payload: '原文',
  occurredAt: at,
  meta: const {},
);

LedgerStateProjection sampleProjection({int projectionVersion = 1}) =>
    LedgerStateProjection.fromParts(
      metadata: ProjectionMetadata(
        appliedOpSeq: 1,
        projectionVersion: projectionVersion,
      ),
      txns: [
        ProjectedTxn(
          id: 'txn',
          accountId: 'account',
          amountCents: 1200,
          direction: Direction.outflow,
          flow: FlowKind.expense,
          status: TxnStatus.ok,
          occurredAt: at,
          recordedAt: at,
          lifecycle: ProjectionEntityStatus.active,
        ),
      ],
      plans: [
        ProjectedPlan(
          id: 'parent',
          parentId: null,
          title: '餐饮',
          direction: PlanBudgetDirection.outflow,
          amountCents: 5000,
          periodStart: at,
          periodEnd: at,
          lifecycle: ProjectionEntityStatus.active,
        ),
        ProjectedPlan(
          id: 'child',
          parentId: 'parent',
          title: '午饭',
          direction: PlanBudgetDirection.outflow,
          amountCents: 2000,
          periodStart: at,
          periodEnd: at,
          lifecycle: ProjectionEntityStatus.active,
        ),
      ],
      settlements: [
        ProjectedPlanSettlement(
          id: 'settlement',
          nodeId: 'child',
          txnId: 'txn',
          amountCents: 1200,
          kind: PlanSettlementKind.expensePaid,
          occurredAt: at,
          recordedAt: at,
          status: ProjectionEntityStatus.active,
          path: const ['child', 'parent'],
        ),
      ],
    );

void main() {
  late Directory dir;
  late File dbFile;
  late SqliteEventStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp(
      'flowledger_projection_writer_',
    );
    dbFile = File('${dir.path}/ledger.sqlite3');
    store = SqliteEventStore(
      file: dbFile,
      legacyLogFile: File('${dir.path}/absent.jsonl'),
      clock: () => at,
    );
    await store.append([eventOp()], base: 0);
  });

  tearDown(() async {
    await store.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('正规化表可保存并完整读回，重复写同一 seq 幂等', () async {
    final projection = sampleProjection();
    await store.save(projection);
    await store.save(projection);

    final loaded = await store.load();
    expect(loaded, isNotNull);
    expect(jsonEncode(loaded!.toJson()), jsonEncode(projection.toJson()));
    expect(loaded.effectivePaidCentsOf('parent'), 1200);

    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    expect(db.select('SELECT COUNT(*) AS n FROM txn_current').single['n'], 1);
    expect(db.select('SELECT COUNT(*) AS n FROM plan_current').single['n'], 2);
    expect(
      db
          .select('SELECT COUNT(*) AS n FROM plan_settlement_current')
          .single['n'],
      1,
    );
    expect(
      db.select('SELECT COUNT(*) AS n FROM plan_node_closure').single['n'],
      3,
    );
    expect(
      db
          .select(
            'SELECT ancestor_id, descendant_id, depth FROM plan_node_closure ORDER BY descendant_id, depth',
          )
          .map(
            (row) =>
                '${row['ancestor_id']}:${row['descendant_id']}:${row['depth']}',
          ),
      containsAll(['parent:parent:0', 'child:child:0', 'parent:child:1']),
    );
    expect(
      db
          .select(
            'SELECT settlement_id, node_id, position FROM plan_settlement_path_nodes ORDER BY position',
          )
          .map(
            (row) =>
                '${row['settlement_id']}:${row['node_id']}:${row['position']}',
          ),
      ['settlement:child:0', 'settlement:parent:1'],
    );
    final meta = db.select('SELECT * FROM projection_meta').single;
    expect(meta['applied_op_seq'], 1);
    expect(meta['projection_version'], 1);
    expect(meta['status'], 'ready');
  });

  test('closure 跟随当前计划树，结算历史路径不随节点移动改写', () async {
    final projection = LedgerStateProjection.fromParts(
      metadata: const ProjectionMetadata(appliedOpSeq: 1, projectionVersion: 1),
      txns: [
        ProjectedTxn(
          id: 'txn',
          accountId: 'account',
          amountCents: 1200,
          direction: Direction.outflow,
          flow: FlowKind.expense,
          status: TxnStatus.ok,
          occurredAt: at,
          recordedAt: at,
          lifecycle: ProjectionEntityStatus.active,
        ),
      ],
      plans: [
        ProjectedPlan(
          id: 'old-parent',
          parentId: null,
          title: '旧归属',
          direction: PlanBudgetDirection.outflow,
          amountCents: 5000,
          periodStart: at,
          periodEnd: at,
          lifecycle: ProjectionEntityStatus.active,
        ),
        ProjectedPlan(
          id: 'new-parent',
          parentId: null,
          title: '现归属',
          direction: PlanBudgetDirection.outflow,
          amountCents: 5000,
          periodStart: at,
          periodEnd: at,
          lifecycle: ProjectionEntityStatus.active,
        ),
        ProjectedPlan(
          id: 'child',
          parentId: 'new-parent',
          title: '午饭',
          direction: PlanBudgetDirection.outflow,
          amountCents: 2000,
          periodStart: at,
          periodEnd: at,
          lifecycle: ProjectionEntityStatus.active,
        ),
      ],
      settlements: [
        ProjectedPlanSettlement(
          id: 'settlement',
          nodeId: 'child',
          txnId: 'txn',
          amountCents: 1200,
          kind: PlanSettlementKind.expensePaid,
          occurredAt: at,
          recordedAt: at,
          status: ProjectionEntityStatus.active,
          path: const ['child', 'old-parent'],
        ),
      ],
    );
    await store.save(projection);

    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    expect(
      db
          .select(
            'SELECT ancestor_id FROM plan_node_closure WHERE descendant_id = ?',
            ['child'],
          )
          .map((row) => row['ancestor_id']),
      containsAll(['child', 'new-parent']),
    );
    expect(
      db
          .select(
            'SELECT ancestor_id FROM plan_node_closure WHERE descendant_id = ?',
            ['child'],
          )
          .map((row) => row['ancestor_id']),
      isNot(contains('old-parent')),
    );
    expect(
      db
          .select(
            'SELECT node_id FROM plan_settlement_path_nodes WHERE settlement_id = ? ORDER BY position',
            ['settlement'],
          )
          .map((row) => row['node_id']),
      ['child', 'old-parent'],
    );
  });

  test('投影版本不匹配时拒绝读取并标记 invalid', () async {
    await store.save(sampleProjection(projectionVersion: 999));
    expect(await store.load(), isNull);

    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    expect(
      db.select('SELECT status FROM projection_meta').single['status'],
      'invalid',
    );
  });

  test('投影落后于 events.max(seq) 时不作为可信读模型', () async {
    await store.save(sampleProjection());
    await store.append([eventOp('event-2')], base: 1);
    expect(await store.load(), isNull);

    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    expect(
      db.select('SELECT status FROM projection_meta').single['status'],
      'invalid',
    );
  });
}
