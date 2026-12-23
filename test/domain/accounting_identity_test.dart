import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/rules/report.dart';

import '../support/accounting_identity_samples.dart';

void main() {
  test('存量恒等式：净资产 = 资金池 + 信用溢缴款 + 可收回应收 − 信用欠款 − 对外应付', () {
    final view = sampleBalanceSheet(
      estimatedLossCents: 5000,
    );

    expect(
      view.netWorthCents,
      view.fundsBalanceCents +
          view.creditBalanceAssetsCents +
          view.recoverableReceivablesCents -
          view.liabilitiesCents -
          view.externalPayablesCents,
    );
    expect(
      view.netWorthCents,
      view.totalAssetsCents - view.totalLiabilitiesCents,
    );
    expect(view.netWorthCents, 135000);
  });

  test('逐笔资金池恒等式：ΔP = PoolCashFlow 各项合计', () {
    for (final entry in singleLegScenarios.entries) {
      final effects = txnEffectsOf(entry.value);
      expect(
        effects.poolDeltaCents,
        PoolCashFlow.fromEffects(effects).netCents,
        reason: entry.key,
      );
    }
  });

  test('余额校准例外：不动收支，只进资金池', () {
    final effects = txnEffectsOf(calibrationTxn);
    expect(effects.poolDeltaCents, 8000);
    expect(effects.economicIncomeCents, 0);
    expect(effects.economicExpenseCents, 0);
    expect(PoolCashFlow.fromEffects(effects).netCents, 0);
  });

  test('业务组恒等式：Δ净资产 = 经济收入 − 经济支出', () {
    for (final entry in businessScenarios.entries) {
      final effects = TxnEffects.combine(entry.value.map(txnEffectsOf));
      final netWorthMove =
          effects.poolDeltaCents +
          effects.claimDeltaCents -
          effects.debtDeltaCents;
      expect(
        netWorthMove,
        effects.economicIncomeCents - effects.economicExpenseCents,
        reason: entry.key,
      );
    }
  });

  test('预计损失重估只改变净资产，不进收支报表，属于调整项', () {
    final before = sampleBalanceSheet(estimatedLossCents: 0);
    final after = sampleBalanceSheet(estimatedLossCents: 5000);
    final period = ReportPeriod.covering(DateTime(2026, 12), ReportPeriodUnit.month);
    final report = buildLedgerReport(after, period);

    expect(before.netWorthCents - after.netWorthCents, 5000);
    expect(report.incomeCents, 0);
    expect(report.expenseCents, 0);
  });
}
