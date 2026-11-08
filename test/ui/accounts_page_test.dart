import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ui/pages/accounts_page.dart';

final t0 = DateTime(2026, 12, 1, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> importedSession() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await ImportBillUseCase(session: session, decode: decodeCsvBytes)(
    bytes: File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
    source: BillSource.wechatCsv,
    rangeStart: DateTime(2026, 10, 1),
    rangeEnd: DateTime(2026, 11, 30),
  );
  return session;
}

void main() {
  testWidgets('认领账户后列表移动到已认领并写回账本', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(
      MaterialApp(
        home: AccountsPage(
          session: session,
          claim: ClaimAccountUseCase(session: session),
        ),
      ),
    );

    expect(find.text('账户认领'), findsOneWidget);
    expect(find.text('待认领'), findsOneWidget);
    expect(find.text('认领'), findsNWidgets(2));

    final wechatTile =
        find.ancestor(of: find.text('零钱'), matching: find.byType(ListTile));
    await tester.tap(
      find.descendant(of: wechatTile, matching: find.text('认领')),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), '100.00');
    await tester.tap(find.widgetWithText(FilledButton, '认领'));
    await tester.pumpAndSettle();

    expect(find.text('已认领'), findsOneWidget);
    expect(find.textContaining('已更新'), findsOneWidget);

    final account = session.view.accounts
        .firstWhere((item) => item.id == 'acct:零钱');
    expect(account.claimed, isTrue);
    expect(account.openingBalanceCents, 10000);
    expect(session.view.assetsCents, 10000);
  });

  testWidgets('金额不合法时留在对话框里提示', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(
      MaterialApp(
        home: AccountsPage(
          session: session,
          claim: ClaimAccountUseCase(session: session),
        ),
      ),
    );

    await tester.tap(find.text('认领').first);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), 'abc');
    await tester.tap(find.widgetWithText(FilledButton, '认领'));
    await tester.pumpAndSettle();

    expect(find.text('请输入有效金额，例如 1234.56'), findsOneWidget);
    expect(session.view.assetsCents, 0);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });
}
