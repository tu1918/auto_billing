import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 手动改一笔流水的收支状态、账户或对方。每项写一条字段锁，
/// 派生层最后应用，所以能推翻自动分类与自动配对给出的结果。
final class EditTxnUseCase {
  const EditTxnUseCase({required this.session});

  final LedgerSession session;

  /// 用户能选的收支状态：支出、收入、不计入。
  static const manualFlows = {
    FlowKind.expense,
    FlowKind.income,
    FlowKind.excluded,
  };

  Future<void> call({
    required String txnId,
    FlowKind? flow,
    String? accountId,
    String? counterparty,
  }) async {
    final id = txnId.trim();
    if (id.isEmpty) throw ArgumentError('缺少流水');
    if (flow == null && accountId == null && counterparty == null) {
      throw ArgumentError('没有要修改的字段');
    }
    if (flow != null && !manualFlows.contains(flow)) {
      throw ArgumentError('状态只能是支出、收入或不计入');
    }

    final account = accountId?.trim();
    if (accountId != null && account!.isEmpty) {
      throw ArgumentError('缺少账户');
    }
    if (account != null &&
        !session.view.accounts.any((item) => item.id == account)) {
      throw ArgumentError('账户不存在');
    }
    final party = counterparty?.trim();
    final lockedFlow = flow;
    final lockedAccount = account;
    final lockedParty = party;

    await session.run((tx) async {
      void lock(String field, Object? value) {
        tx.append(
          (opId, now) => FieldLocked(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            txnId: id,
            field: field,
            value: value,
          ),
        );
      }

      if (lockedFlow != null) lock('flow', lockedFlow.name);
      if (lockedAccount != null) lock('accountId', lockedAccount);
      if (lockedParty != null) lock('counterparty', lockedParty);
    });
  }
}
