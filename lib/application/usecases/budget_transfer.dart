import '../../domain/model/budget_transfer.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 预算池调拨：transfer 正式转移，borrow 临时借调。
/// borrow 会作为 open 记录一直挂着，直到用户结清或豁免。
final class BudgetTransferUseCase {
  const BudgetTransferUseCase({required this.session});

  final LedgerSession session;

  Future<String> add({
    required String fromBudgetId,
    required String toBudgetId,
    required int amountCents,
    required DateTime occurredAt,
    required BudgetTransferSemantics semantics,
    String? note,
  }) async {
    if (amountCents <= 0) {
      throw ArgumentError.value(amountCents, 'amountCents', '调拨金额必须大于 0');
    }
    if (fromBudgetId == toBudgetId) {
      throw ArgumentError('调拨源和目标不能是同一个预算');
    }
    late String transferId;
    await session.run((tx) async {
      tx.append((id, now) {
        transferId = id;
        return BudgetTransferAdded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          transferId: id,
          fromBudgetId: fromBudgetId,
          toBudgetId: toBudgetId,
          amountCents: amountCents,
          occurredAt: occurredAt,
          semantics: semantics,
          note: note,
        );
      });
    });
    return transferId;
  }

  /// 结清一笔借调：生成一条反向转移，并把原借调标记为 settled。
  Future<void> settle({
    required String transferId,
    required DateTime occurredAt,
  }) async {
    final record = _requireOpenBorrow(transferId);
    // 反向转移：原 borrow 的 to 池还钱给 from 池。
    final viaTransferId = await add(
      fromBudgetId: record.toBudgetId,
      toBudgetId: record.fromBudgetId,
      amountCents: record.amountCents,
      occurredAt: occurredAt,
      semantics: BudgetTransferSemantics.transfer,
      note: '结清借调 ${record.id}',
    );
    await session.run((tx) async {
      tx.append(
        (id, now) => BudgetTransferSettled(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          transferId: transferId,
          viaTransferId: viaTransferId,
        ),
      );
    });
  }

  /// 豁免一笔借调：源池不指望补回，直接核销。
  Future<void> forgive(String transferId) async {
    _requireOpenBorrow(transferId);
    await session.run((tx) async {
      tx.append(
        (id, now) => BudgetTransferForgiven(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          transferId: transferId,
        ),
      );
    });
  }

  BudgetTransferRecord _requireOpenBorrow(String transferId) {
    final record = session.budgetTransfers.byId(transferId);
    if (record == null) {
      throw ArgumentError.value(transferId, 'transferId', '调拨单不存在');
    }
    if (!record.isOpenBorrow) {
      throw ArgumentError.value(
        transferId,
        'transferId',
        '只有 open 状态的借调单可以结清或豁免',
      );
    }
    return record;
  }
}
