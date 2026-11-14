import '../../domain/derive.dart' show accountIdOf, canonicalAccountHint;
import '../../domain/model/draft.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 注册或校准账户：写入一条 AccountClaimed，余额以写入时刻为准。
/// 再次调用同一账户会追加新 op，派生层取最新的一条，之前的流水
/// 被吸收进新的基准，不会重复计算。
final class ClaimAccountUseCase {
  const ClaimAccountUseCase({required this.session});

  final LedgerSession session;

  Future<void> call({
    String? accountId,
    required String name,
    required AccountType type,
    required int openingBalanceCents,
  }) async {
    final trimmed = name.trim();
    final resolvedId = accountId == null
        ? accountIdOf(canonicalAccountHint(trimmed))
        : accountId.trim();
    if (resolvedId.isEmpty || trimmed.isEmpty) {
      throw ArgumentError('账户信息不完整');
    }

    await session.run((tx) async {
      tx.append(
        (id, now) => AccountClaimed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountId: resolvedId,
          name: trimmed,
          type: type,
          openingBalanceCents: openingBalanceCents,
        ),
      );
    });
  }
}
