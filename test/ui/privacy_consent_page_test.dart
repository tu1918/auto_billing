import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/ui/pages/privacy_consent_page.dart';

Future<UiPrefsUseCase> _prefs() async {
  final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore(consented: false));
  await prefs.load();
  return prefs;
}

Future<void> _pump(
  WidgetTester tester,
  UiPrefsUseCase prefs, {
  required Future<void> Function() onAccepted,
  required Future<void> Function() onDeclined,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: PrivacyConsentPage(
        prefs: prefs,
        onAccepted: onAccepted,
        onDeclined: onDeclined,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('两个勾选都完成前不能同意', (tester) async {
    final prefs = await _prefs();
    var accepted = 0;
    await _pump(
      tester,
      prefs,
      onAccepted: () async => accepted++,
      onDeclined: () async {},
    );

    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('privacy-accept-button')),
    );
    expect(button.onPressed, isNull);
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('privacy-read-checkbox')),
          )
          .onChanged,
      isNull,
    );

    await tester.tap(find.text('《隐私政策》'));
    await tester.pumpAndSettle();
    expect(find.text('请滑动到文末'), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, -20000));
    await tester.pumpAndSettle();
    expect(find.text('我已阅读到底'), findsOneWidget);
    await tester.tap(find.text('我已阅读到底'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('privacy-read-checkbox')),
          )
          .onChanged,
      isNotNull,
    );

    await tester.tap(find.byKey(const ValueKey('privacy-read-checkbox')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('privacy-accept-button')),
          )
          .onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const ValueKey('privacy-sensitive-checkbox')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('privacy-accept-button')),
          )
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.byKey(const ValueKey('privacy-accept-button')));
    await tester.pumpAndSettle();

    expect(accepted, 1);
    expect(prefs.privacyAccepted, isTrue);
  });

  testWidgets('拒绝后记录版本并进入仅手动记账', (tester) async {
    final prefs = await _prefs();
    var declined = 0;
    await _pump(
      tester,
      prefs,
      onAccepted: () async {},
      onDeclined: () async => declined++,
    );

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('privacy-decline-button')),
      300,
    );
    await tester.tap(find.byKey(const ValueKey('privacy-decline-button')));
    await tester.pumpAndSettle();

    expect(declined, 1);
    expect(prefs.privacyAccepted, isFalse);
    expect(prefs.privacyDeclined, isTrue);
  });
}
