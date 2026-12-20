import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';

final now = DateTime(2026, 11, 10, 12);

TxnDraft draft({
  required DateTime at,
  required int amount,
  Direction direction = Direction.outflow,
  String account = '零钱',
  String description = '',
  String? externalId,
  int row = 1,
}) => TxnDraft(
  accountHint: account,
  occurredAt: at,
  amountCents: amount,
  direction: direction,
  counterparty: '',
  description: description,
  externalId: externalId,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: row,
);

RawCaptured raw(String id, CaptureKind kind) => RawCaptured(
  id: id,
  deviceId: 'dev',
  recordedAt: now,
  source: kind,
  payload: '',
  occurredAt: null,
  meta: const {},
);

Parsed parsed(String rawId, List<TxnDraft> drafts, {int version = 1}) => Parsed(
  id: 'p-$rawId',
  deviceId: 'dev',
  recordedAt: now,
  rawId: rawId,
  parserVersion: version,
  drafts: drafts,
  issues: const [],
);

void main() {
  test('M-01 字段锁把支出改成不计入，退出收支统计但余额照旧', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(at: DateTime(2026, 11, 9, 10), amount: 1200, description: '午饭'),
        ]),
        FieldLocked(
          id: 'lock1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          field: 'flow',
          value: FlowKind.excluded.name,
        ),
      ]),
    );

    final txn = view.txnsOf().single;
    expect(txn.flow, FlowKind.excluded);
    expect(view.expenseCents(DateTime(2026, 11)), 0);
    expect(view.balancesCents['acct:零钱'], -1200);
  });

  test('M-02 字段锁把支出改成收入', () {
    final view = derive(
      fold([
        parsed('r1', [draft(at: DateTime(2026, 11, 9, 10), amount: 1200)]),
        FieldLocked(
          id: 'lock1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          field: 'flow',
          value: FlowKind.income.name,
        ),
      ]),
    );

    expect(view.txnsOf().single.flow, FlowKind.income);
    expect(view.incomeCents(DateTime(2026, 11)), 1200);
    expect(view.expenseCents(DateTime(2026, 11)), 0);
  });

  test('M-03 字段锁跟着合并后的 survivor 走', () {
    final view = derive(
      fold([
        raw('rn', CaptureKind.wechatNotify),
        parsed('rn', [
          draft(at: DateTime(2026, 11, 9, 10), amount: 1200, row: 1),
        ]),
        raw('rc', CaptureKind.csvWechat),
        parsed('rc', [
          draft(at: DateTime(2026, 11, 9, 10, 3), amount: 1200, row: 1),
        ]),
        // 锁在被吸收的那条上，合并后仍然生效。
        FieldLocked(
          id: 'lock1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:rc:1',
          field: 'flow',
          value: FlowKind.excluded.name,
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(1));
    expect(view.txnsOf().single.id, 'txn:rn:1');
    expect(view.txnsOf().single.flow, FlowKind.excluded);
    expect(view.expenseCents(DateTime(2026, 11)), 0);
  });

  test('M-04 手动流水计入支出与余额，账户自动出现且未认领', () {
    final view = derive(
      fold([
        TxnAdded(
          id: 'm1',
          deviceId: 'dev',
          recordedAt: now,
          accountHint: '现金',
          occurredAt: DateTime(2026, 11, 9, 18),
          amountCents: 2550,
          direction: Direction.outflow,
          flow: FlowKind.expense,
          counterparty: '',
          description: '晚饭',
        ),
      ]),
    );

    final txn = view.txnsOf().single;
    expect(txn.id, 'manual:m1');
    expect(txn.accountId, 'acct:现金');
    expect(txn.sources, {TxnSource.manual});
    expect(txn.platforms, {TxnPlatform.manual});
    expect(view.expenseCents(DateTime(2026, 11)), 2550);
    expect(view.balancesCents['acct:现金'], -2550);
    final account = view.accounts.single;
    expect(account.claimed, isFalse);
    expect(view.assetsCents, 0);
  });

  test('M-05 手动流水的「不计入」只留记录，不动余额', () {
    final view = derive(
      fold([
        TxnAdded(
          id: 'm1',
          deviceId: 'dev',
          recordedAt: now,
          accountHint: '现金',
          occurredAt: DateTime(2026, 11, 9, 18),
          amountCents: 5000,
          direction: Direction.inflow,
          flow: FlowKind.excluded,
          counterparty: '',
          description: '朋友还钱',
          affectsBalance: false,
        ),
      ]),
    );

    expect(view.txnsOf().single.flow, FlowKind.excluded);
    expect(view.incomeCents(DateTime(2026, 11)), 0);
    expect(view.expenseCents(DateTime(2026, 11)), 0);
    expect(view.balancesCents['acct:现金'], 0);
  });

  test('M-05b 旧的不计入记录没有 affectsBalance 时仍按方向动余额', () {
    final view = derive(
      fold([
        TxnAdded(
          id: 'm1',
          deviceId: 'dev',
          recordedAt: now,
          accountHint: '现金',
          occurredAt: DateTime(2026, 11, 9, 18),
          amountCents: 5000,
          direction: Direction.inflow,
          flow: FlowKind.excluded,
          counterparty: '',
          description: '朋友还钱',
        ),
      ]),
    );

    expect(view.balancesCents['acct:现金'], 5000);
  });

  test('M-06 确认合并把疑似同一笔塌缩为一笔', () {
    final ops = [
      parsed('r1', [
        draft(at: DateTime(2026, 11, 9, 10), amount: 1200, row: 1),
        draft(at: DateTime(2026, 11, 9, 10, 1), amount: 1200, row: 2),
      ]),
    ];

    final before = derive(fold(ops));
    expect(before.txnsOf(), hasLength(2));
    expect(
      before.pending.where((item) => item.kind == PendingKind.mergeCandidate),
      hasLength(1),
    );

    final after = derive(
      fold([
        ...ops,
        TxnMergeConfirmed(
          id: 'c1',
          deviceId: 'dev',
          recordedAt: now,
          txnIds: const ['txn:r1:1', 'txn:r1:2'],
        ),
      ]),
    );
    expect(after.txnsOf(), hasLength(1));
    expect(after.txnsOf().single.id, 'txn:r1:1');
    expect(
      after.pending.where((item) => item.kind == PendingKind.mergeCandidate),
      isEmpty,
    );
    expect(after.expenseCents(DateTime(2026, 11)), 1200);
  });

  test('M-09 人工合并任意两笔并保留指定的一笔', () {
    final view = derive(
      fold([
        raw('r1', CaptureKind.wechatNotify),
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 10),
            amount: 1200,
            account: '零钱',
            description: '美团订单',
          ),
        ]),
        raw('r2', CaptureKind.csvWechat),
        parsed('r2', [
          draft(
            at: DateTime(2026, 11, 9, 10, 5),
            amount: 1200,
            account: '招商银行储蓄卡',
            description: '美团订单',
          ),
        ]),
        TxnMergeConfirmed(
          id: 'c1',
          deviceId: 'dev',
          recordedAt: now,
          txnIds: const ['txn:r1:1', 'txn:r2:1'],
          keepTxnId: 'txn:r2:1',
        ),
      ]),
    );

    final txn = view.txnsOf().single;
    expect(txn.id, 'txn:r2:1');
    expect(txn.accountId, 'acct:招商银行储蓄卡');
    expect(txn.amountCents, 1200);
    expect(txn.sources, {TxnSource.notify, TxnSource.csv});
    expect(
      view.pending.where((item) => item.kind == PendingKind.mergeCandidate),
      isEmpty,
    );
  });

  test('M-10 人工合并允许保留金额不同的一笔', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(at: DateTime(2026, 11, 9, 10), amount: 1200, description: '午饭'),
        ]),
        parsed('r2', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 1500,
            description: '午饭',
            row: 2,
          ),
        ]),
        TxnMergeConfirmed(
          id: 'c1',
          deviceId: 'dev',
          recordedAt: now,
          txnIds: const ['txn:r1:1', 'txn:r2:2'],
          keepTxnId: 'txn:r2:2',
        ),
      ]),
    );

    final txn = view.txnsOf().single;
    expect(txn.id, 'txn:r2:2');
    expect(txn.amountCents, 1500);
    expect(view.expenseCents(DateTime(2026, 11)), 1500);
  });

  test('M-11 人工合并两个已自动合并的组，不把被吸收的原始流水拆回来', () {
    final view = derive(
      fold([
        raw('a1', CaptureKind.wechatNotify),
        parsed('a1', [draft(at: DateTime(2026, 11, 9, 10), amount: 1200)]),
        raw('a2', CaptureKind.wechatPage),
        parsed('a2', [draft(at: DateTime(2026, 11, 9, 10), amount: 1200)]),
        raw('b1', CaptureKind.wechatNotify),
        parsed('b1', [draft(at: DateTime(2026, 11, 9, 11), amount: 1200)]),
        raw('b2', CaptureKind.wechatPage),
        parsed('b2', [draft(at: DateTime(2026, 11, 9, 11), amount: 1200)]),
        TxnMergeConfirmed(
          id: 'c1',
          deviceId: 'dev',
          recordedAt: now,
          txnIds: const ['txn:a1:1', 'txn:b1:1'],
          keepTxnId: 'txn:b1:1',
        ),
      ]),
    );

    final txn = view.txnsOf().single;
    expect(txn.id, 'txn:b1:1');
    expect(txn.amountCents, 1200);
    expect(txn.sources, {TxnSource.notify, TxnSource.page});
    expect(
      view.pending.where((item) => item.kind == PendingKind.mergeCandidate),
      isEmpty,
    );
  });

  test('M-07 拒绝合并后两笔都保留且不再提示', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(at: DateTime(2026, 11, 9, 10), amount: 1200, row: 1),
          draft(at: DateTime(2026, 11, 9, 10, 1), amount: 1200, row: 2),
        ]),
        TxnMergeRejected(
          id: 'c1',
          deviceId: 'dev',
          recordedAt: now,
          txnIds: const ['txn:r1:1', 'txn:r1:2'],
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(2));
    expect(
      view.pending.where((item) => item.kind == PendingKind.mergeCandidate),
      isEmpty,
    );
    expect(view.expenseCents(DateTime(2026, 11)), 2400);
  });

  test('M-08 同单号金额冲突的组确认也不合并', () {
    final view = derive(
      fold([
        raw('rn', CaptureKind.wechatNotify),
        parsed('rn', [
          draft(
            at: DateTime(2026, 11, 9, 10),
            amount: 1200,
            externalId: 'wx-1',
          ),
        ]),
        raw('rc', CaptureKind.csvWechat),
        parsed('rc', [
          draft(
            at: DateTime(2026, 11, 10, 10),
            amount: 1300,
            externalId: 'wx-1',
          ),
        ]),
        TxnMergeConfirmed(
          id: 'c1',
          deviceId: 'dev',
          recordedAt: now,
          txnIds: const ['txn:rn:1', 'txn:rc:1'],
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(2));
    expect(
      view.pending.where((item) => item.kind == PendingKind.mergeCandidate),
      isEmpty,
    );
  });

  test('M-12 手动资金转移生成两条腿并折叠成一个转账组', () {
    final view = derive(
      fold([
        TransferAdded(
          id: 't1',
          deviceId: 'dev',
          recordedAt: now,
          fromAccountHint: '招商银行储蓄卡',
          toAccountHint: '零钱',
          amountCents: 50000,
          occurredAt: DateTime(2026, 11, 9, 10),
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(2));
    final out = view.txnsOf().firstWhere(
      (txn) => txn.direction == Direction.outflow,
    );
    final incoming = view.txnsOf().firstWhere(
      (txn) => txn.direction == Direction.inflow,
    );
    expect(out.id, 'transfer:t1:out');
    expect(out.accountId, 'acct:招商银行储蓄卡');
    expect(out.flow, FlowKind.transfer);
    expect(out.groupId, 'transfer:t1');
    expect(incoming.id, 'transfer:t1:in');
    expect(incoming.accountId, 'acct:零钱');
    expect(view.groups.single.txnIds, ['transfer:t1:out', 'transfer:t1:in']);
    expect(view.incomeCents(DateTime(2026, 11)), 0);
    expect(view.expenseCents(DateTime(2026, 11)), 0);
    expect(view.balancesCents['acct:招商银行储蓄卡'], -50000);
    expect(view.balancesCents['acct:零钱'], 50000);
  });

  test('M-13 资金转移勾选需要补回后，两侧账户各留一笔待补回', () {
    final view = derive(
      fold([
        TransferAdded(
          id: 't1',
          deviceId: 'dev',
          recordedAt: now,
          fromAccountHint: '招商银行储蓄卡',
          toAccountHint: '零钱',
          amountCents: 50000,
          occurredAt: DateTime(2026, 11, 9, 10),
          needsRepay: true,
        ),
      ]),
    );

    final borrow = view.borrows.single;
    expect(borrow.amountCents, 50000);
    expect(borrow.dueAt, isNull);
    expect(borrow.reason, '资金转移');
    expect(view.borrowPositionsCents['acct:招商银行储蓄卡'], 50000);
    expect(view.borrowPositionsCents['acct:零钱'], -50000);
    expect(view.borrowedOutstandingCents, 50000);
  });

  test('M-15 现有流水标成资金转移并补回，对侧补镜像腿并留欠条', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 10),
            amount: 1200,
            description: '午饭',
            externalId: 'ORDER-1',
          ),
        ]),
        AccountClaimed(
          id: 'c1',
          deviceId: 'dev',
          recordedAt: DateTime(2026, 11, 8),
          accountId: 'acct:银行卡',
          name: '招商银行储蓄卡',
          type: AccountType.bankCard,
          openingBalanceCents: 0,
        ),
        FieldLocked(
          id: 'lock1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          field: 'flow',
          value: FlowKind.transfer.name,
        ),
        TxnTransferMarked(
          id: 'mark1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          fromAccountId: 'acct:零钱',
          toAccountId: 'acct:银行卡',
          needsRepay: true,
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(2));
    final marked = view.txnsOf().singleWhere(
      (txn) => txn.id == 'txn:r1:1',
    );
    expect(marked.flow, FlowKind.transfer);
    final mirror = view.txnsOf().singleWhere((txn) => txn.id != marked.id);
    expect(mirror.accountId, 'acct:银行卡');
    expect(mirror.direction, Direction.inflow);
    expect(mirror.amountCents, 1200);
    expect(mirror.flow, FlowKind.transfer);
    expect(mirror.externalId, 'ORDER-1');
    expect(mirror.description, '午饭');
    expect(mirror.sources, {TxnSource.csv});
    expect(mirror.groupId, marked.groupId);
    expect(view.groups.single.txnIds, containsAll([marked.id, mirror.id]));
    expect(view.expenseCents(DateTime(2026, 11)), 0);
    expect(view.incomeCents(DateTime(2026, 11)), 0);
    expect(view.balancesCents['acct:零钱'], -1200);
    expect(view.balancesCents['acct:银行卡'], 1200);
    final borrow = view.borrows.single;
    expect(borrow.amountCents, 1200);
    expect(borrow.dueAt, isNull);
    expect(borrow.reason, '资金转移');
    expect(view.borrowPositionsCents['acct:零钱'], 1200);
    expect(view.borrowPositionsCents['acct:银行卡'], -1200);
  });

  test('M-15b 对侧已有真实流水时直接成组，不再补镜像腿', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 10),
            amount: 1200,
            description: '午饭',
          ),
          draft(
            at: DateTime(2026, 11, 9, 10),
            amount: 1200,
            direction: Direction.inflow,
            account: '银行卡',
            description: '午饭',
            row: 2,
          ),
        ]),
        FieldLocked(
          id: 'lock1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          field: 'flow',
          value: FlowKind.transfer.name,
        ),
        TxnTransferMarked(
          id: 'mark1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          fromAccountId: 'acct:零钱',
          toAccountId: 'acct:银行卡',
          needsRepay: false,
        ),
      ]),
    );

    expect(view.txnsOf(), hasLength(2));
    final marked = view.txnsOf().singleWhere((txn) => txn.id == 'txn:r1:1');
    final other = view.txnsOf().singleWhere((txn) => txn.id == 'txn:r1:2');
    expect(other.flow, FlowKind.transfer);
    expect(other.groupId, marked.groupId);
    expect(view.groups.single.txnIds, containsAll([marked.id, other.id]));
    expect(view.balancesCents['acct:零钱'], -1200);
    expect(view.balancesCents['acct:银行卡'], 1200);
  });

  test('M-16 补回设置以最后一次标记为准', () {
    final base = [
      parsed('r1', [
        draft(at: DateTime(2026, 11, 9, 10), amount: 1200, description: '午饭'),
      ]),
      FieldLocked(
        id: 'lock1',
        deviceId: 'dev',
        recordedAt: now,
        txnId: 'txn:r1:1',
        field: 'flow',
        value: FlowKind.transfer.name,
      ),
    ];
    TxnTransferMarked mark(String id, bool needsRepay) => TxnTransferMarked(
      id: id,
      deviceId: 'dev',
      recordedAt: now,
      txnId: 'txn:r1:1',
      fromAccountId: 'acct:零钱',
      toAccountId: 'acct:银行卡',
      needsRepay: needsRepay,
    );

    final kept = derive(fold([...base, mark('m1', true), mark('m2', false)]));
    expect(kept.borrows, isEmpty);

    final reopened = derive(
      fold([...base, mark('m1', false), mark('m2', true)]),
    );
    expect(reopened.borrows.single.outstandingCents, 1200);
  });

  test('M-17 流水后来改回支出时补回义务一起失效', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(at: DateTime(2026, 11, 9, 10), amount: 1200, description: '午饭'),
        ]),
        FieldLocked(
          id: 'lock1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          field: 'flow',
          value: FlowKind.transfer.name,
        ),
        TxnTransferMarked(
          id: 'mark1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          fromAccountId: 'acct:零钱',
          toAccountId: 'acct:银行卡',
          needsRepay: true,
        ),
        FieldLocked(
          id: 'lock2',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          field: 'flow',
          value: FlowKind.expense.name,
        ),
      ]),
    );

    expect(view.txnsOf().single.flow, FlowKind.expense);
    expect(view.expenseCents(DateTime(2026, 11)), 1200);
    expect(view.borrows, isEmpty);
    expect(view.borrowPositionsCents, isEmpty);
  });

  test('M-14 删掉资金转移任意一侧，两侧与补回义务一起消失', () {
    final view = derive(
      fold([
        TransferAdded(
          id: 't1',
          deviceId: 'dev',
          recordedAt: now,
          fromAccountHint: '招商银行储蓄卡',
          toAccountHint: '零钱',
          amountCents: 50000,
          occurredAt: DateTime(2026, 11, 9, 10),
          needsRepay: true,
        ),
        TxnDeleted(
          id: 'd1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'transfer:t1:out',
        ),
      ]),
    );

    expect(view.txnsOf(), isEmpty);
    expect(view.groups, isEmpty);
    expect(view.borrows, isEmpty);
  });

  test('M-18 标记转账的转出 / 转入优先，流水方向按声明摆正', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 13, 14, 3),
            amount: 500,
            direction: Direction.outflow,
            account: '支付宝余额',
            description: '支付宝通知',
          ),
        ]),
        FieldLocked(
          id: 'lock1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          field: 'flow',
          value: FlowKind.transfer.name,
        ),
        // 用户声明工行 → 支付宝余额；导入时支付宝这笔是出账，按声明摆正。
        TxnTransferMarked(
          id: 'mark1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
          fromAccountId: 'acct:工商银行储蓄卡(5590)',
          toAccountId: 'acct:支付宝余额',
        ),
      ]),
    );

    final group = view.groups.single;
    expect(group.fromAccountId, 'acct:工商银行储蓄卡(5590)');
    expect(group.toAccountId, 'acct:支付宝余额');
    final bank = view.txnsOf().singleWhere(
      (txn) => txn.accountId == 'acct:工商银行储蓄卡(5590)',
    );
    final alipay = view.txnsOf().singleWhere(
      (txn) => txn.accountId == 'acct:支付宝余额',
    );
    expect(bank.direction, Direction.outflow);
    expect(alipay.direction, Direction.inflow);
    expect(bank.statFlow, FlowKind.expense);
    expect(alipay.statFlow, FlowKind.income);
    expect(bank.countsAsExpense, isFalse);
    expect(bank.countsAsAccountExpense, isTrue);
    expect(alipay.countsAsIncome, isFalse);
    expect(alipay.countsAsAccountIncome, isTrue);
    expect(view.balancesCents['acct:工商银行储蓄卡(5590)'], -500);
    expect(view.balancesCents['acct:支付宝余额'], 500);
    // 行内显示为支出 / 收入，但不计入收支合计。
    expect(view.incomeCents(DateTime(2026, 11)), 0);
    expect(view.expenseCents(DateTime(2026, 11)), 0);
  });
}
