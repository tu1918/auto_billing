import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 手动改一笔流水的收支状态。写一条字段锁，派生层最后应用，
/// 所以能推翻自动分类与自动配对给出的「转账」。
final class SetTxnFlowUseCase {
  const SetTxnFlowUseCase({required this.session});

  final LedgerSession session;

  /// 用户能选的状态：支出、收入、不计入。
  static const manualFlows = {
    FlowKind.expense,
    FlowKind.income,
    FlowKind.excluded,
  };

  Future<void> call({required String txnId, required FlowKind flow}) async {
    if (txnId.trim().isEmpty) throw ArgumentError('缺少流水');
    if (!manualFlows.contains(flow)) {
      throw ArgumentError('状态只能是支出、收入或不计入');
    }

    await session.run((tx) async {
      tx.append(
        (id, now) => FieldLocked(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnId: txnId,
          field: 'flow',
          value: flow.name,
        ),
      );
    });
  }
}
