import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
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
];

void main() {
  test('O-01 二十一种 op 都能 JSON 往返', () {
    final ops = allOps();
    expect(ops, hasLength(21));
    for (final op in ops) {
      expect(
        Op.fromJson(op.toJson()).toJson(),
        op.toJson(),
        reason: op.kind.name,
      );
    }
  });

  test('O-06 路径确认把三层流水写进同一个 op', () {
    final json = allOps()[13].toJson();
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
  });
}
