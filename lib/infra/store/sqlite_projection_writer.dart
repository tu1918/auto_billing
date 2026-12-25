import 'package:sqlite3/sqlite3.dart';

import '../../domain/projection/ledger_projection.dart';

/// 将核心投影写入正规化表。调用方负责开启和提交外层事务。
final class SqliteProjectionWriter {
  const SqliteProjectionWriter();

  void replace(Database db, LedgerStateProjection projection) {
    for (final table in const [
      'plan_settlement_path_nodes',
      'plan_node_closure',
      'plan_settlement_current',
      'plan_current',
      'txn_current',
      'projection_meta',
    ]) {
      db.execute('DELETE FROM $table');
    }

    final insertTxn = db.prepare('''
      INSERT INTO txn_current(
        id, account_id, amount_cents, direction, flow, status,
        occurred_at, recorded_at, lifecycle, deleted_at, survivor_txn_id
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    for (final txn in projection.txns) {
      insertTxn.execute([
        txn.id,
        txn.accountId,
        txn.amountCents,
        txn.direction.name,
        txn.flow.name,
        txn.status.name,
        txn.occurredAt.toIso8601String(),
        txn.recordedAt.toIso8601String(),
        txn.lifecycle.name,
        txn.deletedAt?.toIso8601String(),
        txn.survivorTxnId,
      ]);
    }

    final insertPlan = db.prepare('''
      INSERT INTO plan_current(
        id, parent_id, title, direction, amount_cents,
        period_start, period_end, lifecycle
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    for (final plan in projection.plans) {
      insertPlan.execute([
        plan.id,
        plan.parentId,
        plan.title,
        plan.direction.name,
        plan.amountCents,
        plan.periodStart.toIso8601String(),
        plan.periodEnd?.toIso8601String(),
        plan.lifecycle.name,
      ]);
    }

    final insertSettlement = db.prepare('''
      INSERT INTO plan_settlement_current(
        id, plan_id, txn_id, amount_cents, kind,
        occurred_at, recorded_at, status
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    final insertPath = db.prepare('''
      INSERT INTO plan_settlement_path_nodes(settlement_id, node_id, position)
      VALUES (?, ?, ?)
    ''');
    for (final settlement in projection.settlements) {
      insertSettlement.execute([
        settlement.id,
        settlement.nodeId,
        settlement.txnId,
        settlement.amountCents,
        settlement.kind.name,
        settlement.occurredAt.toIso8601String(),
        settlement.recordedAt.toIso8601String(),
        settlement.status.name,
      ]);
      final seen = <String>{};
      var position = 0;
      for (final nodeId in settlement.path) {
        if (!seen.add(nodeId)) continue;
        insertPath.execute([settlement.id, nodeId, position++]);
      }
    }

    final plansById = {for (final plan in projection.plans) plan.id: plan};
    final insertClosure = db.prepare('''
      INSERT INTO plan_node_closure(ancestor_id, descendant_id, depth)
      VALUES (?, ?, ?)
    ''');
    for (final plan in projection.plans) {
      final seen = <String>{};
      ProjectedPlan? current = plan;
      var depth = 0;
      while (current != null && seen.add(current.id)) {
        insertClosure.execute([current.id, plan.id, depth++]);
        current = current.parentId == null ? null : plansById[current.parentId];
      }
    }

    db.execute(
      '''
        INSERT INTO projection_meta(
          singleton, applied_op_seq, projection_version, status
        ) VALUES (1, ?, ?, 'ready')
      ''',
      [projection.metadata.appliedOpSeq, projection.metadata.projectionVersion],
    );
  }
}
