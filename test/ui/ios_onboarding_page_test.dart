import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ui/pages/ios_onboarding_page.dart';

import 'phone_viewport.dart';

void main() {
  testWidgets('I-10 六步引导可翻页并完成', (tester) async {
    usePhoneHeight(tester);
    var done = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: IosOnboardingPage(
          onDone: () async {
            done++;
          },
        ),
      ),
    );

    expect(find.text('第 1/6 步'), findsOneWidget);

    for (var step = 1; step < 4; step++) {
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
    }
    expect(find.text('第 4/6 步'), findsOneWidget);
    expect(find.text('可选'), findsOneWidget);

    for (var step = 4; step < 6; step++) {
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
    }
    expect(find.text('第 6/6 步'), findsOneWidget);

    await tester.tap(find.text('开始使用'));
    await tester.pumpAndSettle();
    expect(done, 1);
  });

  testWidgets('I-11 跳过也完成，不留在引导里反复打扰', (tester) async {
    usePhoneHeight(tester);
    var done = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: IosOnboardingPage(
          onDone: () async {
            done++;
          },
        ),
      ),
    );

    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(done, 1);
  });
}
