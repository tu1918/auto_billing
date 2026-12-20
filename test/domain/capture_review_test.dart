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
          txnId: pendingView.txnsOf().single.id,
        ),
      ]),
    );
    expect(reviewedView.captureReviewTxns, isEmpty);
    expect(reviewedView.txnsOf().single.needsReview, isFalse);
  });

  test('同一笔付款被多次截图识别时，复核可见的那笔就能清掉待入账', () {
    // 两次快捷指令把同一笔付款各识别一次：两条原文会并成一组，
    // 界面上只剩一张待入账卡片。
    final duplicated = [
      RawCaptured(
        id: 'raw-manual-a',
        deviceId: 'dev',
        recordedAt: _at,
        source: CaptureKind.alipayPage,
        payload: '支付成功 ¥12.00',
        occurredAt: _at,
        meta: const {'manual': 'true'},
      ),
      Parsed(
        id: 'parsed-manual-a',
        deviceId: 'dev',
        recordedAt: _at,
        rawId: 'raw-manual-a',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '支付宝余额',
            occurredAt: _at,
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '便利店',
            description: '支付宝页面',
            externalId: 'order-1',
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
          ),
        ],
        issues: const [],
      ),
      RawCaptured(
        id: 'raw-manual-b',
        deviceId: 'dev',
        recordedAt: _at.add(const Duration(seconds: 20)),
        source: CaptureKind.alipayPage,
        payload: '支付成功 ¥12.00',
        occurredAt: _at.add(const Duration(seconds: 20)),
        meta: const {'manual': 'true'},
      ),
      Parsed(
        id: 'parsed-manual-b',
        deviceId: 'dev',
        recordedAt: _at.add(const Duration(seconds: 20)),
        rawId: 'raw-manual-b',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '支付宝余额',
            occurredAt: _at.add(const Duration(seconds: 20)),
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '便利店',
            description: '支付宝页面',
            externalId: 'order-1',
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
          ),
        ],
        issues: const [],
      ),
    ];

    final merged = derive(fold(duplicated));
    // 两条原文并成一组，界面上只有一张待入账卡片。
    expect(merged.txnsOf(), hasLength(1));
    expect(merged.captureReviewTxns, hasLength(1));

    final reviewed = derive(
      fold([
        ...duplicated,
        TxnReviewCompleted(
          id: 'reviewed',
          deviceId: 'dev',
          recordedAt: _at.add(const Duration(minutes: 1)),
          txnId: merged.captureReviewTxns.single.id,
        ),
      ]),
    );
    // 复核可见的那一条之后，剩下的重复记录不该继续把卡片钉住。
    expect(reviewed.captureReviewTxns, isEmpty);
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
