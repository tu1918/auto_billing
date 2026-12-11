import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/rules/category_classify.dart';
import 'package:flowledger/ui/widgets/txn_detail_sheet.dart';

const _wechat = Account(
  id: 'acct:零钱',
  displayName: '微信零钱',
  type: AccountType.wechatWallet,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

const _bank = Account(
  id: 'acct:银行卡',
  displayName: '招商银行',
  type: AccountType.bankCard,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

Txn _txn() => Txn(
  id: 'txn',
  accountId: _wechat.id,
  occurredAt: DateTime(2026, 12, 9, 12),
  amountCents: 12860,
  direction: Direction.outflow,
  counterparty: '盒马鲜生',
  description: '今晚的菜和水果',
  externalId: '4200002',
  status: TxnStatus.ok,
  flow: FlowKind.expense,
  sources: const {TxnSource.csv},
  groupId: null,
  rawId: 'raw',
  rowIndex: 1,
  platforms: const {TxnPlatform.wechat},
  layer: PaymentLayer.leg,
  categoryId: 'cat:expense.food.lunch',
  categoryPath: '餐饮 / 午餐',
  categorySource: CategorySource.user,
  billCategoryHint: '食品生鲜',
);

LedgerView _view() => LedgerView(
  accounts: const [_wechat, _bank],
  txns: [_txn()],
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: const [],
  balancesCents: {_wechat.id: 0, _bank.id: 0},
  netInvestedCents: const {},
  categories: const CategoryTree(nodes: builtInCategories),
  paths: const [],
);

TxnDetailActions _actions({
  Future<void> Function(String accountId)? setAccount,
  Future<void> Function(String counterparty)? setCounterparty,
  Future<void> Function({String? title, int? amountCents, String? description})?
  setDetails,
}) => (
  setFlow: (_) async {},
  setTransfer: ({
    String? fromAccountId,
    String? toAccountId,
    required bool needsRepay,
  }) async {},
  setAccount: setAccount ?? (_) async {},
  setCounterparty: setCounterparty ?? (_) async {},
  setCategory: (_) async {},
  setDetails:
      setDetails ??
      ({String? title, int? amountCents, String? description}) async {},
  delete: () async {},
  onChanged: null,
);

Future<void> _pumpSheet(
  WidgetTester tester, {
  required TxnDetailActions actions,
  Txn? txn,
  AdvanceActions? advanceActions,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showTxnDetailSheet(
                context,
                txn: txn ?? _txn(),
                view: _view(),
                actions: actions,
                advanceActions: advanceActions,
              ),
              child: const Text('打开详情'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开详情'));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  testWidgets('D-01 分类页与记一笔共用收支分组，资金转移归入不计入', (tester) async {
    await _pumpSheet(tester, actions: _actions());

    expect(find.text('流水详情'), findsNothing);
    expect(
      find.byKey(const ValueKey('txn-classification-button')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.lunch_dining), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('txn-classification-button')));
    await tester.pumpAndSettle();

    expect(find.text('修改分类'), findsOneWidget);
    expect(find.byKey(const ValueKey('entry-primary-group')), findsOneWidget);
    expect(find.text('收入'), findsOneWidget);
    expect(find.text('待收'), findsOneWidget);
    // 周期是方式不是类型：修改分类的记法里不再有方式型选项。
    expect(find.text('周期性支出'), findsNothing);
    expect(find.text('资金转移'), findsNothing);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('entry-variant-receivable')),
          )
          .selected,
      isFalse,
    );

    await tester.tap(find.text('不计入'));
    await tester.pumpAndSettle();
    expect(find.text('资金转移'), findsOneWidget);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    expect(find.text('待还'), findsOneWidget);
    expect(find.text('周期性收入'), findsNothing);
  });

  testWidgets('D-02 账户行直接展开下拉并保存选择', (tester) async {
    String? changed;
    await _pumpSheet(
      tester,
      actions: _actions(setAccount: (id) async => changed = id),
    );

    await tester.tap(find.byKey(const ValueKey('txn-account-dropdown')));
    await tester.pumpAndSettle();
    expect(find.text('招商银行'), findsOneWidget);

    await tester.tap(find.text('招商银行'));
    await tester.pumpAndSettle();

    expect(changed, _bank.id);
  });

  testWidgets('D-03 对方和说明无需全局编辑即可修改', (tester) async {
    String? counterparty;
    String? savedDescription;
    await _pumpSheet(
      tester,
      actions: _actions(
        setCounterparty: (value) async => counterparty = value,
        setDetails:
            ({String? title, int? amountCents, String? description}) async {
              savedDescription = description;
            },
      ),
    );

    await tester.tap(find.byKey(const ValueKey('txn-edit-counterparty')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '街角咖啡');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(counterparty, '街角咖啡');

    await tester.tap(find.byKey(const ValueKey('txn-edit-description')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '和朋友');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(savedDescription, '和朋友');
  });

  testWidgets('D-04 更多信息直接展示且不再展示账单分类', (tester) async {
    await _pumpSheet(tester, actions: _actions());

    expect(find.text('更多信息'), findsOneWidget);
    expect(find.text('账单分类'), findsNothing);
    expect(find.text('归类来源'), findsOneWidget);
    expect(find.text('账单分类'), findsNothing);
  });

  testWidgets('D-05 卡片图标和编辑标签共用左侧基线', (tester) async {
    await _pumpSheet(tester, actions: _actions());

    final icon = find.byKey(const ValueKey('txn-account-leading'));
    final counterparty = find.byKey(
      const ValueKey('txn-edit-counterparty-label'),
    );
    final description = find.byKey(
      const ValueKey('txn-edit-description-label'),
    );

    expect(icon, findsOneWidget);
    expect(counterparty, findsOneWidget);
    expect(description, findsOneWidget);
    final left = tester.getTopLeft(icon).dx;
    expect(tester.getTopLeft(counterparty).dx, left);
    expect(tester.getTopLeft(description).dx, left);
  });

  testWidgets('D-06 收入底部提供待还主按钮和删除描边按钮', (tester) async {
    String? markedTxn;
    final income = _txn().copyWith(
      direction: Direction.inflow,
      flow: FlowKind.income,
    );
    await _pumpSheet(
      tester,
      txn: income,
      actions: _actions(),
      advanceActions: AdvanceActions(
        markReimbursable: ({
          required txnId,
          required externalParty,
          dueAt,
          reason,
        }) async {},
        markPayable:
            ({required txnId, required externalParty, dueAt, reason}) async {
              markedTxn = txnId;
            },
        settle: ({required borrowId, required amountCents, txnId}) async {},
        close: (_) async {},
        cancel: (_) async {},
      ),
    );

    final mark = find.byKey(const ValueKey('txn-mark-payable'));
    final delete = find.byKey(const ValueKey('txn-delete'));
    expect(find.text('标记为待还'), findsOneWidget);
    expect(tester.widget(mark), isA<FilledButton>());
    expect(tester.widget(delete), isA<OutlinedButton>());
    expect(tester.getSize(mark).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(delete).height, tester.getSize(mark).height);

    await tester.tap(mark);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '小李');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('party-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '标记'));
    await tester.pumpAndSettle();

    expect(markedTxn, income.id);
  });
}
