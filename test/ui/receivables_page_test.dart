import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/pages/receivables_page.dart';

final t0 = DateTime(2026, 11, 10, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> sessionWithExpenses(List<int> amounts) async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  await session.run((tx) async {
    tx.append(
      (opId, now) => Parsed(
        id: opId,
        deviceId: tx.deviceId,
        recordedAt: now,
        rawId: 'raw-expense',
        parserVersion: 1,
        drafts: [
          for (var i = 0; i < amounts.length; i++)
            TxnDraft(
              accountHint: '零钱',
              occurredAt: DateTime(2026, 11, 9, 12),
              amountCents: amounts[i],
              direction: Direction.outflow,
              counterparty: '某酒店${i + 1}',
              description: '差旅住宿${i + 1}',
              externalId: null,
              status: TxnStatus.ok,
              flowHint: FlowHint.none,
              rowIndex: i + 1,
            ),
        ],
        issues: const [],
      ),
    );
  });
  return session;
}

void main() {
  testWidgets('待收页可全选并批量记收回', (tester) async {
    final session = await sessionWithExpenses([10000, 6000]);
    final advances = AdvanceUseCase(session: session);
    await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '甲公司',
    );
    await advances.markReimbursable(
      txnId: 'txn:raw-expense:2',
      externalParty: '乙公司',
    );

    await tester.pumpWidget(
      MaterialApp(home: ReceivablesPage(session: session)),
    );
    await tester.pumpAndSettle();

    expect(find.text('待收合计'), findsOneWidget);
    expect(find.text('报销垫付 · 甲公司'), findsOneWidget);
    expect(find.text('报销垫付 · 乙公司'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('receivables-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 笔 · ¥ 160.00'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('receivables-settle')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('记收回')),
    );
    await tester.pumpAndSettle();

    expect(session.view.borrows.every((borrow) => borrow.isSettled), isTrue);
    expect(find.text('没有待收款项'), findsOneWidget);
  });

  testWidgets('待收页可批量结束没有收回的垫付', (tester) async {
    final session = await sessionWithExpenses([5000]);
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '甲公司',
    );

    await tester.pumpWidget(
      MaterialApp(home: ReceivablesPage(session: session)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ValueKey('receivable-select-$borrowId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('receivables-close')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('结束')),
    );
    await tester.pumpAndSettle();

    expect(session.view.borrows.single.cancelled, isTrue);
    expect(find.text('没有待收款项'), findsOneWidget);
  });
}
