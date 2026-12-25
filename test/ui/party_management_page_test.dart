import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/ui/pages/party_management_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('债务往来列表整行进详情，重命名与停用收在详情页更多操作里', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await AdvanceUseCase(session: session).createReceivable(
      externalParty: '小王',
      amountCents: 10000,
      borrowedAt: DateTime(2026, 12, 5, 12),
      reason: '借款',
    );
    await tester.pumpWidget(
      MaterialApp(home: PartyManagementPage(session: session)),
    );
    await tester.pumpAndSettle();

    // 列表行只做预览：没有三点菜单，整行点进对象详情。
    expect(find.byKey(const ValueKey('party-menu-小王')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('party-manage-小王')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('party-detail-toolbar')),
      findsOneWidget,
    );

    // 重命名收在详情页右上「更多操作」里。
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('party-detail-rename')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('party-name-field')),
      '小王同学',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(session.view.parties.byName('小王同学'), isNotNull);
    expect(session.view.parties.byName('小王'), isNull);

    // 停用同一入口，停用后该对象从选择器隐藏。
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('party-detail-archive')));
    await tester.pumpAndSettle();
    expect(session.view.parties.byName('小王同学')!.archived, isTrue);
  });
}
