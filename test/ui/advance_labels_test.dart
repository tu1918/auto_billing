import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/ui/advance_labels.dart';

void main() {
  test('往来流水结清后统一标出已结清，结算流水也带状态', () {
    expect(
      advanceFlowLabel(
        AdvanceRole.origin,
        AdvanceKind.reimbursement,
        AdvanceState.settled,
      ),
      '垫付 · 已结清',
    );
    expect(
      advanceFlowLabel(
        AdvanceRole.settlement,
        AdvanceKind.reimbursement,
        AdvanceState.settled,
      ),
      '收回 · 已结清',
    );
    expect(
      advanceFlowLabel(
        AdvanceRole.settlement,
        AdvanceKind.debt,
        AdvanceState.settled,
      ),
      '还款 · 已结清',
    );
    expect(
      advanceFlowLabel(
        AdvanceRole.settlement,
        AdvanceKind.debt,
        AdvanceState.partiallySettled,
      ),
      '还款 · 部分',
    );
    expect(
      advanceFlowLabel(
        AdvanceRole.origin,
        AdvanceKind.loan,
        AdvanceState.partiallySettled,
      ),
      '借出 · 部分收回',
    );
  });
}
