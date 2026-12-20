import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';

final _start = DateTime(2026, 12, 20, 17, 13, 30);

List<Op> _capture(
  String suffix,
  DateTime at, {
  String counterparty = '某收款方',
  String description = '支付凭证',
  DateTime? occurredAt,
  int amountCents = 4753,
  List<int> amountCandidatesCents = const [],
  String? externalId = 'order-47.53',
}) => [
  RawCaptured(
    id: 'raw-$suffix',
    deviceId: 'dev',
    recordedAt: at,
    source: CaptureKind.alipayPage,
    payload: '支付成功 ¥12.00',
    occurredAt: at,
    meta: const {'manual': 'true'},
  ),
  Parsed(
    id: 'parsed-$suffix',
    deviceId: 'dev',
    recordedAt: at,
    rawId: 'raw-$suffix',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '支付宝余额',
        occurredAt: occurredAt ?? at,
        amountCents: amountCents,
        amountCandidatesCents: amountCandidatesCents,
        direction: Direction.outflow,
        counterparty: counterparty,
        description: description,
        externalId: externalId,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 0,
      ),
    ],
    issues: const [],
  ),
];

void main() {
  test('删除后重新识别是全新待入账，不继承已复核和手动字段', () {
    final first = _capture('a', _start);
    final txnId = derive(fold(first)).txnsOf().single.id;
    final decided = [
      ...first,
      TxnReviewCompleted(
        id: 'review-a',
        deviceId: 'dev',
        recordedAt: _start.add(const Duration(seconds: 10)),
        txnId: txnId,
      ),
      FieldLocked(
        id: 'lock-category',
        deviceId: 'dev',
        recordedAt: _start.add(const Duration(seconds: 11)),
        txnId: txnId,
        field: 'categoryId',
        value: 'cat:expense.transport.taxi',
      ),
      FieldLocked(
        id: 'lock-counterparty',
        deviceId: 'dev',
        recordedAt: _start.add(const Duration(seconds: 11)),
        txnId: txnId,
        field: 'counterparty',
        value: '旧收款方',
      ),
      FieldLocked(
        id: 'lock-description',
        deviceId: 'dev',
        recordedAt: _start.add(const Duration(seconds: 11)),
        txnId: txnId,
        field: 'description',
        value: '旧描述',
      ),
      TxnDeleted(
        id: 'delete-a',
        deviceId: 'dev',
        recordedAt: _start.add(const Duration(seconds: 20)),
        txnId: txnId,
      ),
      ..._capture('b', _start.add(const Duration(seconds: 30))),
    ];

    final view = derive(fold(decided));
    final review = view.captureReviewTxns;

    expect(view.txnsOf(), hasLength(1));
    expect(review, hasLength(1));
    expect(review.single.needsReview, isTrue);
    expect(review.single.categoryId, isNull);
    expect(review.single.counterparty, '某收款方');
    expect(review.single.description, '支付凭证');
  });

  test('删除后由新证据复活的合并组，新的复核和金额选择必须生效', () {
    // 先截到服务消息（old），删除后另一张更早发生的账单详情（detail）到达。
    // 两条原文合并到 detail 这个 survivor，old 的删除记录仍指向同一合并组。
    final old = _capture(
      'old',
      _start,
      occurredAt: _start.add(const Duration(seconds: 30)),
      amountCents: 0,
      amountCandidatesCents: const [200, 180],
      externalId: null,
    );
    final oldTxnId = derive(fold(old)).txnsOf().single.id;
    final detail = _capture(
      'detail',
      _start.add(const Duration(seconds: 10)),
      occurredAt: _start,
      amountCents: 0,
      amountCandidatesCents: const [180, 200],
      externalId: null,
    );
    final ops = <Op>[
      ...old,
      TxnDeleted(
        id: 'delete-old',
        deviceId: 'dev',
        recordedAt: _start.add(const Duration(seconds: 5)),
        txnId: oldTxnId,
      ),
      ...detail,
    ];

    final pending = derive(fold(ops));
    expect(pending.txnsOf(), hasLength(1));
    expect(pending.captureReviewTxns, hasLength(1));
    final visibleId = pending.captureReviewTxns.single.id;

    ops.addAll([
      FieldLocked(
        id: 'select-amount',
        deviceId: 'dev',
        recordedAt: _start.add(const Duration(seconds: 20)),
        txnId: visibleId,
        field: 'amountCents',
        value: 180,
      ),
      TxnReviewCompleted(
        id: 'review-detail',
        deviceId: 'dev',
        recordedAt: _start.add(const Duration(seconds: 20)),
        txnId: visibleId,
      ),
    ]);
    final reviewed = derive(fold(ops));
    expect(reviewed.captureReviewTxns, isEmpty);
    expect(reviewed.txnsOf(), hasLength(1));
    expect(reviewed.txnsOf().single.amountCents, 180);
    expect(reviewed.txnsOf().single.needsReview, isFalse);
  });

  test('删除后没有新证据时视图为空，审计接口仍能看到删除组', () {
    final ops = _capture('a', _start);
    final txnId = derive(fold(ops)).txnsOf().single.id;
    final view = derive(
      fold([
        ...ops,
        TxnDeleted(
          id: 'delete-a',
          deviceId: 'dev',
          recordedAt: _start.add(const Duration(seconds: 20)),
          txnId: txnId,
        ),
      ]),
    );

    expect(view.txnsOf(), isEmpty);
    expect(view.deletedTxns.single.id, txnId);
    expect(view.txnsOf(includeDeleted: true).single.id, txnId);
  });

  test('未删除的已复核组重复截图仍自动并入，不再进待入账', () {
    final view = derive(
      fold([
        ..._capture('a', _start),
        TxnReviewCompleted(
          id: 'review-a',
          deviceId: 'dev',
          recordedAt: _start.add(const Duration(seconds: 10)),
          txnId: 'txn:raw-a:0',
        ),
        ..._capture('b', _start.add(const Duration(seconds: 20))),
      ]),
    );

    expect(view.txnsOf(), hasLength(1));
    expect(view.captureReviewTxns, isEmpty);
    expect(view.txnsOf().single.needsReview, isFalse);
  });

  test('删除和重新识别可以循环，每轮只有一笔待入账', () {
    final ops = _capture('round-0', _start);
    var at = _start;
    for (var round = 1; round <= 3; round++) {
      final txnId = derive(fold(ops)).txnsOf().single.id;
      at = at.add(const Duration(seconds: 10));
      ops.add(
        TxnDeleted(
          id: 'delete-$round',
          deviceId: 'dev',
          recordedAt: at,
          txnId: txnId,
        ),
      );
      at = at.add(const Duration(seconds: 10));
      ops.addAll(_capture('round-$round', at));
    }

    final view = derive(fold(ops));
    expect(view.txnsOf(), hasLength(1));
    expect(view.captureReviewTxns, hasLength(1));
  });

  test('includeDeleted 合并的删除组与专用审计列表一致', () {
    final ops = _capture('a', _start);
    final txnId = derive(fold(ops)).txnsOf().single.id;
    final deleted = derive(
      fold([
        ...ops,
        TxnDeleted(
          id: 'delete-a',
          deviceId: 'dev',
          recordedAt: _start.add(const Duration(seconds: 20)),
          txnId: txnId,
        ),
      ]),
    );

    expect(deleted.deletedTxns.map((txn) => txn.id), [txnId]);
    expect(deleted.txnsOf(includeDeleted: true).single.id, txnId);

    // 复活后这一组不再隐藏，所以没有独立审计行，includeDeleted 也不重复。
    final revived = derive(
      fold([...ops, ..._capture('b', _start.add(const Duration(seconds: 30)))]),
    );
    expect(revived.deletedTxns, isEmpty);
    expect(revived.txnsOf(includeDeleted: true), hasLength(1));
  });
}
