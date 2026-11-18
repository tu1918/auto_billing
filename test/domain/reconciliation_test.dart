import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

TxnDraft draft({
  required int row,
  required int amount,
  required DateTime at,
  String externalId = '',
}) => TxnDraft(
  accountHint: '零钱',
  occurredAt: at,
  amountCents: amount,
  direction: Direction.outflow,
  counterparty: '便利店',
  description: '矿泉水',
  externalId: externalId.isEmpty ? null : externalId,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: row,
  timeExplicit: true,
);

RawCaptured raw(String id, CaptureKind kind) => RawCaptured(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  source: kind,
  payload: '',
  occurredAt: t0,
  meta: const {},
);

Parsed parsed(String id, String rawId, List<TxnDraft> drafts) => Parsed(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  rawId: rawId,
  parserVersion: 1,
  drafts: drafts,
  issues: const [],
);

ImportBatchRecorded batch({
  required List<int> pendingRows,
}) => ImportBatchRecorded(
  id: 'batch-op',
  deviceId: 'dev',
  recordedAt: t0,
  batchId: 'batch:wechat:digest',
  source: CaptureKind.csvWechat,
  rangeStart: DateTime(2026, 11, 1),
  rangeEnd: DateTime(2026, 11, 30),
  rows: 1,
  newTxns: 1,
  merged: 0,
  issues: 0,
  rejectedReason: null,
  rawId: 'raw:bill',
  pendingRows: pendingRows,
);

List<Op> baseOps() => [
  raw('raw:page', CaptureKind.wechatPage),
  parsed('page', 'raw:page', [
    draft(
      row: 0,
      amount: 1200,
      at: t0.add(const Duration(minutes: 1)),
      externalId: 'ORDER-1',
    ),
  ]),
  raw('raw:bill', CaptureKind.csvWechat),
  parsed('bill', 'raw:bill', [
    draft(row: 1, amount: 1200, at: t0, externalId: 'TXN-1'),
  ]),
  batch(pendingRows: const [1]),
];

void main() {
  test('R-01 待对账行生成导入批次待办，并带同额候选', () {
    final view = derive(fold(baseOps()));

    final todo = view.reconciliationTodos.singleWhere(
      (item) => item.kind == ReconciliationTodoKind.importBatch,
    );
    expect(todo.id, contains('batch:wechat:digest'));
    expect(todo.rows, hasLength(1));
    expect(todo.rows.single.txnId, 'txn:raw:bill:1');
    expect(todo.rows.single.candidateTxnIds, ['txn:raw:page:0']);
    expect(todo.batchId, 'batch:wechat:digest');
    expect(todo.totalCount, 1);
  });

  test('R-02 确认合并后批次待办消失', () {
    final view = derive(
      fold([
        ...baseOps(),
        TxnMergeConfirmed(
          id: 'merge-1',
          deviceId: 'dev',
          recordedAt: t0,
          txnIds: const ['txn:raw:bill:1', 'txn:raw:page:0'],
          keepTxnId: 'txn:raw:page:0',
        ),
      ]),
    );

    expect(
      view.reconciliationTodos.where(
        (item) => item.kind == ReconciliationTodoKind.importBatch,
      ),
      isEmpty,
    );
  });

  test('R-03 判定不是同一笔后批次待办消失', () {
    final view = derive(
      fold([
        ...baseOps(),
        TxnMergeRejected(
          id: 'reject-1',
          deviceId: 'dev',
          recordedAt: t0,
          txnIds: const ['txn:raw:bill:1', 'txn:raw:page:0'],
        ),
      ]),
    );

    expect(
      view.reconciliationTodos.where(
        (item) => item.kind == ReconciliationTodoKind.importBatch,
      ),
      isEmpty,
    );
  });

  test('R-06 删除待对账行后待办消失，恢复后重新出现', () {
    final deleted = derive(
      fold([
        ...baseOps(),
        TxnDeleted(
          id: 'delete-1',
          deviceId: 'dev',
          recordedAt: t0,
          txnId: 'txn:raw:bill:1',
        ),
      ]),
    );
    expect(
      deleted.reconciliationTodos.where(
        (item) => item.kind == ReconciliationTodoKind.importBatch,
      ),
      isEmpty,
    );

    final restored = derive(
      fold([
        ...baseOps(),
        TxnDeleted(
          id: 'delete-1',
          deviceId: 'dev',
          recordedAt: t0,
          txnId: 'txn:raw:bill:1',
        ),
        TxnRestored(
          id: 'restore-1',
          deviceId: 'dev',
          recordedAt: t0,
          txnId: 'txn:raw:bill:1',
        ),
      ]),
    );
    expect(
      restored.reconciliationTodos.where(
        (item) => item.kind == ReconciliationTodoKind.importBatch,
      ),
      hasLength(1),
    );
  });

  test('R-07 拆开已合并的组后待对账行重新出现', () {
    final patched = derive(
      fold([
        ...baseOps(),
        TxnMergeConfirmed(
          id: 'merge-1',
          deviceId: 'dev',
          recordedAt: t0,
          txnIds: const ['txn:raw:bill:1', 'txn:raw:page:0'],
          keepTxnId: 'txn:raw:page:0',
        ),
        TxnMergeSplit(
          id: 'split-1',
          deviceId: 'dev',
          recordedAt: t0,
          txnIds: const ['txn:raw:bill:1', 'txn:raw:page:0'],
        ),
      ]),
    );

    expect(
      patched.reconciliationTodos.where(
        (item) => item.kind == ReconciliationTodoKind.importBatch,
      ),
      hasLength(1),
    );
  });

  test('R-05 已被自动合并吸收的待对账行不再进待办', () {
    final view = derive(
      fold([
        raw('raw:page', CaptureKind.wechatPage),
        parsed('page', 'raw:page', [
          draft(row: 0, amount: 1200, at: t0, externalId: 'ORDER-1'),
        ]),
        raw('raw:bill', CaptureKind.csvWechat),
        parsed('bill', 'raw:bill', [
          draft(row: 1, amount: 1200, at: t0, externalId: 'TXN-1'),
        ]),
        batch(pendingRows: const [1]),
      ]),
    );

    expect(
      view.reconciliationTodos.where(
        (item) => item.kind == ReconciliationTodoKind.importBatch,
      ),
      isEmpty,
    );
  });

  test('R-04 账单覆盖区间里的空白日生成 gap 待办', () {
    final view = derive(fold(baseOps()));

    final gaps = view.reconciliationTodos.where(
      (item) => item.kind == ReconciliationTodoKind.gap,
    );
    expect(gaps, isNotEmpty);
    expect(gaps.every((item) => item.day != null), isTrue);
  });
}
