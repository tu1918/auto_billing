import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/category_usage.dart';
import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/rules/category_classify.dart';

Txn txnWithCategory(
  String id, {
  FlowKind flow = FlowKind.expense,
  String? categoryId,
  DateTime? at,
}) => Txn(
  id: id,
  occurredAt: at ?? DateTime(2026, 11, 9, 12),
  amountCents: 1000,
  direction: flow == FlowKind.income ? Direction.inflow : Direction.outflow,
  counterparty: '某商户',
  description: '测试',
  externalId: null,
  accountId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: const {TxnSource.manual},
  groupId: null,
  rawId: 'raw-$id',
  rowIndex: 0,
  categoryId: categoryId,
);

LedgerView viewWith(List<Txn> txns, {CategoryTree? tree}) => LedgerView(
  accounts: const [],
  txns: txns,
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: const [],
  balancesCents: const {},
  netInvestedCents: const {},
  categories: tree ?? const CategoryTree(nodes: builtInCategories),
);

void main() {
  test('按流水笔数取最常用的 5 个类目', () {
    final view = viewWith([
      for (var i = 0; i < 6; i++)
        txnWithCategory('breakfast-$i', categoryId: 'cat:expense.food.breakfast'),
      for (var i = 0; i < 4; i++)
        txnWithCategory('lunch-$i', categoryId: 'cat:expense.food.lunch'),
      for (var i = 0; i < 3; i++)
        txnWithCategory('dinner-$i', categoryId: 'cat:expense.food.dinner'),
      for (var i = 0; i < 2; i++)
        txnWithCategory('takeout-$i', categoryId: 'cat:expense.food.takeout'),
      txnWithCategory('taxi-0', categoryId: 'cat:expense.transport.taxi'),
      txnWithCategory('transit-0', categoryId: 'cat:expense.transport.transit'),
      txnWithCategory('drinks-0', categoryId: 'cat:expense.food.drinks'),
    ]);

    expect(frequentCategoryIdsOf(view, kind: CategoryKind.expense), [
      'cat:expense.food.breakfast',
      'cat:expense.food.lunch',
      'cat:expense.food.dinner',
      'cat:expense.food.takeout',
      'cat:expense.food.drinks',
    ]);
  });

  test('笔数相同时最近用过的在前', () {
    final view = viewWith([
      txnWithCategory(
        'taxi-old',
        categoryId: 'cat:expense.transport.taxi',
        at: DateTime(2026, 11, 1),
      ),
      txnWithCategory(
        'transit-new',
        categoryId: 'cat:expense.transport.transit',
        at: DateTime(2026, 11, 8),
      ),
    ]);

    expect(frequentCategoryIdsOf(view, kind: CategoryKind.expense), [
      'cat:expense.transport.transit',
      'cat:expense.transport.taxi',
    ]);
  });

  test('只统计当前收支类型下的流水', () {
    final view = viewWith([
      txnWithCategory(
        'salary',
        flow: FlowKind.income,
        categoryId: 'cat:income.salary',
      ),
      txnWithCategory(
        'yield',
        flow: FlowKind.yieldIncome,
        categoryId: 'cat:income.salary',
      ),
      txnWithCategory('lunch', categoryId: 'cat:expense.food.lunch'),
    ]);

    expect(frequentCategoryIdsOf(view, kind: CategoryKind.expense), [
      'cat:expense.food.lunch',
    ]);
    expect(frequentCategoryIdsOf(view, kind: CategoryKind.income), [
      'cat:income.salary',
    ]);
  });

  test('停用类目、未知类目和不匹配收支类型的流水不计入', () {
    const tree = CategoryTree(
      nodes: [
        Category(
          id: 'cat:old',
          name: '旧类目',
          kind: CategoryKind.expense,
          archived: true,
        ),
        Category(id: 'cat:keep', name: '保留', kind: CategoryKind.expense),
      ],
    );
    final view = viewWith([
      txnWithCategory('old', categoryId: 'cat:old'),
      txnWithCategory('gone', categoryId: 'cat:unknown'),
      txnWithCategory(
        'excluded',
        flow: FlowKind.excluded,
        categoryId: 'cat:keep',
      ),
      txnWithCategory('keep', categoryId: 'cat:keep'),
    ], tree: tree);

    expect(frequentCategoryIdsOf(view, kind: CategoryKind.expense), [
      'cat:keep',
    ]);
  });

  test('没有带类目的流水时返回空列表', () {
    final view = viewWith([txnWithCategory('plain')]);

    expect(frequentCategoryIdsOf(view, kind: CategoryKind.expense), isEmpty);
  });
}
