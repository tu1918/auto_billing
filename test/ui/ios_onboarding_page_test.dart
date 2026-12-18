import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ports/txn_notifier.dart';
import 'package:flowledger/ui/pages/ios_onboarding_page.dart';

import 'fake_device_bridge.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('首次引导只保留两步，不强迫用户配置快捷指令', (tester) async {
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

    expect(find.text('第 1/2 步'), findsOneWidget);
    expect(find.text('先记第一笔'), findsOneWidget);
    expect(find.text('打开快捷指令'), findsNothing);
    expect(find.text('银行短信'), findsNothing);
    expect(find.text('来源提示'), findsNothing);
    expect(
      find.byKey(const ValueKey('ios-onboarding-import-screenshot')),
      findsOneWidget,
    );

    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('第 2/2 步'), findsOneWidget);
    expect(find.byKey(const ValueKey('ios-onboarding-notify')), findsOneWidget);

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

  testWidgets('首次引导可以请求通知权限', (tester) async {
    usePhoneHeight(tester);
    final notifier = _RecordingNotifier();

    await tester.pumpWidget(
      MaterialApp(
        home: IosOnboardingPage(notifier: notifier, onDone: () async {}),
      ),
    );

    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ios-onboarding-notify')));
    await tester.pumpAndSettle();

    expect(notifier.requests, 1);
    expect(find.text('已允许新流水提醒'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('设置里的进阶页包含快捷指令与可选自动化', (tester) async {
    usePhoneHeight(tester);
    final device = FakeDeviceBridge()..importScreenshotMessage = '已记录 1 笔，待确认';

    await tester.pumpWidget(
      MaterialApp(
        home: IosOnboardingPage(
          device: device,
          advancedSetup: true,
          onDone: () async {},
        ),
      ),
    );

    expect(find.text('iOS 进阶设置 · 1/3'), findsOneWidget);
    expect(find.text('支付截图快捷指令'), findsOneWidget);
    expect(find.text('银行短信'), findsNothing);
    expect(find.text('来源提示'), findsNothing);
    expect(
      find.byKey(const ValueKey('ios-onboarding-shortcut-setup')),
      findsOneWidget,
    );
    expect(find.text('一键配置快捷指令'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('ios-onboarding-app-settings')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('ios-onboarding-import-screenshot')),
      findsOneWidget,
    );

    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('iOS 进阶设置 · 2/3'), findsOneWidget);
    expect(find.text('银行短信'), findsOneWidget);
    expect(find.text('可选'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('ios-onboarding-shortcuts')),
      findsOneWidget,
    );

    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('iOS 进阶设置 · 3/3'), findsOneWidget);
    expect(find.text('来源提示'), findsOneWidget);
    expect(find.text('可选'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('ios-onboarding-shortcuts')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('ios-onboarding-shortcuts')));
    await tester.pumpAndSettle();
    expect(device.openShortcutsCount, 1);
  });

  testWidgets('进阶页可以导入截图并打开系统设置', (tester) async {
    usePhoneHeight(tester);
    final device = FakeDeviceBridge()..importScreenshotMessage = '已记录 1 笔，待确认';

    await tester.pumpWidget(
      MaterialApp(
        home: IosOnboardingPage(
          device: device,
          advancedSetup: true,
          onDone: () async {},
        ),
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey('ios-onboarding-shortcut-setup')),
    );
    await tester.tap(find.byKey(const ValueKey('ios-onboarding-app-settings')));
    await tester.tap(
      find.byKey(const ValueKey('ios-onboarding-import-screenshot')),
    );
    await tester.pumpAndSettle();

    expect(device.openPaymentShortcutSetupCount, 1);
    expect(device.openShortcutsCount, 0);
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
  Future<bool> notifyCaptureMissed() async => true;

  @override
  Stream<String> get openTxnRequests => const Stream.empty();

  @override
  Future<String?> takePendingTxnId() async => null;
}
