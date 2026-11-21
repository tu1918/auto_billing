import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ports/txn_notifier.dart';
import 'package:flowledger/ui/pages/ios_onboarding_page.dart';

import 'fake_device_bridge.dart';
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

  testWidgets('引导页可直接打开快捷指令、设置并导入截图', (tester) async {
    usePhoneHeight(tester);
    final device = FakeDeviceBridge()..importScreenshotMessage = '已记录 1 笔，待确认';
    final notifier = _RecordingNotifier();

    await tester.pumpWidget(
      MaterialApp(
        home: IosOnboardingPage(
          device: device,
          notifier: notifier,
          onDone: () async {},
        ),
      ),
    );

    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ios-onboarding-notify')));
    await tester.pumpAndSettle();
    expect(notifier.requests, 1);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ios-onboarding-shortcuts')));
    await tester.tap(find.byKey(const ValueKey('ios-onboarding-app-settings')));
    await tester.tap(
      find.byKey(const ValueKey('ios-onboarding-import-screenshot')),
    );
    await tester.pumpAndSettle();

    expect(device.openShortcutsCount, 1);
    expect(device.openAppSettingsCount, 1);
    expect(device.importScreenshotCount, 1);
    expect(find.text('已记录 1 笔，待确认'), findsOneWidget);
  });
}

final class _RecordingNotifier implements TxnNotifier {
  int requests = 0;

  @override
  Future<NotifyState> status() async => NotifyState.denied;

  @override
  Future<bool> requestPermission() async {
    requests++;
    return true;
  }

  @override
  Future<void> openSettings() async {}

  @override
  Future<bool> notifyNewTxns(int count, {String? txnId}) async => true;

  @override
  Future<bool> notifyAccountConfirmation(int count, {String? txnId}) async =>
      true;

  @override
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  }) async => true;

  @override
  Stream<String> get openTxnRequests => const Stream.empty();

  @override
  Future<String?> takePendingTxnId() async => null;
}
