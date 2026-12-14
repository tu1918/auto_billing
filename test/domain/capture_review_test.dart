import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';

final _at = DateTime(2026, 12, 14, 10, 30);

List<Op> _ops() => [
  RawCaptured(
    id: 'raw-manual',
    deviceId: 'dev',
    recordedAt: _at,
    source: CaptureKind.alipayPage,
    payload: '支付成功 ¥12.00 收款方：便利店',
    occurredAt: _at,
    meta: const {'manual': 'true'},
  ),
  Parsed(
    id: 'parsed-manual',
    deviceId: 'dev',
    recordedAt: _at,
    rawId: 'raw-manual',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '支付宝余额',
        occurredAt: _at,
        amountCents: 1200,
        direction: Direction.outflow,
        counterparty: '便利店',
        description: '支付宝页面',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 0,
      ),
    ],
    issues: const [],
  ),
];

void main() {
  test('手动截图识别流水进入待入账，复核完成后移出', () {
    final pendingView = derive(fold(_ops()));
    expect(pendingView.captureReviewTxns, hasLength(1));
    expect(pendingView.captureReviewTxns.single.needsReview, isTrue);

    final reviewedView = derive(
      fold([
        ..._ops(),
        TxnReviewCompleted(
          id: 'reviewed',
          deviceId: 'dev',
          recordedAt: _at.add(const Duration(minutes: 1)),
          txnId: pendingView.txns.single.id,
        ),
      ]),
    );
    expect(reviewedView.captureReviewTxns, isEmpty);
    expect(reviewedView.txns.single.needsReview, isFalse);
  });

  test('自动采集流水不进入待入账', () {
    final ops = [
      for (final op in _ops())
        if (op is RawCaptured)
          op.copyWith(meta: const {'manual': 'false'})
        else
          op,
    ];
    expect(derive(fold(ops)).captureReviewTxns, isEmpty);
  });
}
