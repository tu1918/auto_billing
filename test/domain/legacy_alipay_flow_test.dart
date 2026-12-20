import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';

final t0 = DateTime(2026, 10, 29, 12, 8);

TxnDraft draft({
  required int row,
  required String description,
  required FlowHint flowHint,
}) => TxnDraft(
  accountHint: '支付宝小荷包(恋爱基金)',
  occurredAt: t0.add(Duration(minutes: row)),
  amountCents: 1500,
  direction: Direction.outflow,
  counterparty: '南京麒麟创智生活服务有限公司',
  description: description,
  externalId: 'T$row',
  status: TxnStatus.ok,
  flowHint: flowHint,
  rowIndex: row,
);

LedgerView viewWith(int parserVersion) => derive(
  fold([
    RawCaptured(
      id: 'raw:bill',
      deviceId: 'dev',
      recordedAt: t0,
      source: CaptureKind.csvAlipay,
      payload: 'csv:alipayCsv:sha256=test:rows=2',
      occurredAt: t0,
      meta: const {},
    ),
    Parsed(
      id: 'parsed:bill',
      deviceId: 'dev',
      recordedAt: t0,
      rawId: 'raw:bill',
      parserVersion: parserVersion,
      drafts: [
        draft(row: 1, description: '公共服务平台餐厅', flowHint: FlowHint.transfer),
        draft(
          row: 2,
          description: '花呗主动还款-2026年10月账单',
          flowHint: FlowHint.transfer,
        ),
      ],
      issues: const [],
    ),
  ]),
);

void main() {
  test('L-01 旧版支付宝「不计收支」的商户消费按支出重算', () {
    final txns = viewWith(1).txnsOf();
    expect(txns, hasLength(2));
    expect(txns[0].description, '公共服务平台餐厅');
    expect(txns[0].flow, FlowKind.expense);
    expect(txns[0].direction, Direction.outflow);
    // 还款仍然是转账，不能当成支出。
    expect(txns[1].flow, FlowKind.transfer);
  });

  test('L-02 新版本解析器按分类给出的结果不再被兼容规则改写', () {
    final txns = viewWith(2).txnsOf();
    expect(txns.first.flow, FlowKind.transfer);
  });
}
