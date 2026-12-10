import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 把一个或多个资金位置合并成一个逻辑账户。合并只写 `AccountMerged` 证据，
/// 派生层负责把流水、注册与欠条重映射到目标账户。
final class MergeAccountsUseCase {
  const MergeAccountsUseCase({required this.session});

  final LedgerSession session;

  Future<void> call({
    required String fromAccountId,
    required String intoAccountId,
  }) => callMany(fromAccountIds: {fromAccountId}, intoAccountId: intoAccountId);

  /// 批量合并多个来源账户到一个保留账户。
  ///
  /// 所有合并证据在同一个账本事务里写入；任何一层写入失败都不会留下
  /// “合并了一半”的中间状态。
  Future<void> callMany({
    required Set<String> fromAccountIds,
    required String intoAccountId,
  }) async {
    final ids = fromAccountIds.map((id) => id.trim()).toSet()..remove('');
    final target = intoAccountId.trim();
    if (ids.isEmpty) return;
    if (target.isEmpty) throw ArgumentError('缺少保留账户');
    if (ids.contains(target)) {
      throw ArgumentError('保留账户不能同时在待合并账户里');
    }
    final liveIds = session.view.accounts
        .where((account) => !account.deleted)
        .map((account) => account.id)
        .toSet();
    if (!liveIds.contains(target)) throw ArgumentError('保留账户不存在');
    final missing = ids.where((id) => !liveIds.contains(id)).toList();
    if (missing.isNotEmpty) throw ArgumentError('待合并账户不存在：${missing.first}');

    await session.run((tx) async {
      for (final fromAccountId in ids) {
        tx.append(
          (id, now) => AccountMerged(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            fromAccountId: fromAccountId,
            intoAccountId: target,
          ),
        );
      }
    });
  }
}
