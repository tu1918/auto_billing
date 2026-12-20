import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';

final t0 = DateTime(2026, 11, 8, 20);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

const _alipay = '''
支付宝交易记录明细查询
交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注
2026-09-25 22:37:29,转账,花呗,,花呗主动还款-2026年10月账单,不计收支,500.00,支付宝小荷包(还款),交易成功,M1,,
2026-09-25 22:35:54,转账,支付宝小荷包(还款),,支付宝小荷包-转入,支出,450.00,账户余额,交易成功,O3,,
2026-09-25 22:35:20,转账,支付宝小荷包(还款),,支付宝小荷包-转入,支出,89.00,账户余额,交易成功,O4,,
2026-11-07 13:31:44,转账,支付宝小荷包(还款),,支付宝小荷包-转出到余额,收入,39.00,账户余额,交易成功,O1,,
''';

const _pouch = '''
支付宝小荷包名称：还款
--------------------------具体收支明细--------------------------
订单号,交易时间,交易说明,备注,分摊人昵称,分摊人姓名,实际分摊金额,交易操作人昵称,交易操作人姓名,交易金额
O1,2026-11-07 13:31:44,转出到余额,,图,某人,-39.00,图,某人,-39.00
P2,2026-09-25 22:37:30,花呗主动还款-2026年10月账单,,图,某人,-500.00,图,某人,-500.00
O3,2026-09-25 22:35:54,转入,,图,某人,+450.00,图,某人,+450.00
O4,2026-09-25 22:35:20,转入,,图,某人,+89.00,图,某人,+89.00
''';

void main() {
  test('先导支付宝主账单再导小荷包明细：两侧都在，账单里已有的不重复', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    final import = ImportBillUseCase(session: session, decode: decodeCsvBytes);

    await import(
      bytes: utf8.encode(_alipay),
      source: BillSource.alipayCsv,
      rangeStart: DateTime(2026, 8, 8),
      rangeEnd: DateTime(2026, 11, 8),
    );

    final report = await import(
      bytes: utf8.encode(_pouch),
      source: BillSource.pouchCsv,
      rangeStart: DateTime(2026, 8, 8),
      rangeEnd: DateTime(2026, 11, 8),
    );

    expect(report.newTxns, 4);
    expect(report.merged, 0);

    const accountId = 'acct:支付宝小荷包(还款)';
    final pouchTxns = session.view.txnsOf()
        .where((txn) => txn.accountId == accountId)
        .toList();
    expect(pouchTxns, hasLength(4));
    expect(session.view.balancesCents[accountId], 0);

    final repayment = pouchTxns.singleWhere(
      (txn) => txn.description.contains('花呗主动还款'),
    );
    expect(repayment.sources, {TxnSource.csv, TxnSource.pouch});
  });
}
