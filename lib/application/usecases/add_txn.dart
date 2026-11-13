import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';
import 'edit_txn.dart';

/// 手动补记一笔账单里没有的流水。账户写法原样写入证据，派生层负责
/// 归一与建号；账户不存在时会以未认领状态出现。
///
/// 可以同时补记一笔自己账户之间的资金转移，两笔在同一个事务里写入。
final class AddTxnUseCase {
  const AddTxnUseCase({required this.session});

  final LedgerSession session;

  Future<void> call({
    required String accountHint,
    required int amountCents,
    required FlowKind flow,
    required Direction direction,
    required DateTime occurredAt,
    String counterparty = '',
    String description = '',
    String? transferFromAccountHint,
    String? transferToAccountHint,
    int? transferAmountCents,
    bool transferNeedsRepay = false,
  }) async {
    final hint = accountHint.trim();
    if (hint.isEmpty) throw ArgumentError('账户不能为空');
    if (amountCents <= 0) throw ArgumentError('金额必须大于 0');
    if (flow != FlowKind.transfer &&
        !EditTxnUseCase.manualFlows.contains(flow)) {
      throw ArgumentError('状态只能是支出、收入、不计入或资金转移');
    }

    final fromHint = transferFromAccountHint?.trim();
    final toHint = transferToAccountHint?.trim();
    final transferAmount = transferAmountCents;
    final hasTransfer =
        fromHint != null || toHint != null || transferAmount != null;
    if (hasTransfer) {
      if (fromHint == null || fromHint.isEmpty) {
        throw ArgumentError('资金转移需要选择转出账户');
      }
      if (toHint == null || toHint.isEmpty) {
        throw ArgumentError('资金转移需要选择转入账户');
      }
      if (fromHint == toHint) {
        throw ArgumentError('资金转移的转出与转入不能是同一个账户');
      }
      if (transferAmount == null || transferAmount <= 0) {
        throw ArgumentError('资金转移金额必须大于 0');
      }
    }

    if (flow == FlowKind.transfer) {
      if (!hasTransfer) throw ArgumentError('资金转移需要选择转出与转入账户');
      await session.run((tx) async {
        tx.append(
          (id, now) => TransferAdded(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            fromAccountHint: fromHint!,
            toAccountHint: toHint!,
            amountCents: transferAmount!,
            occurredAt: occurredAt,
            needsRepay: transferNeedsRepay,
          ),
        );
      });
      return;
    }

    final resolvedDirection = switch (flow) {
      FlowKind.income => Direction.inflow,
      FlowKind.expense => Direction.outflow,
      _ => direction,
    };

    await session.run((tx) async {
      tx.append(
        (id, now) => TxnAdded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountHint: hint,
          occurredAt: occurredAt,
          amountCents: amountCents,
          direction: resolvedDirection,
          flow: flow,
          counterparty: counterparty.trim(),
          description: description.trim(),
        ),
      );

      if (fromHint != null && toHint != null && transferAmount != null) {
        tx.append(
          (id, now) => TransferAdded(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            fromAccountHint: fromHint,
            toAccountHint: toHint,
            amountCents: transferAmount,
            occurredAt: occurredAt,
            needsRepay: transferNeedsRepay,
          ),
        );
      }
    });
  }
}
