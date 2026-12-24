import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';

final now = DateTime(2026, 11, 10, 12);
final month = DateTime(2026, 11);

TxnDraft draft({
  required DateTime at,
  required int amount,
  Direction direction = Direction.outflow,
  String account = '零钱',
  String counterparty = '',
  String description = '',
  String? categoryHint,
  FlowHint flowHint = FlowHint.none,
  int row = 1,
}) => TxnDraft(
  accountHint: account,
  occurredAt: at,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: null,
  status: TxnStatus.ok,
  flowHint: flowHint,
  rowIndex: row,
  categoryHint: categoryHint,
);

Parsed parsed(String rawId, List<TxnDraft> drafts) => Parsed(
  id: 'p-$rawId',
  deviceId: 'dev',
  recordedAt: now,
  rawId: rawId,
  parserVersion: 1,
  drafts: drafts,
  issues: const [],
);

FieldLocked categoryLock(String txnId, String? categoryId) => FieldLocked(
  id: 'lock-$txnId',
  deviceId: 'dev',
  recordedAt: now,
  txnId: txnId,
  field: 'categoryId',
  value: categoryId ?? '',
);

void main() {
  test('C-01 账单原始分类映射到小类', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 3000,
            counterparty: '某餐厅',
            description: '午饭',
            categoryHint: '餐饮美食',
          ),
        ]),
      ]),
    );

    final txn = view.txnsOf().single;
    expect(txn.categoryId, 'cat:expense.food');
    expect(txn.categoryPath, '餐饮');
    expect(txn.categorySource, CategorySource.bill);
    expect(txn.billCategoryHint, '餐饮美食');
  });

  test('C-02 没有账单分类时按商户 / 说明关键词归类', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 3000,
            counterparty: '美团外卖',
            description: '午饭',
          ),
        ]),
      ]),
    );

    final txn = view.txnsOf().single;
    expect(txn.categoryId, 'cat:expense.food.takeout');
    expect(txn.categoryPath, '餐饮 / 外卖');
    expect(txn.categorySource, CategorySource.keyword);
  });

  test('C-03 用户锁覆盖自动归类', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 3000,
            counterparty: '美团外卖',
            description: '午饭',
          ),
        ]),
        categoryLock('txn:r1:1', 'cat:expense.transport.taxi'),
      ]),
    );

    final txn = view.txnsOf().single;
    expect(txn.categoryId, 'cat:expense.transport.taxi');
    expect(txn.categoryPath, '交通 / 打车');
    expect(txn.categorySource, CategorySource.user);
  });

  test('C-04 用户改过一次后，同商户下一笔自动命中', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 3000,
            counterparty: '老王修理铺',
            description: '换灯泡',
            row: 1,
          ),
          draft(
            at: DateTime(2026, 11, 10, 12),
            amount: 5000,
            counterparty: '老王修理铺',
            description: '修水管',
            row: 2,
          ),
        ]),
        categoryLock('txn:r1:1', 'cat:expense.housing.repair'),
      ]),
    );

    final first = view.txnsOf().firstWhere((txn) => txn.id == 'txn:r1:1');
    final second = view.txnsOf().firstWhere((txn) => txn.id == 'txn:r1:2');
    expect(first.categoryId, 'cat:expense.housing.repair');
    expect(second.categoryId, 'cat:expense.housing.repair');
    expect(second.categorySource, CategorySource.merchant);
  });

  test('C-05 旧数据没有分类、也命不中关键词时保持未分类', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 3000,
            counterparty: '某个对象',
            description: '一笔说不清的支出',
          ),
        ]),
      ]),
    );

    expect(view.txnsOf().single.categoryId, isNull);
    expect(view.txnsOf().single.categoryPath, isNull);
    expect(view.txnsOf().single.categorySource, CategorySource.none);
  });

  test('C-06 收入按收入类目归类', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 100000,
            direction: Direction.inflow,
            description: '工资',
            row: 1,
          ),
          draft(
            at: DateTime(2026, 11, 9, 13),
            amount: 5000,
            direction: Direction.inflow,
            description: '报销到账',
            row: 2,
          ),
        ]),
      ]),
    );

    final wage = view.txnsOf().firstWhere((txn) => txn.id == 'txn:r1:1');
    final reimbursement = view.txnsOf().firstWhere((txn) => txn.id == 'txn:r1:2');
    expect(wage.categoryId, 'cat:income.salary.wage');
    expect(wage.categoryPath, '工资 / 工资');
    expect(reimbursement.categoryId, 'cat:income.reimbursement.reimbursement');
  });

  test('C-07 资金转移与理财不自动归类', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 3000,
            counterparty: '某餐厅',
            description: '午饭',
            flowHint: FlowHint.transfer,
            row: 1,
          ),
          draft(
            at: DateTime(2026, 11, 9, 13),
            amount: 5000,
            description: '申购基金',
            flowHint: FlowHint.investmentOut,
            row: 2,
          ),
        ]),
      ]),
    );

    expect(view.txnsOf().every((txn) => txn.categoryId == null), isTrue);
  });

  test('C-08 停用类目不再自动命中', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 3000,
            counterparty: '某餐厅',
            description: '午饭',
            categoryHint: '餐饮美食',
          ),
        ]),
        CategoryArchived(
          id: 'archive-food',
          deviceId: 'dev',
          recordedAt: now,
          categoryId: 'cat:expense.food',
          archived: true,
        ),
      ]),
    );

    expect(view.txnsOf().single.categoryId, isNull);
  });

  test('C-09 用户自定义类目可以参与分类与展示', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 3000,
            counterparty: '宠物店',
            description: '猫粮',
          ),
        ]),
        CategoryAdded(
          id: 'custom-pet',
          deviceId: 'dev',
          recordedAt: now,
          categoryId: 'custom-pet',
          name: '宠物',
          parentId: 'cat:expense.shopping',
          categoryKind: CategoryKind.expense,
        ),
        categoryLock('txn:r1:1', 'custom-pet'),
      ]),
    );

    final txn = view.txnsOf().single;
    expect(txn.categoryId, 'custom-pet');
    expect(txn.categoryPath, '购物 / 宠物');
    expect(
      view.categories.selectableOf(CategoryKind.expense).map((c) => c.id),
      contains('custom-pet'),
    );
  });

  test('C-10 类目可以设置自定义图标并恢复默认', () {
    final view = derive(
      fold([
        CategoryAdded(
          id: 'custom-pet',
          deviceId: 'dev',
          recordedAt: now,
          categoryId: 'custom-pet',
          name: '宠物',
          parentId: null,
          categoryKind: CategoryKind.expense,
          iconKey: 'pet',
        ),
        CategoryIconChanged(
          id: 'icon-food',
          deviceId: 'dev',
          recordedAt: now,
          categoryId: 'cat:expense.food',
          iconKey: 'cake',
        ),
        CategoryIconChanged(
          id: 'icon-food-reset',
          deviceId: 'dev',
          recordedAt: now,
          categoryId: 'cat:expense.food',
          iconKey: null,
        ),
      ]),
    );

    expect(view.categories.byId('custom-pet')!.iconKey, 'pet');
    expect(view.categories.byId('cat:expense.food')!.iconKey, isNull);
    expect(view.categories.byId('cat:expense.food')!.name, '餐饮');
  });

  test('C-11 带图标的类目 op 可以 JSON 往返', () {
    Op roundTrip(Op op) =>
        Op.fromJson(jsonDecode(jsonEncode(op.toJson())) as Map<String, Object?>);

    final added = roundTrip(
      CategoryAdded(
        id: 'added',
        deviceId: 'dev',
        recordedAt: now,
        categoryId: 'custom-pet',
        name: '宠物',
        parentId: null,
        categoryKind: CategoryKind.expense,
        iconKey: 'pet',
      ),
    ) as CategoryAdded;
    expect(added.iconKey, 'pet');

    final changed = roundTrip(
      CategoryIconChanged(
        id: 'changed',
        deviceId: 'dev',
        recordedAt: now,
        categoryId: 'cat:expense.food',
        iconKey: 'cake',
      ),
    ) as CategoryIconChanged;
    expect(changed.categoryId, 'cat:expense.food');
    expect(changed.iconKey, 'cake');

    final cleared = roundTrip(
      CategoryIconChanged(
        id: 'cleared',
        deviceId: 'dev',
        recordedAt: now,
        categoryId: 'cat:expense.food',
        iconKey: null,
      ),
    ) as CategoryIconChanged;
    expect(cleared.iconKey, isNull);
  });
}
