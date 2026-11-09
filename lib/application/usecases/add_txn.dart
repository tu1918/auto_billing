import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';
import 'set_txn_flow.dart';

/// 手动补记一笔账单里没有的流水。账户写法原样写入证据，派生层负责
/// 归一与建号；账户不存在时会以未认领状态出现。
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
  }) async {
    final hint = accountHint.trim();
    if (hint.isEmpty) throw ArgumentError('账户不能为空');
    if (amountCents <= 0) throw ArgumentError('金额必须大于 0');
    if (!SetTxnFlowUseCase.manualFlows.contains(flow)) {
      throw ArgumentError('状态只能是支出、收入或不计入');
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
    });
  }
}
