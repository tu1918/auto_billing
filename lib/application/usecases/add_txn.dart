import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../session/ledger_session.dart';
import 'edit_txn.dart';

/// 手动补记一笔账单里没有的流水。账户写法原样写入证据，派生层负责
/// 归一与建号；账户不存在时会以未注册状态出现。
///
/// 可以同时补记一笔自己账户之间的资金转移，两笔在同一个事务里写入。
final class AddTxnUseCase {
  const AddTxnUseCase({required this.session});

  final LedgerSession session;

  /// 返回新建的手动流水 id；只记资金转移时返回 null。
  Future<String?> call({
    required String? accountHint,
    required int amountCents,
    required FlowKind flow,
    required Direction direction,
    required DateTime occurredAt,
    String counterparty = '',
    String description = '',
    String? categoryId,
    String? transferFromAccountHint,
    String? transferToAccountHint,
    int? transferAmountCents,
    bool transferNeedsRepay = false,
    String? smartRepaymentPlanId,
  }) async {
    final hint = accountHint?.trim() ?? '';
    final smartPlanId = smartRepaymentPlanId?.trim();
    final smartPlan = smartPlanId == null || smartPlanId.isEmpty
        ? null
        : session.smartRepaymentPlans.profileById(smartPlanId);
    if (smartPlanId != null && smartPlanId.isNotEmpty) {
      if (smartPlan == null ||
          smartPlan.archived ||
          smartPlan.direction != SmartRepaymentDirection.payable) {
        throw ArgumentError('智能还款计划不存在或已经停用');
      }
      if (flow != FlowKind.expense) {
        throw ArgumentError('只有消费支出可以记入智能还款计划');
      }
    }
    if (session.config.accountTrackingEnabled &&
        hint.isEmpty &&
        smartPlan == null) {
      throw ArgumentError('账户不能为空');
    }
    if (amountCents <= 0) throw ArgumentError('金额必须大于 0');
    if (flow != FlowKind.transfer &&
        !EditTxnUseCase.manualFlows.contains(flow)) {
      throw ArgumentError('状态只能是支出、收入、不计入或资金转移');
    }

    final category = categoryId?.trim();
    final hasCategory = category != null && category.isNotEmpty;
    if (flow == FlowKind.transfer) {
      if (hasCategory) throw ArgumentError('资金转移不能设置类目');
    } else if (hasCategory) {
      final node = session.view.categories.byId(category);
      if (node == null || session.view.categories.isArchived(category)) {
        throw ArgumentError('类目不存在或已停用');
      }
      final expectedKind = flow == FlowKind.income
          ? CategoryKind.income
          : CategoryKind.expense;
      if (node.kind != expectedKind) {
        throw ArgumentError('类目类型与收支方向不一致');
      }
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
      return null;
    }

    final resolvedDirection = switch (flow) {
      FlowKind.income => Direction.inflow,
      FlowKind.expense => Direction.outflow,
      _ => direction,
    };

    String? createdId;
    await session.run((tx) async {
      tx.append((id, now) {
        createdId = id;
        return TxnAdded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountHint: hint.isEmpty ? null : hint,
          occurredAt: occurredAt,
          amountCents: amountCents,
          direction: resolvedDirection,
          flow: flow,
          counterparty: counterparty.trim(),
          description: description.trim(),
          categoryId: hasCategory ? category : null,
          // 「不计入」只是留一条记录，不参与任何统计，也不动账户余额。
          affectsBalance: flow != FlowKind.excluded,
        );
      });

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
    return createdId;
  }
}
