import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';

import '../support/capture_test_support.dart';

import 'package:flowledger/application/capture/capture_runner.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/device_bridge.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ports/txn_notifier.dart';
import 'package:flowledger/ui/pages/android_permission_page.dart';

import '../ui/fake_device_bridge.dart';

final class FakeNotifier implements TxnNotifier {
  FakeNotifier(this.state);

  NotifyState state;
  bool grantOnRequest = true;
  int requests = 0;

  @override
  Future<NotifyState> status() async => state;

  @override
  Future<bool> requestPermission() async {
    requests++;
    if (grantOnRequest) state = NotifyState.granted;
    return state == NotifyState.granted;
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

final t0 = DateTime(2026, 11, 17, 10);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class FakeDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

final class FakeWatcher implements BillingWatcher {
  FakeWatcher({
    required this.source,
    this.granted = false,
    this.grantOnRequest = true,
  });

  @override
  final TxnSource source;

  bool granted;
  bool grantOnRequest;
  int permissionCount = 0;

  @override
  Future<WatcherStatus> status() async => WatcherStatus(
    source: source,
    running: granted,
    permissionGranted: granted,
  );

  @override
  Future<List<CapturedEvent>> drain() async => const [];

  @override
  Future<void> ack() async {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {
    permissionCount++;
    if (grantOnRequest) granted = true;
  }
}

Future<CaptureRunner> runnerWith(List<BillingWatcher> watchers) async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  final registry = WatcherRegistry(watchers);
  return CaptureRunner(
    registry: registry,
    capture: CaptureEventsUseCase(
      session: session,
      registry: registry,
      recognizers: legacyRecognitionRegistry(
        notify: parseNotifyEvent,
        sms: parseSmsEvent,
        page: parsePaymentPageEvent,
        method: parsePaymentMethodEvent,
      ),
      diagnostics: FakeDiagnostics(),
    ),
    diagnostics: FakeDiagnostics(),
    device: FakeDeviceBridge(),
  );
}

Future<void> pumpPage(
  WidgetTester tester, {
  required CaptureRunner runner,
  required FakeNotifier notifier,
  required FakeDeviceBridge device,
  required Future<void> Function() onDone,
}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpWidget(
    MaterialApp(
      home: AndroidPermissionPage(
        capture: runner,
        notifier: notifier,
        device: device,
        onDone: onDone,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

/// 走到指定页（页码从 1 开始：1=截图分享识别，2=通知识别，3=更多识别方式）。
Future<void> goToStep(WidgetTester tester, int target) async {
  int current() {
    final label = tester
        .widgetList<Text>(find.byType(Text))
        .map((item) => item.data)
        .firstWhere(
          (data) => data != null && data.startsWith('第 '),
        )!;
    return int.parse(label.split('/').first.replaceAll('第', '').trim());
  }

  while (current() < target) {
    await tester.tap(find.byKey(const ValueKey('onboarding-primary-action')));
    await tester.pumpAndSettle();
  }
}

/// 走到第二页（通知识别）。
Future<void> goToNotifyStep(WidgetTester tester) async => goToStep(tester, 2);

/// 走到第三页（更多识别方式）。
Future<void> goToAdvancedStep(WidgetTester tester) async => goToStep(tester, 3);

/// 滚动到目标控件（页面底部的卡片可能还没被构建）。
Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200, maxScrolls: 20);
  await tester.pumpAndSettle();
}

/// 折叠区里的按钮可能在首屏之外，先滚动到可见再点击。
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('第一页说明截图分享识别，不需要任何权限', (tester) async {
    final watchers = [
      FakeWatcher(source: TxnSource.notify, granted: true),
      FakeWatcher(source: TxnSource.sms, granted: true),
      FakeWatcher(source: TxnSource.page, granted: true),
    ];
    await pumpPage(
      tester,
      runner: await runnerWith(watchers),
      notifier: FakeNotifier(NotifyState.granted),
      device: FakeDeviceBridge(
        healthValue: const DeviceHealthStatus(batteryOptimizationIgnored: true),
      ),
      onDone: () async {},
    );

    expect(find.text('第 1/3 步'), findsOneWidget);
    expect(find.text('截图分享识别'), findsOneWidget);
    // 带图解的说明页。
    expect(find.byKey(const ValueKey('onboarding-share-preview')), findsOneWidget);
    expect(find.textContaining('不需要任何权限'), findsOneWidget);

    // 通知识别在第二页，第一页不出现。
    expect(find.text('通知识别'), findsNothing);
    expect(find.byKey(const ValueKey('onboarding-notify-preview')), findsNothing);
  });

  testWidgets('下一步进入通知识别说明页', (tester) async {
    final watchers = [
      FakeWatcher(source: TxnSource.notify, granted: true),
      FakeWatcher(source: TxnSource.sms, granted: true),
      FakeWatcher(source: TxnSource.page, granted: true),
    ];
    await pumpPage(
      tester,
      runner: await runnerWith(watchers),
      notifier: FakeNotifier(NotifyState.granted),
      device: FakeDeviceBridge(
        healthValue: const DeviceHealthStatus(batteryOptimizationIgnored: true),
      ),
      onDone: () async {},
    );

    await goToNotifyStep(tester);

    expect(find.text('第 2/3 步'), findsOneWidget);
    expect(find.text('通知识别'), findsOneWidget);
    expect(find.byKey(const ValueKey('onboarding-notify-preview')), findsOneWidget);
    expect(find.text('截图分享识别'), findsNothing);
    // 更多识别方式单独占第三页，第二页不出现。
    expect(find.text('更多识别方式'), findsNothing);

    // 可以退回第一页。
    await tester.tap(find.text('上一步'));
    await tester.pumpAndSettle();
    expect(find.text('截图分享识别'), findsOneWidget);
  });

  testWidgets('第二页可以直接开启通知使用权', (tester) async {
    final notifyWatcher = FakeWatcher(source: TxnSource.notify);
    final watchers = [
      notifyWatcher,
      FakeWatcher(source: TxnSource.sms, granted: true),
      FakeWatcher(source: TxnSource.page, granted: true),
    ];
    await pumpPage(
      tester,
      runner: await runnerWith(watchers),
      notifier: FakeNotifier(NotifyState.granted),
      device: FakeDeviceBridge(
        healthValue: const DeviceHealthStatus(batteryOptimizationIgnored: true),
      ),
      onDone: () async {},
    );

    await goToNotifyStep(tester);

    expect(notifyWatcher.permissionCount, 0);
    await scrollTo(
      tester,
      find.byKey(const ValueKey('permission-enable-notificationAccess')),
    );
    await tester.tap(
      find.byKey(const ValueKey('permission-enable-notificationAccess')),
    );
    await tester.pumpAndSettle();
    expect(notifyWatcher.permissionCount, 1);
  });

  testWidgets('更多识别方式单独放在第三页，可以开启无障碍识别', (
    tester,
  ) async {
    final pageWatcher = FakeWatcher(source: TxnSource.page);
    final watchers = [
      FakeWatcher(source: TxnSource.notify, granted: true),
      FakeWatcher(source: TxnSource.sms, granted: true),
      pageWatcher,
    ];
    await pumpPage(
      tester,
      runner: await runnerWith(watchers),
      notifier: FakeNotifier(NotifyState.granted),
      device: FakeDeviceBridge(
        healthValue: const DeviceHealthStatus(batteryOptimizationIgnored: true),
      ),
      onDone: () async {},
    );

    // 前两页不出现更多识别方式。
    await goToNotifyStep(tester);
    expect(find.text('更多识别方式'), findsNothing);
    expect(
      find.byKey(const ValueKey('permission-enable-accessibility')),
      findsNothing,
    );

    await goToAdvancedStep(tester);

    expect(find.text('第 3/3 步'), findsOneWidget);
    expect(find.text('更多识别方式'), findsOneWidget);
    expect(find.text('无障碍识别'), findsOneWidget);
    await tapVisible(
      tester,
      find.byKey(const ValueKey('permission-enable-accessibility')),
    );
    expect(pageWatcher.permissionCount, 1);
  });

  testWidgets('引导页不再提供无障碍读屏与截图识别开关', (tester) async {
    final watchers = [
      FakeWatcher(source: TxnSource.notify, granted: true),
      FakeWatcher(source: TxnSource.sms, granted: true),
      FakeWatcher(source: TxnSource.page, granted: true),
    ];
    await pumpPage(
      tester,
      runner: await runnerWith(watchers),
      notifier: FakeNotifier(NotifyState.granted),
      device: FakeDeviceBridge(
        healthValue: const DeviceHealthStatus(batteryOptimizationIgnored: true),
      ),
      onDone: () async {},
    );

    await goToAdvancedStep(tester);

    // 无障碍识别方式改为在「设置 → 高级 → 无障碍识别管理」里配置。
    expect(find.byKey(const ValueKey('page-read-switch')), findsNothing);
    expect(find.byKey(const ValueKey('page-ocr-switch')), findsNothing);
    expect(find.byKey(const ValueKey('page-ocr-switch')), findsNothing);
    expect(find.textContaining('无障碍识别管理'), findsOneWidget);
  });

  testWidgets('第三页可以进入账本', (tester) async {
    final watchers = [
      FakeWatcher(source: TxnSource.notify, granted: true),
      FakeWatcher(source: TxnSource.sms, granted: true),
      FakeWatcher(source: TxnSource.page, granted: true),
    ];
    var done = 0;
    await pumpPage(
      tester,
      runner: await runnerWith(watchers),
      notifier: FakeNotifier(NotifyState.granted),
      device: FakeDeviceBridge(
        healthValue: const DeviceHealthStatus(batteryOptimizationIgnored: true),
      ),
      onDone: () async => done++,
    );

    expect(done, 0);
    await goToAdvancedStep(tester);
    await tester.tap(find.text('进入账本'));
    await tester.pumpAndSettle();
    expect(done, 1);
  });

  testWidgets('进入页面不自动请求权限，逐项点击才请求', (tester) async {
    final watchers = [
      FakeWatcher(source: TxnSource.notify, granted: true),
      FakeWatcher(source: TxnSource.sms),
      FakeWatcher(source: TxnSource.page, granted: true),
    ];
    final notifier = FakeNotifier(NotifyState.denied);
    final device = FakeDeviceBridge();
    var done = 0;
    await pumpPage(
      tester,
      runner: await runnerWith(watchers),
      notifier: notifier,
      device: device,
      onDone: () async => done++,
    );

    expect(watchers[1].permissionCount, 0);
    expect(notifier.requests, 0);
    expect(device.requestBatteryCount, 0);

    await goToAdvancedStep(tester);

    await tapVisible(
      tester,
      find.byKey(const ValueKey('permission-enable-sms')),
    );
    expect(watchers[1].permissionCount, 1);
    expect(notifier.requests, 0);

    await tapVisible(
      tester,
      find.byKey(const ValueKey('permission-enable-notifications')),
    );
    expect(notifier.requests, 1);

    await tapVisible(
      tester,
      find.byKey(const ValueKey('permission-enable-battery')),
    );
    expect(device.requestBatteryCount, 1);

    expect(done, 0);
    await tester.tap(find.text('进入账本'));
    await tester.pumpAndSettle();
    expect(done, 1);
  });

  testWidgets('从通知使用权设置页返回后只刷新状态，不自动继续', (tester) async {
    final notifyWatcher = FakeWatcher(
      source: TxnSource.notify,
      grantOnRequest: false,
    );
    final pageWatcher = FakeWatcher(
      source: TxnSource.page,
      grantOnRequest: false,
    );
    final watchers = [
      notifyWatcher,
      FakeWatcher(source: TxnSource.sms, granted: true),
      pageWatcher,
    ];
    final device = FakeDeviceBridge(
      healthValue: const DeviceHealthStatus(batteryOptimizationIgnored: true),
    );
    var done = 0;
    await pumpPage(
      tester,
      runner: await runnerWith(watchers),
      notifier: FakeNotifier(NotifyState.granted),
      device: device,
      onDone: () async => done++,
    );

    await goToNotifyStep(tester);

    expect(notifyWatcher.permissionCount, 0);
    await scrollTo(
      tester,
      find.byKey(const ValueKey('permission-enable-notificationAccess')),
    );
    await tester.tap(
      find.byKey(const ValueKey('permission-enable-notificationAccess')),
    );
    await tester.pumpAndSettle();
    expect(notifyWatcher.permissionCount, 1);
    expect(pageWatcher.permissionCount, 0);
    await scrollTo(tester, find.text('返回后自动刷新'));
    expect(find.text('返回后自动刷新'), findsOneWidget);

    notifyWatcher.granted = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(pageWatcher.permissionCount, 0);
    await goToAdvancedStep(tester);
    await tapVisible(
      tester,
      find.byKey(const ValueKey('permission-enable-accessibility')),
    );
    expect(pageWatcher.permissionCount, 1);
    expect(done, 0);
  });

  testWidgets('自启动可以手动确认', (tester) async {
    final pageWatcher = FakeWatcher(
      source: TxnSource.page,
      grantOnRequest: false,
    );
    final watchers = [
      FakeWatcher(source: TxnSource.notify, granted: true),
      FakeWatcher(source: TxnSource.sms, granted: true),
      pageWatcher,
    ];
    final device = FakeDeviceBridge(
      healthValue: const DeviceHealthStatus(batteryOptimizationIgnored: true),
    );
    var done = 0;
    await pumpPage(
      tester,
      runner: await runnerWith(watchers),
      notifier: FakeNotifier(NotifyState.granted),
      device: device,
      onDone: () async => done++,
    );

    await goToAdvancedStep(tester);

    await tapVisible(
      tester,
      find.byKey(const ValueKey('permission-enable-accessibility')),
    );
    expect(pageWatcher.permissionCount, 1);
    await tapVisible(tester, find.text('我已允许'));

    expect(device.confirmAutoStartCount, 1);
    expect(done, 0);
  });

  testWidgets('跳过引导直接进入账本', (tester) async {
    final watchers = [
      FakeWatcher(source: TxnSource.notify, granted: true),
      FakeWatcher(source: TxnSource.sms, granted: true),
      FakeWatcher(source: TxnSource.page, granted: true),
    ];
    var done = 0;
    await pumpPage(
      tester,
      runner: await runnerWith(watchers),
      notifier: FakeNotifier(NotifyState.granted),
      device: FakeDeviceBridge(
        healthValue: const DeviceHealthStatus(batteryOptimizationIgnored: true),
      ),
      onDone: () async => done++,
    );

    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(done, 1);
  });
}
