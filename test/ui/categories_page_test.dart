import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/pages/categories_page.dart';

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

void main() {
  testWidgets('类目页可以新增大类并切换收入类目', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();

    await tester.pumpWidget(
      MaterialApp(home: CategoriesPage(session: session)),
    );
    await tester.pumpAndSettle();

    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('工资'), findsNothing);

    await tester.tap(find.text('新增支出大类'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '宠物');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(
      session.view.categories
          .rootsOf(CategoryKind.expense)
          .any((category) => category.name == '宠物'),
      isTrue,
    );

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    expect(find.text('工资'), findsWidgets);
    expect(find.text('餐饮'), findsNothing);
  });
}
