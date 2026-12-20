import 'dart:io';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_funding.dart';
import 'package:flowledger/domain/projection/ledger_projection.dart';
import 'package:flowledger/infra/store/sqlite_projection_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late SqliteProjectionStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('flowledger-projection');
    store = SqliteProjectionStore(
      file: File('${directory.path}${Platform.pathSeparator}projection.sqlite3'),
    );
  });

  tearDown(() async {
    await store.close();
    directory.deleteSync(recursive: true);
  });

  test('投影保存后可以原子读回，清除后为空', () async {
    expect(await store.load(), isNull);
    final at = DateTime.utc(2026, 12, 20, 10);
    final projection = LedgerStateProjection.fromParts(
      metadata: ProjectionMetadata(appliedOpSeq: 7, projectionVersion: LedgerStateProjection.projectionVersion),
      txns: [
        ProjectedTxn(
          id: 'txn:1',
          accountId: 'acct:1',
          amountCents: 1200,
          direction: Direction.outflow,
          flow: FlowKind.expense,
          status: TxnStatus.ok,
          occurredAt: at,
          recordedAt: at,
          lifecycle: ProjectionEntityStatus.active,
        ),
      ],
      plans: const [],
      settlements: [
        ProjectedPlanSettlement(
          id: 'settlement:1',
          nodeId: 'plan:1',
          txnId: 'txn:1',
          amountCents: 1200,
          kind: PlanSettlementKind.expensePaid,
          occurredAt: at,
          recordedAt: at,
          status: ProjectionEntityStatus.active,
        ),
      ],
    );

    await store.save(projection);
    final restored = await store.load();
    expect(restored, isNotNull);
    expect(restored!.metadata.appliedOpSeq, 7);
    expect(restored.txnById('txn:1')?.amountCents, 1200);
    expect(restored.effectivePaidCentsOf('plan:1'), 1200);

    await store.clear();
    expect(await store.load(), isNull);
  });

  test('投影版本不匹配时要求事件重建', () async {
    final at = DateTime.utc(2026, 12, 20, 10);
    final projection = LedgerStateProjection.fromParts(
      metadata: const ProjectionMetadata(appliedOpSeq: 1, projectionVersion: 999),
      txns: const [],
      plans: const [],
      settlements: const [],
    );
    await store.save(projection);
    expect(await store.load(), isNull);
  });
}
