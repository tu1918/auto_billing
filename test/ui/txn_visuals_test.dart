import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/ui/widgets/txn_visuals.dart';

const _account = Account(
  id: 'acct:零钱',
  displayName: '微信零钱',
  type: AccountType.wechatWallet,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

Txn _txn({
  FlowKind flow = FlowKind.expense,
  Direction direction = Direction.outflow,
  FlowKind? statFlow,
  String? categoryPath,
}) => Txn(
  id: 'txn',
  accountId: _account.id,
  occurredAt: DateTime(2026, 12, 9, 12),
  amountCents: 1200,
  direction: direction,
  counterparty: '盒马鲜生',
  description: '午饭',
  externalId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: const {TxnSource.csv},
  groupId: null,
  rawId: 'raw',
  rowIndex: 1,
  platforms: const {TxnPlatform.wechat},
  layer: PaymentLayer.leg,
  statFlow: statFlow,
  categoryPath: categoryPath,
);

void main() {
  test('V-01 普通收支优先显示末级分类图标', () {
    expect(txnIconOf(_txn(categoryPath: '餐饮 / 午餐')), Icons.lunch_dining);
  });

  test('V-02 没有分类时按方向回退到箭头', () {
    expect(txnIconOf(_txn()), Icons.north_east);
    expect(txnIconOf(_txn(direction: Direction.inflow)), Icons.south_west);
  });

  test('V-03 特殊交易类型沿用各自的专用图标', () {
    expect(txnIconOf(_txn(flow: FlowKind.transfer)), Icons.swap_horiz);
    expect(txnIconOf(_txn(flow: FlowKind.investmentIn)), Icons.trending_up);
    expect(txnIconOf(_txn(flow: FlowKind.yieldIncome)), Icons.savings_outlined);
    expect(txnIconOf(_txn(flow: FlowKind.adjustment)), Icons.tune);
    expect(
      txnIconOf(_txn(flow: FlowKind.excluded)),
      Icons.remove_circle_outline,
    );
  });
}
