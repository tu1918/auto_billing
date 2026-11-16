import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/parser/jd_csv.dart';

String fixture() => File('test/fixtures/jd_sample.csv').readAsStringSync();

void main() {
  test('J-01 京东流水字段映射，白条还款拆成两腿', () {
    final result = parseJdCsv(fixture());

    expect(result.issues, isEmpty);
    expect(result.drafts, hasLength(5));

    final repayment = result.drafts[0];
    expect(repayment.accountHint, '工商银行储蓄卡(5590)');
    expect(repayment.direction, Direction.outflow);
    expect(repayment.flowHint, FlowHint.transfer);
    expect(repayment.amountCents, 2277);
    expect(repayment.description, '白条主动还款');
    expect(repayment.externalId, 'JD001');
    expect(repayment.categoryHint, '白条');

    final debt = result.drafts[1];
    expect(debt.accountHint, '京东白条');
    expect(debt.direction, Direction.inflow);
    expect(debt.flowHint, FlowHint.transfer);
    expect(debt.rowIndex, repayment.rowIndex + 1000000);

    final whiteBar = result.drafts[2];
    expect(whiteBar.accountHint, '京东白条');
    expect(whiteBar.direction, Direction.outflow);
    expect(whiteBar.amountCents, 2277);
    expect(whiteBar.description, '钠基矿石猫砂2kg');
    expect(whiteBar.categoryHint, '其他网购');
  });

  test('J-02 表头缺失时显式报格式错误', () {
    expect(
      () => parseJdCsv('交易时间,金额\n2026-11-07 13:32:21,1.00'),
      throwsA(isA<ParseFormatException>()),
    );
  });

  test('J-03 不计收支的退款是入账，不是支出', () {
    const csv = '''
交易时间,商户名称,交易说明,金额,收/付款方式,交易状态,收/支,交易分类,交易订单号,商家订单号,备注
2026-09-10 10:00:00,京东平台商户,全额退款,10.00,微信支付,退款成功,不计收支,其他网购,JD009,JD009M, ,
''';
    final draft = parseJdCsv(csv).drafts.single;

    expect(draft.direction, Direction.inflow);
    expect(draft.status, TxnStatus.refunded);
    expect(draft.flowHint, FlowHint.transfer);
    expect(draft.amountCents, 1000);
  });
}
