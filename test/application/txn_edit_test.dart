import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/merge_txns.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final t0 = DateTime(2026, 11, 10, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

List<Op> duplicateOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '零钱',
        occurredAt: DateTime(2026, 11, 9, 10),
        amountCents: 1200,
        direction: Direction.outflow,
        counterparty: '',
        description: '午饭',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 1,
      ),
      TxnDraft(
        accountHint: '零钱',
        occurredAt: DateTime(2026, 11, 9, 10, 1),
        amountCents: 1200,
        direction: Direction.outflow,
        counterparty: '',
        description: '午饭',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 2,
      ),
    ],
    issues: const [],
  ),
];

List<Op> singleOutflowOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '零钱',
        occurredAt: DateTime(2026, 11, 9, 10),
        amountCents: 1200,
        direction: Direction.outflow,
        counterparty: '',
        description: '午饭',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 1,
      ),
    ],
    issues: const [],
  ),
];

List<Op> twoAccountOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '零钱',
        occurredAt: DateTime(2026, 11, 9, 10),
        amountCents: 1200,
        direction: Direction.outflow,
        counterparty: '便利店',
        description: '午饭',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 1,
      ),
      TxnDraft(
        accountHint: '银行卡',
        occurredAt: DateTime(2026, 11, 9, 11),
        amountCents: 500,
        direction: Direction.outflow,
        counterparty: '地铁',
        description: '通勤',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 2,
      ),
    ],
    issues: const [],
  ),
];

List<Op> transferPairOps() => [
  Parsed(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t0,
    rawId: 'r1',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '零钱',
        occurredAt: DateTime(2026, 11, 9, 10),
        amountCents: 10000,
        direction: Direction.outflow,
        counterparty: '',
        description: '提现',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 1,
      ),
      TxnDraft(
        accountHint: '招商银行储蓄卡(1234)',
        occurredAt: DateTime(2026, 11, 9, 10, 2),
        amountCents: 10000,
        direction: Direction.inflow,
        counterparty: '',
        description: '微信零钱提现',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 2,
      ),
    ],
    issues: const [],
  ),
];

Future<LedgerSession> sessionWith(List<Op> ops) async {
  final store = MemoryStore();
  await store.append(ops, base: 0);
  final session = LedgerSession(
    store: store,
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

void main() {
  test('待入账确认可同时补充字段并标记复核完成', () async {
    final session = await sessionWith(singleOutflowOps());
    final txn = session.view.txnsOf().single;

    await EditTxnUseCase(session: session)(
      txnId: txn.id,
      accountId: txn.accountId,
      counterparty: '咖啡店',
      description: '早餐咖啡',
      completeReview: true,
    );

    final updated = session.view.txnsOf().single;
    expect(updated.counterparty, '咖啡店');
    expect(updated.description, '早餐咖啡');
    expect(
      session.evidence.decisions.whereType<TxnReviewCompleted>(),
      hasLength(1),
    );
  });

  test('修改流水日期时间写 occurredAt 字段锁并立即生效', () async {
    final session = await sessionWith(singleOutflowOps());
    final txn = session.view.txnsOf().single;
    final changed = DateTime(2026, 11, 8, 9, 45);

    await EditTxnUseCase(session: session)(txnId: txn.id, occurredAt: changed);

    final lock = session.evidence.decisions.whereType<FieldLocked>().single;
    expect(lock.txnId, txn.id);
    expect(lock.field, 'occurredAt');
    expect(lock.value, changed.toIso8601String());
    expect(session.view.txnsOf().single.occurredAt, changed);
  });

  test('A-01 改状态写一条 flow 字段锁并立即生效', () async {
    final session = await sessionWith(duplicateOps());
    final txn = session.view.txnsOf().first;

    await EditTxnUseCase(session: session)(
      txnId: txn.id,
      flow: FlowKind.excluded,
    );

    final lock = session.evidence.decisions.whereType<FieldLocked>().single;
    expect(lock.txnId, txn.id);
    expect(lock.field, 'flow');
    expect(lock.value, 'excluded');
    expect(
      session.view.txnsOf().firstWhere((item) => item.id == txn.id).flow,
      FlowKind.excluded,
    );
  });

  test('A-02 只允许支出、收入、不计入或资金转移', () async {
    final session = await sessionWith(const []);
    await expectLater(
      EditTxnUseCase(session: session)(
        txnId: 'txn:x:1',
        flow: FlowKind.adjustment,
      ),
      throwsArgumentError,
    );
  });

  test('A-03 确认合并后只保留一笔', () async {
    final session = await sessionWith(duplicateOps());
    final ids = [for (final txn in session.view.txnsOf()) txn.id];

    await ConfirmTxnMergeUseCase(session: session)(ids);

    expect(
      session.evidence.decisions.whereType<TxnMergeConfirmed>(),
      hasLength(1),
    );
    expect(session.view.txnsOf(), hasLength(1));
    expect(
      session.view.pending.where(
        (item) => item.kind == PendingKind.mergeCandidate,
      ),
      isEmpty,
    );
  });

  test('A-03b 人工合并记录保留的是哪一笔', () async {
    final session = await sessionWith(duplicateOps());
    final ids = [for (final txn in session.view.txnsOf()) txn.id];
    final keep = ids.last;

    await ConfirmTxnMergeUseCase(session: session)(ids, keepTxnId: keep);

    final decision = session.evidence.decisions
        .whereType<TxnMergeConfirmed>()
        .single;
    expect(decision.keepTxnId, keep);
    expect(session.view.txnsOf().single.id, keep);
  });

  test('A-03c 保留的流水必须在合并组里', () async {
    final session = await sessionWith(duplicateOps());
    final ids = [for (final txn in session.view.txnsOf()) txn.id];

    await expectLater(
      ConfirmTxnMergeUseCase(session: session)(ids, keepTxnId: 'txn:不存在'),
      throwsArgumentError,
    );
  });

  test('A-04 拒绝合并后保留两笔且不再提示', () async {
    final session = await sessionWith(duplicateOps());
    final ids = [for (final txn in session.view.txnsOf()) txn.id];

    await RejectTxnMergeUseCase(session: session)(ids);

    expect(
      session.evidence.decisions.whereType<TxnMergeRejected>(),
      hasLength(1),
    );
    expect(session.view.txnsOf(), hasLength(2));
    expect(
      session.view.pending.where(
        (item) => item.kind == PendingKind.mergeCandidate,
      ),
      isEmpty,
    );
  });

  test('A-05 少于两条流水不能做合并判断', () async {
    final session = await sessionWith(const []);
    await expectLater(
      ConfirmTxnMergeUseCase(session: session)(const ['txn:x:1']),
      throwsArgumentError,
    );
  });

  test('A-06 手动添加流水写入证据并计入视图', () async {
    final session = await sessionWith(const []);

    final createdId = await AddTxnUseCase(session: session)(
      accountHint: '现金',
      amountCents: 2550,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 9, 18),
      description: '晚饭',
    );

    final added = session.evidence.decisions.whereType<TxnAdded>().single;
    expect(added.accountHint, '现金');
    expect(added.direction, Direction.outflow);
    expect(session.view.txnsOf().single.id, 'manual:$createdId');
    expect(session.view.txnsOf().single.description, '晚饭');
    expect(session.view.expenseCents(DateTime(2026, 11)), 2550);
  });

  test('A-06b 手动添加流水可以带类目并按用户归类落库', () async {
    final session = await sessionWith(const []);

    await AddTxnUseCase(session: session)(
      accountHint: '现金',
      amountCents: 2550,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 9, 18),
      description: '午饭',
      categoryId: 'cat:expense.food.lunch',
    );

    final added = session.evidence.decisions.whereType<TxnAdded>().single;
    expect(added.categoryId, 'cat:expense.food.lunch');
    final txn = session.view.txnsOf().single;
    expect(txn.categoryId, 'cat:expense.food.lunch');
    expect(txn.categoryPath, '餐饮 / 午餐');
    expect(txn.categorySource, CategorySource.user);
  });

  test('A-06c 手动流水的类目类型必须与收支一致', () async {
    final session = await sessionWith(const []);

    await expectLater(
      AddTxnUseCase(session: session)(
        accountHint: '现金',
        amountCents: 1000,
        flow: FlowKind.expense,
        direction: Direction.outflow,
        occurredAt: t0,
        categoryId: 'cat:income.salary',
      ),
      throwsArgumentError,
    );
    expect(session.view.txnsOf(), isEmpty);
  });

  test('A-07 收入方向由状态决定，不计入只留记录不动余额', () async {
    final session = await sessionWith(const []);
    final add = AddTxnUseCase(session: session);

    await add(
      accountHint: '现金',
      amountCents: 1000,
      flow: FlowKind.income,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 9, 18),
    );
    await add(
      accountHint: '现金',
      amountCents: 2000,
      flow: FlowKind.excluded,
      direction: Direction.inflow,
      occurredAt: DateTime(2026, 11, 9, 19),
    );

    final added = session.evidence.decisions.whereType<TxnAdded>().toList();
    expect(added[0].direction, Direction.inflow);
    expect(added[1].direction, Direction.inflow);
    expect(added[1].affectsBalance, isFalse);
  });

  test('A-15 手动添加流水可同时记录资金转移', () async {
    final session = await sessionWith(const []);

    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 2550,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 9, 18),
      description: '晚饭',
      transferFromAccountHint: '招商银行储蓄卡',
      transferToAccountHint: '零钱',
      transferAmountCents: 2550,
      transferNeedsRepay: true,
    );

    final transfer = session.evidence.decisions
        .whereType<TransferAdded>()
        .single;
    expect(transfer.fromAccountHint, '招商银行储蓄卡');
    expect(transfer.toAccountHint, '零钱');
    expect(transfer.needsRepay, isTrue);
    expect(session.view.txnsOf(), hasLength(3));
    expect(session.view.groups, hasLength(1));
    expect(session.view.borrows.single.outstandingCents, 2550);
    expect(session.view.expenseCents(DateTime(2026, 11)), 2550);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);
    expect(session.view.balancesCents['acct:招商银行储蓄卡'], -2550);
    expect(session.view.balancesCents['acct:零钱'], 2550 - 2550);
  });

  test('A-20 直接新增资金转移只写两侧流水，不计支出', () async {
    final session = await sessionWith(const []);

    await AddTxnUseCase(session: session)(
      accountHint: '零钱',
      amountCents: 1000,
      flow: FlowKind.transfer,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 9, 18),
      transferFromAccountHint: '招商银行储蓄卡',
      transferToAccountHint: '零钱',
      transferAmountCents: 1000,
      transferNeedsRepay: false,
    );

    expect(session.evidence.decisions.whereType<TxnAdded>(), isEmpty);
    expect(session.evidence.decisions.whereType<TransferAdded>(), hasLength(1));
    expect(session.view.txnsOf(), hasLength(2));
    expect(session.view.groups, hasLength(1));
    expect(session.view.expenseCents(DateTime(2026, 11)), 0);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);
    expect(session.view.balancesCents['acct:招商银行储蓄卡'], -1000);
    expect(session.view.balancesCents['acct:零钱'], 1000);
  });

  test('A-16 资金转移必须两个不同账户且金额大于 0', () async {
    final session = await sessionWith(const []);
    final add = AddTxnUseCase(session: session);

    await expectLater(
      add(
        accountHint: '零钱',
        amountCents: 1000,
        flow: FlowKind.expense,
        direction: Direction.outflow,
        occurredAt: t0,
        transferFromAccountHint: '零钱',
        transferToAccountHint: '零钱',
        transferAmountCents: 1000,
      ),
      throwsArgumentError,
    );
    await expectLater(
      add(
        accountHint: '零钱',
        amountCents: 1000,
        flow: FlowKind.expense,
        direction: Direction.outflow,
        occurredAt: t0,
        transferFromAccountHint: '招商银行储蓄卡',
        transferToAccountHint: '零钱',
        transferAmountCents: 0,
      ),
      throwsArgumentError,
    );
    expect(session.view.txnsOf(), isEmpty);
  });

  test('A-17 已有流水可以改为资金转移并设置补回', () async {
    final session = await sessionWith(twoAccountOps());
    final txn = session.view.txnsOf().firstWhere(
      (item) => item.accountId == 'acct:零钱',
    );

    await EditTxnUseCase(session: session)(
      txnId: txn.id,
      flow: FlowKind.transfer,
      transferFromAccountId: 'acct:零钱',
      transferToAccountId: 'acct:银行卡',
      transferNeedsRepay: true,
    );

    expect(
      session.view.txnsOf().firstWhere((item) => item.id == txn.id).flow,
      FlowKind.transfer,
    );
    final mirror = session.view.txnsOf().singleWhere(
      (item) => item.accountId == 'acct:银行卡' && item.flow == FlowKind.transfer,
    );
    expect(mirror.direction, Direction.inflow);
    expect(mirror.amountCents, 1200);
    expect(session.view.groups.single.txnIds, containsAll([txn.id, mirror.id]));
    // 另一笔「通勤」500 元仍是支出，被改的 1200 元退出收支合计。
    expect(session.view.expenseCents(DateTime(2026, 11)), 500);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);
    expect(session.view.borrows.single.amountCents, 1200);
    expect(session.view.borrowPositionsCents['acct:零钱'], 1200);
    expect(session.view.borrowPositionsCents['acct:银行卡'], -1200);
    expect(
      session.evidence.decisions.whereType<TxnTransferMarked>(),
      hasLength(1),
    );
  });

  test('A-18 取消补回后只保留资金转移状态', () async {
    final session = await sessionWith(twoAccountOps());
    final txn = session.view.txnsOf().firstWhere(
      (item) => item.accountId == 'acct:零钱',
    );
    final edit = EditTxnUseCase(session: session);

    await edit(
      txnId: txn.id,
      flow: FlowKind.transfer,
      transferFromAccountId: 'acct:零钱',
      transferToAccountId: 'acct:银行卡',
      transferNeedsRepay: true,
    );
    expect(session.view.borrows, hasLength(1));

    await edit(
      txnId: txn.id,
      flow: FlowKind.transfer,
      transferFromAccountId: 'acct:零钱',
      transferToAccountId: 'acct:银行卡',
      transferNeedsRepay: false,
    );

    expect(session.view.borrows, isEmpty);
    expect(session.view.borrowPositionsCents, isEmpty);
    expect(
      session.view.txnsOf().firstWhere((item) => item.id == txn.id).flow,
      FlowKind.transfer,
    );
  });

  test('A-19 补回需要两个不同且存在的账户', () async {
    final session = await sessionWith(twoAccountOps());
    final txn = session.view.txnsOf().firstWhere(
      (item) => item.accountId == 'acct:零钱',
    );
    final edit = EditTxnUseCase(session: session);

    await expectLater(
      edit(
        txnId: txn.id,
        flow: FlowKind.transfer,
        transferFromAccountId: 'acct:零钱',
        transferToAccountId: 'acct:零钱',
        transferNeedsRepay: true,
      ),
      throwsArgumentError,
    );
    await expectLater(
      edit(
        txnId: txn.id,
        flow: FlowKind.transfer,
        transferFromAccountId: 'acct:零钱',
        transferToAccountId: 'acct:不存在',
        transferNeedsRepay: true,
      ),
      throwsArgumentError,
    );
    await expectLater(
      edit(
        txnId: txn.id,
        flow: FlowKind.expense,
        transferFromAccountId: 'acct:零钱',
        transferToAccountId: 'acct:银行卡',
      ),
      throwsArgumentError,
    );
    expect(session.view.borrows, isEmpty);
  });

  test('A-09 改为收入时方向与余额一起翻正', () async {
    final session = await sessionWith(singleOutflowOps());
    final txn = session.view.txnsOf().single;
    expect(session.view.balancesCents[txn.accountId], -1200);

    await EditTxnUseCase(session: session)(
      txnId: txn.id,
      flow: FlowKind.income,
    );

    final income = session.view.txnsOf().single;
    expect(income.flow, FlowKind.income);
    expect(income.direction, Direction.inflow);
    expect(session.view.balancesCents[txn.accountId], 1200);

    await EditTxnUseCase(session: session)(
      txnId: txn.id,
      flow: FlowKind.excluded,
    );

    // 「不计入」不带方向信息：回到原始解析出的方向，只影响统计口径。
    final excluded = session.view.txnsOf().single;
    expect(excluded.direction, Direction.outflow);
    expect(session.view.balancesCents[txn.accountId], -1200);
  });

  test('A-10 改账户写 accountId 字段锁，余额跟着迁移', () async {
    final session = await sessionWith(twoAccountOps());
    final txn = session.view.txnsOf().firstWhere(
      (item) => item.accountId == 'acct:零钱',
    );
    const target = 'acct:银行卡';

    await EditTxnUseCase(session: session)(txnId: txn.id, accountId: target);

    final lock = session.evidence.decisions.whereType<FieldLocked>().single;
    expect(lock.field, 'accountId');
    expect(lock.value, target);
    expect(
      session.view.txnsOf().firstWhere((item) => item.id == txn.id).accountId,
      target,
    );
    expect(session.view.balancesCents['acct:零钱'], 0);
    expect(session.view.balancesCents[target], -1700);
  });

  test('A-11 改对方写 counterparty 字段锁并立即生效', () async {
    final session = await sessionWith(twoAccountOps());
    final txn = session.view.txnsOf().first;

    await EditTxnUseCase(session: session)(txnId: txn.id, counterparty: '街角咖啡');

    final lock = session.evidence.decisions.whereType<FieldLocked>().single;
    expect(lock.field, 'counterparty');
    expect(lock.value, '街角咖啡');
    expect(
      session.view.txnsOf().firstWhere((item) => item.id == txn.id).counterparty,
      '街角咖啡',
    );
  });

  test('A-11b 改标题、金额与说明写字段锁并立即生效', () async {
    final session = await sessionWith(twoAccountOps());
    final txn = session.view.txnsOf().first;

    await EditTxnUseCase(session: session)(
      txnId: txn.id,
      title: '街角咖啡',
      amountCents: 8880,
      description: '和朋友',
    );

    final locks = session.evidence.decisions.whereType<FieldLocked>().toList();
    expect(locks.map((lock) => lock.field), [
      'title',
      'amountCents',
      'description',
    ]);
    final changed = session.view.txnsOf().firstWhere((item) => item.id == txn.id);
    expect(changed.displayTitle, '街角咖啡');
    expect(changed.amountCents, 8880);
    expect(changed.description, '和朋友');
    expect(session.view.balancesCents[txn.accountId], -8880);
  });

  test('A-11c 编辑金额必须大于 0', () async {
    final session = await sessionWith(twoAccountOps());
    final txn = session.view.txnsOf().first;

    await expectLater(
      EditTxnUseCase(session: session)(txnId: txn.id, amountCents: 0),
      throwsArgumentError,
    );
  });

  test('A-12 未知账户不能写入', () async {
    final session = await sessionWith(twoAccountOps());
    final txn = session.view.txnsOf().first;

    await expectLater(
      EditTxnUseCase(session: session)(txnId: txn.id, accountId: 'acct:不存在'),
      throwsArgumentError,
    );
  });

  test('A-13 手改收支状态能压过自动配对出的转账', () async {
    final session = await sessionWith(transferPairOps());
    expect(
      session.view.txnsOf().map((item) => item.flow),
      everyElement(FlowKind.transfer),
    );

    final outgoing = session.view.txnsOf().firstWhere(
      (item) => item.direction == Direction.outflow,
    );
    await EditTxnUseCase(session: session)(
      txnId: outgoing.id,
      flow: FlowKind.expense,
    );

    final changed = session.view.txnsOf().firstWhere(
      (item) => item.id == outgoing.id,
    );
    expect(changed.flow, FlowKind.expense);
    expect(changed.direction, Direction.outflow);
    expect(session.view.expenseCents(DateTime(2026, 11)), 10000);
  });

  test('A-08 金额必须大于 0', () async {
    final session = await sessionWith(const []);
    await expectLater(
      AddTxnUseCase(session: session)(
        accountHint: '现金',
        amountCents: 0,
        flow: FlowKind.expense,
        direction: Direction.outflow,
        occurredAt: t0,
      ),
      throwsArgumentError,
    );
  });
}
