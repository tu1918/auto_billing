import '../../domain/model/draft.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 认领账户：写入一条 AccountClaimed，期初余额以认领时刻为准。
/// 再次认领同一账户会追加新 op，派生层取最新的一条。
final class ClaimAccountUseCase {
  const ClaimAccountUseCase({required this.session});

  final LedgerSession session;

  Future<void> call({
    required String accountId,
    required String name,
    required AccountType type,
    required int openingBalanceCents,
  }) async {
    final trimmed = name.trim();
    if (accountId.trim().isEmpty || trimmed.isEmpty) {
      throw ArgumentError('账户信息不完整');
    }

    await session.run((tx) async {
      tx.append(
        (id, now) => AccountClaimed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountId: accountId,
          name: trimmed,
          type: type,
          openingBalanceCents: openingBalanceCents,
        ),
      );
    });
  }
}
