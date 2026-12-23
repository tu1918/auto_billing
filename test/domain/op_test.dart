import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/pool_deficit.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';

final t = DateTime(2026, 11, 5, 12, 0);

TxnDraft draft({int amount = 1200}) => TxnDraft(
  accountHint: '零钱',
  occurredAt: t,
  amountCents: amount,
  direction: Direction.outflow,
  counterparty: '便利店',
  description: '矿泉水',
  externalId: '4200001234567890',
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: 14,
);

List<Op> allOps() => [
  RawCaptured(
    id: 'a',
    deviceId: 'dev',
    recordedAt: t,
    source: CaptureKind.bankSms,
    payload: '【招商银行】…',
    occurredAt: t,
    meta: const {'balance': '1234.56'},
  ),
  Parsed(
    id: 'b',
    deviceId: 'dev',
    recordedAt: t,
    rawId: 'a',
    parserVersion: 1,
    drafts: [draft()],
    issues: const [ParseIssue(rowIndex: 18, field: '金额(元)', message: '无法解析金额')],
  ),
  FieldLocked(
    id: 'c',
    deviceId: 'dev',
    recordedAt: t,
    txnId: 'txn:a:14',
    field: 'counterparty',
    value: '真正的便利店',
  ),
  TransferConfirmed(
    id: 'd',
    deviceId: 'dev',
    recordedAt: t,
    txnIds: const ['t1', 't2'],
  ),
  TransferRejected(
    id: 'e',
    deviceId: 'dev',
    recordedAt: t,
    txnIds: const ['t3', 't4'],
  ),
  AccountClaimed(
    id: 'f',
    deviceId: 'dev',
    recordedAt: t,
    accountId: 'acct:招商银行储蓄卡(1234)',
    name: '招行储蓄卡',
    type: AccountType.bankCard,
    openingBalanceCents: 100000,
  ),
  AccountMerged(
    id: 'g',
    deviceId: 'dev',
    recordedAt: t,
    fromAccountId: 'x',
    intoAccountId: 'y',
  ),
  TxnDeleted(id: 'h', deviceId: 'dev', recordedAt: t, txnId: 'txn:a:14'),
  AdjustmentAdded(
    id: 'i',
    deviceId: 'dev',
    recordedAt: t,
    accountId: 'acct:零钱',
    amountCents: -500,
    occurredAt: t,
    note: '余额校正',
  ),
  ImportBatchRecorded(
    id: 'j',
    deviceId: 'dev',
    recordedAt: t,
    batchId: 'batch-1',
    source: CaptureKind.csvWechat,
    rangeStart: DateTime(2026, 10, 1),
    rangeEnd: DateTime(2026, 11, 30),
    rows: 5,
    newTxns: 4,
    merged: 0,
    issues: 1,
    rejectedReason: null,
  ),
  TxnAdded(
    id: 'k',
    deviceId: 'dev',
    recordedAt: t,
    accountHint: '现金',
    occurredAt: t,
    amountCents: 1250,
    direction: Direction.outflow,
    flow: FlowKind.expense,
    counterparty: '',
    description: '地铁',
  ),
  TxnMergeConfirmed(
    id: 'l',
    deviceId: 'dev',
    recordedAt: t,
    txnIds: const ['t1', 't2'],
  ),
  TxnMergeRejected(
    id: 'm',
    deviceId: 'dev',
    recordedAt: t,
    txnIds: const ['t3', 't4'],
  ),
  TxnMergeSplit(
    id: 'm2',
    deviceId: 'dev',
    recordedAt: t,
    txnIds: const ['t5', 't6'],
  ),
  TxnRestored(id: 'm3', deviceId: 'dev', recordedAt: t, txnId: 'txn:a:15'),
  PathLinked(
    id: 'n',
    deviceId: 'dev',
    recordedAt: t,
    orderTxnId: 'o1',
    paymentTxnId: 'p1',
    legTxnId: 'l1',
  ),
  PathRejected(
    id: 'o',
    deviceId: 'dev',
    recordedAt: t,
    txnIds: const ['o2', 'p2'],
  ),
  TransferAdded(
    id: 'p',
    deviceId: 'dev',
    recordedAt: t,
    fromAccountHint: '招商银行储蓄卡(1234)',
    toAccountHint: '零钱',
    amountCents: 50000,
    occurredAt: t,
    needsRepay: true,
  ),
  TxnTransferMarked(
    id: 'q',
    deviceId: 'dev',
    recordedAt: t,
    txnId: 'txn:a:14',
    fromAccountId: 'acct:零钱',
    toAccountId: 'acct:招商银行储蓄卡(1234)',
    needsRepay: true,
  ),
  WechatTransferEvent(
    id: 'r',
    deviceId: 'dev',
    recordedAt: t,
    eventKind: WechatTransferEventKind.initiated,
    direction: WechatTransferDirection.outgoing,
    amountCents: 100,
    counterparty: '方晶',
    occurredAt: t,
    accountHint: '零钱',
    accountInferred: true,
    sourceRawId: 'raw:r',
    parserVersion: 1,
  ),
  WechatTransferMatched(
    id: 's',
    deviceId: 'dev',
    recordedAt: t,
    sourceRawId: 'raw:confirm',
    transferId: 'raw:r',
  ),
  WechatTransferAccountAssigned(
    id: 't',
    deviceId: 'dev',
    recordedAt: t,
    transferId: 'raw:r',
    accountHint: '零钱通',
  ),
  WechatTransferIgnored(
    id: 'u',
    deviceId: 'dev',
    recordedAt: t,
    sourceRawId: 'raw:orphan',
  ),
  Borrowed(
    id: 'v',
    deviceId: 'dev',
    recordedAt: t,
    fromAccountId: 'acct:零钱',
    toAccountId: null,
    amountCents: 10000,
    dueAt: DateTime(2026, 12, 5),
    reason: '差旅报销',
    advanceKind: AdvanceKind.reimbursement,
    originTxnId: 'txn:a:14',
    externalParty: '示例公司',
    claimStatus: AdvanceClaimStatus.pending,
  ),
  BorrowRepaid(
    id: 'w',
    deviceId: 'dev',
    recordedAt: t,
    borrowId: 'v',
    amountCents: 5000,
    txnId: 'txn:b:1',
    settledAt: t,
  ),
  BorrowClaimed(id: 'x', deviceId: 'dev', recordedAt: t, borrowId: 'v'),
  BorrowLossEstimated(
    id: 'x-loss',
    deviceId: 'dev',
    recordedAt: t,
    borrowId: 'v',
    estimatedLossCents: 1000,
  ),
  BorrowWrittenOff(
    id: 'y',
    deviceId: 'dev',
    recordedAt: t,
    borrowId: 'v',
    amountCents: 2000,
    categoryId: 'cat:expense.food',
    occurredAt: t,
  ),
  BorrowCancelled(id: 'z', deviceId: 'dev', recordedAt: t, borrowId: 'v'),
  CategoryAdded(
    id: 'c1',
    deviceId: 'dev',
    recordedAt: t,
    categoryId: 'c1',
    name: '宠物',
    parentId: 'cat:expense.shopping',
    categoryKind: CategoryKind.expense,
  ),
  CategoryRenamed(
    id: 'c2',
    deviceId: 'dev',
    recordedAt: t,
    categoryId: 'c1',
    name: '宠物用品',
  ),
  CategoryArchived(
    id: 'c3',
    deviceId: 'dev',
    recordedAt: t,
    categoryId: 'c1',
    archived: true,
  ),
  PartyAdded(
    id: 'p1',
    deviceId: 'dev',
    recordedAt: t,
    partyId: 'p1',
    name: '示例公司',
    note: '报销',
  ),
  PartyRenamed(
    id: 'p2',
    deviceId: 'dev',
    recordedAt: t,
    partyId: 'p1',
    name: '示例集团',
  ),
  PartyArchived(
    id: 'p3',
    deviceId: 'dev',
    recordedAt: t,
    partyId: 'p1',
    archived: true,
  ),
  RecurringRuleCreated(
    id: 'plan-rule-created',
    deviceId: 'dev',
    recordedAt: t,
    ruleId: 'rule:rent',
    version: RecurringRuleVersion(
      effectiveFrom: DateTime(2026, 12, 1),
      kind: PlanKind.expense,
      title: '房租',
      amount: AmountPolicy.fixed(500000),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
    ),
  ),
  RecurringRuleRevised(
    id: 'plan-rule-revised',
    deviceId: 'dev',
    recordedAt: t,
    ruleId: 'rule:rent',
    version: RecurringRuleVersion(
      effectiveFrom: DateTime(2027, 1, 1),
      kind: PlanKind.expense,
      title: '房租',
      amount: AmountPolicy.fixed(550000),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
    ),
  ),
  RecurringRuleStopped(
    id: 'plan-rule-stopped',
    deviceId: 'dev',
    recordedAt: t,
    ruleId: 'rule:rent',
    effectiveFrom: DateTime(2027, 12, 1),
  ),
  FutureFlowAdded(
    id: 'plan-flow-added',
    deviceId: 'dev',
    recordedAt: t,
    spec: PlannedFlowSpec(
      id: 'future:one',
      kind: PlanKind.income,
      title: '奖金',
      amount: AmountPolicy.fixed(100000),
      timingCertainty: TimingCertainty.likely,
      commitment: CommitmentKind.discretionary,
      expectedAt: DateTime(2026, 12, 20),
    ),
  ),
  FutureFlowSkipped(
    id: 'plan-flow-skipped',
    deviceId: 'dev',
    recordedAt: t,
    futureFlowId: 'future:one',
  ),
  FutureFlowSkipUndone(
    id: 'plan-flow-skip-undone',
    deviceId: 'dev',
    recordedAt: t,
    futureFlowId: 'future:one',
  ),
  FutureFlowCancelled(
    id: 'plan-flow-cancelled',
    deviceId: 'dev',
    recordedAt: t,
    futureFlowId: 'future:one',
  ),
  FutureFlowSettlementLinked(
    id: 'plan-flow-linked',
    deviceId: 'dev',
    recordedAt: t,
    futureFlowId: 'future:one',
    txnId: 'txn:a:14',
    amountCents: 100000,
  ),
  FutureFlowSettlementUnlinked(
    id: 'plan-flow-unlinked',
    deviceId: 'dev',
    recordedAt: t,
    futureFlowId: 'future:one',
    txnId: 'txn:a:14',
  ),
  PlanCreated(
    id: 'plan-created',
    deviceId: 'dev',
    recordedAt: t,
    planId: 'plan-created',
    spec: PlanSpec(
      title: '明年项目',
      startAt: DateTime(2026, 12, 1),
      endAt: DateTime(2027, 9, 30),
      targetCents: 5000000,
      targetDirection: PlanTargetDirection.inflow,
      priority: PlanPriority.high,
    ),
  ),
  PlanRevised(
    id: 'plan-revised',
    deviceId: 'dev',
    recordedAt: t,
    planId: 'plan-created',
    spec: PlanSpec(
      title: '明年开店',
      targetCents: 6000000,
      targetDirection: PlanTargetDirection.inflow,
    ),
  ),
  PlanClosed(
    id: 'plan-closed',
    deviceId: 'dev',
    recordedAt: t,
    planId: 'plan-created',
  ),
  PlanMemberMoved(
    id: 'plan-moved',
    deviceId: 'dev',
    recordedAt: t,
    memberKind: PlanMemberKind.rule,
    memberId: 'rule-1',
    planId: 'plan-created',
  ),
  PlanSavedAdjusted(
    id: 'plan-saved',
    deviceId: 'dev',
    recordedAt: t,
    planId: 'plan-created',
    deltaCents: 100000,
    note: '已经攒下的钱',
  ),
  TxnReviewCompleted(
    id: 'h-review',
    deviceId: 'dev',
    recordedAt: t,
    txnId: 'txn:a:14',
  ),
  PoolDeficitHandled(
    id: 'pool-deficit',
    deviceId: 'dev',
    recordedAt: t,
    periodMonth: '2026-11',
    deficitCents: 120000,
    mode: PoolDeficitMode.installment,
    goalId: 'plan-created',
    installments: 3,
  ),
];

void main() {
  test('O-01 五十一种 op 都能 JSON 往返', () {
    final ops = allOps();
    expect(ops, hasLength(51));
    for (final op in ops) {
      expect(
        Op.fromJson(op.toJson()).toJson(),
        op.toJson(),
        reason: op.kind.name,
      );
    }
  });

  test('O-06 路径确认把三层流水写进同一个 op', () {
    final json = allOps()[15].toJson();
    expect(json['kind'], 'pathLinked');
    expect(json['orderTxnId'], 'o1');
    expect(json['paymentTxnId'], 'p1');
    expect(json['legTxnId'], 'l1');
  });

  test('O-02 未知 kind 抛 FormatException', () {
    expect(
      () => Op.fromJson(const {'kind': 'nope', 'format': 1}),
      throwsFormatException,
    );
  });

  test('O-03 缺 format 字段抛 FormatException', () {
    expect(
      () => Op.fromJson(const {'kind': 'txnDeleted'}),
      throwsFormatException,
    );
  });

  test('O-04 信封带版本号，金额以整数分出现', () {
    final parsed = allOps()[1].toJson();
    expect(parsed['format'], 1);
    final drafts = parsed['drafts']! as List<Object?>;
    expect((drafts.single! as Map<String, Object?>)['amountCents'], 1200);
  });

  test('P-07 旧 TxnDraft JSON 没有显式性字段时默认 false', () {
    final legacy = TxnDraft.fromJson(const {
      'accountHint': '零钱',
      'occurredAt': '2026-11-05T12:00:00.000',
      'amountCents': 1200,
      'direction': 'outflow',
      'counterparty': '便利店',
      'description': '矿泉水',
      'externalId': '4200001234567890',
      'status': 'ok',
      'flowHint': 'none',
      'rowIndex': 14,
    });

    expect(legacy.timeExplicit, isFalse);
    expect(legacy.counterpartyExplicit, isFalse);

    final explicit = TxnDraft(
      accountHint: '零钱',
      occurredAt: t,
      amountCents: 1200,
      direction: Direction.outflow,
      counterparty: '便利店',
      description: '矿泉水',
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: 0,
      timeExplicit: true,
      counterpartyExplicit: true,
    );
    final roundTrip = TxnDraft.fromJson(explicit.toJson());
    expect(roundTrip.timeExplicit, isTrue);
    expect(roundTrip.counterpartyExplicit, isTrue);
    expect(explicit.toJson()['timeExplicit'], isTrue);
    expect(explicit.toJson()['counterpartyExplicit'], isTrue);
  });

  test('P-08 旧 TxnDraft JSON 没有层标记时默认是资金腿', () {
    final legacy = TxnDraft.fromJson(const {
      'accountHint': '零钱',
      'occurredAt': '2026-11-05T12:00:00.000',
      'amountCents': 1200,
      'direction': 'outflow',
      'counterparty': '便利店',
      'description': '矿泉水',
      'externalId': null,
      'status': 'ok',
      'flowHint': 'none',
      'rowIndex': 1,
    });

    expect(legacy.layer, PaymentLayer.leg);
    expect(legacy.matchTime, isNull);
  });

  test('P-09 层标记、匹配时间与渠道能 JSON 往返', () {
    final draft = TxnDraft(
      accountHint: '支付宝余额',
      occurredAt: t,
      amountCents: 1200,
      direction: Direction.outflow,
      counterparty: '便利店',
      description: '矿泉水',
      externalId: '2026110522001',
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: 1,
      layer: PaymentLayer.payment,
      matchTime: DateTime(2026, 11, 5, 11, 59),
      parentExternalId: 'order-1',
      channel: 'alipay',
    );

    final roundTrip = TxnDraft.fromJson(draft.toJson());
    expect(roundTrip.layer, PaymentLayer.payment);
    expect(roundTrip.matchTime, DateTime(2026, 11, 5, 11, 59));
    expect(roundTrip.parentExternalId, 'order-1');
    expect(roundTrip.channel, 'alipay');
    expect(roundTrip.categoryHint, isNull);
  });

  test('P-11 批次记录带上原文 id 与待对账行，且未写时为空', () {
    final batch = ImportBatchRecorded(
      id: 'b1',
      deviceId: 'dev',
      recordedAt: t,
      batchId: 'batch:wechatCsv:abc',
      source: CaptureKind.csvWechat,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
      rows: 3,
      newTxns: 2,
      merged: 1,
      issues: 0,
      rejectedReason: null,
      rawId: 'raw:abc',
      pendingRows: const [4],
    );

    final roundTrip = Op.fromJson(batch.toJson());
    expect(roundTrip, isA<ImportBatchRecorded>());
    final parsed = roundTrip as ImportBatchRecorded;
    expect(parsed.rawId, 'raw:abc');
    expect(parsed.pendingRows, const [4]);

    final legacy = ImportBatchRecorded(
      id: 'b2',
      deviceId: 'dev',
      recordedAt: t,
      batchId: 'batch:old',
      source: CaptureKind.csvWechat,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
      rows: 1,
      newTxns: 1,
      merged: 0,
      issues: 0,
      rejectedReason: null,
    );
    expect(legacy.rawId, '');
    expect(legacy.pendingRows, isEmpty);
  });

  test('P-10 旧 Borrowed / BorrowRepaid JSON 缺垫付字段时用默认值', () {
    final borrowed = Borrowed.fromJson(const {
      'id': 'b1',
      'deviceId': 'dev',
      'recordedAt': '2026-11-05T12:00:00.000',
      'fromAccountId': 'acct:零钱',
      'toAccountId': null,
      'amountCents': 10000,
      'dueAt': '2026-12-05T12:00:00.000',
      'reason': '临时挪用',
    });
    expect(borrowed.advanceKind, AdvanceKind.internalTransfer);
    expect(borrowed.claimStatus, AdvanceClaimStatus.none);
    expect(borrowed.originTxnId, isNull);
    expect(borrowed.externalParty, isNull);
    expect(borrowed.settleToOrigin, true);

    final source = Borrowed.fromJson(const {
      'id': 'b2',
      'deviceId': 'dev',
      'recordedAt': '2026-11-05T12:00:00.000',
      'fromAccountId': 'acct:零钱',
      'toAccountId': null,
      'amountCents': 20000,
      'reason': '借出',
      'settleToOrigin': false,
    });
    expect(source.settleToOrigin, false);
    expect(Borrowed.fromJson(source.toJson()).settleToOrigin, false);

    final repaid = BorrowRepaid.fromJson(const {
      'id': 'r1',
      'deviceId': 'dev',
      'recordedAt': '2026-11-06T12:00:00.000',
      'borrowId': 'b1',
      'amountCents': 5000,
    });
    expect(repaid.txnId, isNull);
    expect(repaid.settledAt, isNull);
  });

  test('O-11 规划 op 往返，归属 op 省略空规划，旧 op 没有 planId 时为空', () {
    final created = allOps().whereType<PlanCreated>().single;
    final restored = Op.fromJson(created.toJson()) as PlanCreated;
    expect(restored.spec.priority, PlanPriority.high);
    expect(restored.spec.toJson().containsKey('sinkingMode'), isFalse);

    final movedOut = PlanMemberMoved(
      id: 'm',
      deviceId: 'dev',
      recordedAt: t,
      memberKind: PlanMemberKind.flow,
      memberId: 'f1',
    );
    expect(movedOut.toJson().containsKey('planId'), isFalse);
    final restoredMove = Op.fromJson(movedOut.toJson()) as PlanMemberMoved;
    expect(restoredMove.planId, isNull);
    expect(restoredMove.memberKind, PlanMemberKind.flow);

    final saved = Op.fromJson(
      allOps().whereType<PlanSavedAdjusted>().single.toJson(),
    ) as PlanSavedAdjusted;
    expect(saved.deltaCents, 100000);
    expect(saved.note, '已经攒下的钱');

    const amount = {
      'expectedCents': 500000,
      'minCents': 500000,
      'maxCents': 500000,
      'certainty': 'fixed',
    };
    final legacyFlow = FutureFlowAdded.fromJson({
      'id': 'f1',
      'deviceId': 'dev',
      'recordedAt': '2026-11-05T12:00:00.000',
      'spec': {
        'id': 'f1',
        'direction': 'outflow',
        'title': '房租',
        'amount': amount,
        'timingCertainty': 'fixed',
        'commitment': 'committed',
        'counterparty': '',
        'expectedAt': '2026-12-05T00:00:00.000',
      },
    });
    expect(legacyFlow.planId, isNull);

    final legacyRule = RecurringRuleCreated.fromJson({
      'id': 'r1',
      'deviceId': 'dev',
      'recordedAt': '2026-11-05T12:00:00.000',
      'ruleId': 'r1',
      'version': {
        'effectiveFrom': '2026-12-05T00:00:00.000',
        'direction': 'outflow',
        'title': '房租',
        'amount': amount,
        'recurrence': {'interval': 1, 'unit': 'month'},
        'timingCertainty': 'fixed',
        'commitment': 'committed',
        'counterparty': '',
        'autoDebit': false,
      },
    });
    expect(legacyRule.planId, isNull);
  });
}
