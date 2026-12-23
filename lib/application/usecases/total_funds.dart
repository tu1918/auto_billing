import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 设置用户级默认账户（总资金）的期初基线。
///
/// 没有账户时，总资金 = 基线 + 基线生效时刻之后的无账户流水；有账户时
/// 总资金仍按计入现金池的账户余额合计。空账户模式也可以靠它让规划可用。
final class SetTotalFundsBaselineUseCase {
  const SetTotalFundsBaselineUseCase({required this.session});

  final LedgerSession session;

  Future<String> call({required int amountCents, DateTime? occurredOn}) async {
    if (amountCents < 0) {
      throw ArgumentError.value(amountCents, 'amountCents', '总资金基线不能为负');
    }
    String? createdId;
    await session.run((tx) async {
      tx.append((id, now) {
        createdId = id;
        return TotalFundsBaselineSet(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          amountCents: amountCents,
          occurredOn: occurredOn,
        );
      });
    });
    return createdId!;
  }
}
