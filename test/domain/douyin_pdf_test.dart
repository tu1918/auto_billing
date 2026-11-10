import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/parser/douyin_pdf.dart';

const _header = '交易时间\t收/支/其他\t金额（元）\t收/付款方式\t交易单号\t交易对方\t商家单号';

String row(
  String time,
  String direction,
  String amount,
  String pay,
  String order,
  String party,
  String merchant,
) => '$time\t$direction\t$amount\t$pay\t$order\t$party\t$merchant';

void main() {
  test('DY-01 支出行解析出金额、账户、对方与交易单号', () {
    final text = [
      _header,
      row(
        '2026-11-07 09:51:06',
        '支出',
        '29.90',
        '抖音月付',
        '2105012611070505646301514658',
        '抖音生活服务',
        '200105261107070560919522',
      ),
    ].join('\n');

    final result = parseDouyinPdf(text);

    expect(result.issues, isEmpty);
    expect(result.drafts, hasLength(1));
    final draft = result.drafts.single;
    expect(draft.accountHint, '抖音月付');
    expect(draft.amountCents, 2990);
    expect(draft.direction, Direction.outflow);
    expect(draft.occurredAt, DateTime(2026, 11, 7, 9, 51, 6));
    expect(draft.counterparty, '抖音生活服务');
    expect(draft.externalId, '2105012611070505646301514658');
    expect(draft.flowHint, FlowHint.none);
    expect(draft.rowIndex, 2);
    expect(draft.timeExplicit, isTrue);
    expect(draft.counterpartyExplicit, isTrue);
  });

  test('DY-02 退款行按中性转账入账，不算当月收入', () {
    final text = [
      _header,
      row(
        '2026-11-07 09:52:11',
        '收入',
        '29.90',
        '退款',
        '2105012611070505644887334658',
        '抖音生活服务',
        'ONP261107095159790113297',
      ),
    ].join('\n');

    final draft = parseDouyinPdf(text).drafts.single;

    expect(draft.direction, Direction.inflow);
    expect(draft.flowHint, FlowHint.transfer);
    expect(draft.status, TxnStatus.refunded);
    expect(draft.accountHint, '抖音余额');
  });

  test('DY-06 抖音账单进入平台与来源映射', () {
    expect(platformOf(CaptureKind.csvDouyin), TxnPlatform.douyin);
    expect(sourceOf(CaptureKind.csvDouyin), TxnSource.marketplace);
  });

  test('DY-03 换行拆开的单元格并回上一条记录', () {
    final text = [
      _header,
      row(
        '2026-08-28 12:02:55',
        '支出',
        '29.90',
        '工商银行借记卡（5',
        '2105012608280502667384263486',
        '上海拉扎斯信息科技',
        '200106260828010627720489',
      ),
      '\t\t\t590）\t\t有限公司\t8477',
    ].join('\n');

    final result = parseDouyinPdf(text);

    expect(result.drafts, hasLength(1));
    final draft = result.drafts.single;
    expect(draft.accountHint, '工商银行借记卡（5590）');
    expect(draft.counterparty, '上海拉扎斯信息科技有限公司');
    expect(draft.externalId, '2105012608280502667384263486');
  });

  test('DY-04 表头缺失时显式报错，不猜列', () {
    expect(
      () => parseDouyinPdf('随便一段文字\n2026-11-07 09:51:06\t支出'),
      throwsA(isA<ParseFormatException>()),
    );
  });

  test('DY-05 金额坏行记问题并继续解析后面的行', () {
    final text = [
      _header,
      row(
        '2026-11-07 09:52:11',
        '支出',
        '不是金额',
        '抖音月付',
        '2105012611070505644887334657',
        '抖音电商',
        'ONP1',
      ),
      row(
        '2026-11-07 09:51:06',
        '支出',
        '12.00',
        '抖音月付',
        '2105012611070505646301514658',
        '抖音电商',
        'ONP2',
      ),
    ].join('\n');

    final result = parseDouyinPdf(text);

    expect(result.drafts, hasLength(1));
    expect(result.issues.single.field, '金额（元）');
    expect(result.drafts.single.amountCents, 1200);
  });
}
