import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';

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
      TransferConfirmed(id: 'd', deviceId: 'dev', recordedAt: t, txnIds: const ['t1', 't2']),
      TransferRejected(id: 'e', deviceId: 'dev', recordedAt: t, txnIds: const ['t3', 't4']),
      AccountClaimed(
        id: 'f',
        deviceId: 'dev',
        recordedAt: t,
        accountId: 'acct:招商银行储蓄卡(1234)',
        name: '招行储蓄卡',
        type: AccountType.bankCard,
        openingBalanceCents: 100000,
      ),
      AccountMerged(id: 'g', deviceId: 'dev', recordedAt: t, fromAccountId: 'x', intoAccountId: 'y'),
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
      TxnMergeConfirmed(id: 'l', deviceId: 'dev', recordedAt: t, txnIds: const ['t1', 't2']),
      TxnMergeRejected(id: 'm', deviceId: 'dev', recordedAt: t, txnIds: const ['t3', 't4']),
    ];

void main() {
  test('O-01 十三种 op 都能 JSON 往返', () {
    final ops = allOps();
    expect(ops, hasLength(13));
    for (final op in ops) {
      expect(Op.fromJson(op.toJson()).toJson(), op.toJson(), reason: op.kind.name);
    }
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
}
