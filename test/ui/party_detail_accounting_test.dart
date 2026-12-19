import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/pages/party_detail_page.dart';

final _now = DateTime(2026, 12, 1, 12);

final class _Clock implements Clock {
  @override
  DateTime now() => _now;
}

final class _Ids implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

void main() {
  testWidgets('PD-01 待收对象分别显示名义金额与预计可收回金额，并可调整', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _Clock(),
      idGen: _Ids(),
      deviceId: 'dev',
    );
    await session.load();
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.createReceivable(
      externalParty: '小王',
      amountCents: 10000,
      borrowedAt: _now,
      reason: '借款',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PartyDetailPage(session: session, partyName: '小王'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('预计可收回'), findsOneWidget);
    expect(find.text('名义金额'), findsOneWidget);
    expect(find.byKey(const ValueKey('party-nominal-total')), findsOneWidget);
    expect(
      find.byKey(ValueKey('party-estimate-recoverable-$borrowId')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(ValueKey('party-estimate-recoverable-$borrowId')),
    );
    await tester.pumpAndSettle();
    expect(find.text('设置预计可收回'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('recoverable-estimate-field')),
      '60',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(session.view.borrows.single.estimatedLossCents, 4000);
    expect(session.view.borrows.single.recoverableCents, 6000);
    expect(find.text('¥ 60.00'), findsWidgets);
    expect(find.textContaining('预计损失 ¥ 40.00'), findsWidgets);
  });
}
