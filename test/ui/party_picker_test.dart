import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/party.dart';
import 'package:flowledger/ui/widgets/party_picker.dart';

LedgerView viewWithParties(List<Party> parties) => LedgerView(
  accounts: const [],
  txns: const [],
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: const [],
  balancesCents: const {},
  netInvestedCents: const {},
  parties: PartyBook(parties: parties),
);

LedgerView viewWithPartiesAndBorrows({
  required List<Party> parties,
  required List<Borrow> borrows,
}) => LedgerView(
  accounts: const [],
  txns: const [],
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: borrows,
  balancesCents: const {},
  netInvestedCents: const {},
  parties: PartyBook(parties: parties),
);

Future<ValueNotifier<PartySelection?>> openPicker(
  WidgetTester tester,
  LedgerView view,
) async {
  final picked = ValueNotifier<PartySelection?>(null);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              picked.value = await showPartyPicker(context, view: view);
            },
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
  return picked;
}

void main() {
  testWidgets('选择已有对象时不再新建', (tester) async {
    final view = viewWithParties([
      const Party(id: 'p1', name: '示例公司', note: '差旅报销'),
    ]);
    final picked = await openPicker(tester, view);

    expect(find.text('示例公司'), findsOneWidget);
    expect(find.text('差旅报销'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('party-option-示例公司')));
    await tester.pumpAndSettle();

    expect(picked.value?.name, '示例公司');
    expect(picked.value?.isNew, isFalse);
  });

  testWidgets('输入新名称后可以临时新建，停用对象不出现', (tester) async {
    final view = viewWithParties([
      const Party(id: 'p1', name: '示例公司'),
      const Party(id: 'p2', name: '已停用', archived: true),
    ]);
    final picked = await openPicker(tester, view);

    expect(find.text('已停用'), findsNothing);

    await tester.enterText(find.byType(TextField), '新项目');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('party-create')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('party-create')));
    await tester.pumpAndSettle();

    expect(picked.value?.name, '新项目');
    expect(picked.value?.isNew, isTrue);
  });

  testWidgets('选择器列出全部对象，备注显示净头寸', (tester) async {
    final view = viewWithPartiesAndBorrows(
      parties: const [Party(id: 'p3', name: '两清朋友')],
      borrows: [
        Borrow(
          id: 'b1',
          fromAccountId: null,
          toAccountId: null,
          amountCents: 5000,
          borrowedAt: DateTime(2026, 11, 1),
          dueAt: null,
          reason: '',
          repaidCents: 0,
          advanceKind: AdvanceKind.loan,
          externalParty: '待收公司',
        ),
        Borrow(
          id: 'b2',
          fromAccountId: null,
          toAccountId: null,
          amountCents: 8000,
          borrowedAt: DateTime(2026, 11, 2),
          dueAt: null,
          reason: '',
          repaidCents: 0,
          advanceKind: AdvanceKind.debt,
          externalParty: '待还银行',
        ),
        Borrow(
          id: 'b3',
          fromAccountId: null,
          toAccountId: null,
          amountCents: 3000,
          borrowedAt: DateTime(2026, 11, 3),
          dueAt: null,
          reason: '',
          repaidCents: 3000,
          advanceKind: AdvanceKind.loan,
          externalParty: '两清朋友',
        ),
      ],
    );
    await openPicker(tester, view);

    expect(find.text('搜索或新建往来对象'), findsOneWidget);
    expect(find.text('待收公司'), findsOneWidget);
    expect(find.text('待还银行'), findsOneWidget);
    expect(find.text('两清朋友'), findsOneWidget);
    expect(find.text('待收 ¥50.00'), findsOneWidget);
    expect(find.text('待还 ¥80.00'), findsOneWidget);
    expect(find.text('无债'), findsOneWidget);
  });
}
