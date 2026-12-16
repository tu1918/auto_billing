import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';

import '../support/capture_test_support.dart';

import 'package:flowledger/application/capture/capture_runner.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/device_bridge.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ports/txn_notifier.dart';
import 'package:flowledger/ui/pages/android_permission_page.dart';
import 'package:flowledger/ui/widgets/ledger_controls.dart';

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
  UiPrefsUseCase? uiPrefs,
}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpWidget(
    MaterialApp(
      home: AndroidPermissionPage(
        capture: runner,
        notifier: notifier,
        device: device,
        uiPrefs: uiPrefs,
        onDone: onDone,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('权限都开启时由用户进入账本', (tester) async {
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

    await tester.tap(find.byKey(const ValueKey('permission-enable-sms')));
    await tester.pumpAndSettle();
    expect(watchers[1].permissionCount, 1);
    expect(notifier.requests, 0);

    await tester.tap(
      find.byKey(const ValueKey('permission-enable-notifications')),
    );
    await tester.pumpAndSettle();
    expect(notifier.requests, 1);

    await tester.tap(find.byKey(const ValueKey('permission-enable-battery')));
    await tester.pumpAndSettle();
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

    expect(notifyWatcher.permissionCount, 0);
    await tester.tap(
      find.byKey(const ValueKey('permission-enable-notificationAccess')),
    );
    await tester.pumpAndSettle();
    expect(notifyWatcher.permissionCount, 1);
    expect(pageWatcher.permissionCount, 0);
    expect(find.text('返回后自动刷新'), findsOneWidget);

    notifyWatcher.granted = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(pageWatcher.permissionCount, 0);
    await tester.tap(
      find.byKey(const ValueKey('permission-enable-accessibility')),
    );
    await tester.pumpAndSettle();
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

    await tester.tap(
      find.byKey(const ValueKey('permission-enable-accessibility')),
    );
    await tester.pumpAndSettle();
    expect(pageWatcher.permissionCount, 1);
    await tester.tap(find.text('我已允许'));
    await tester.pumpAndSettle();

    expect(device.confirmAutoStartCount, 1);
    expect(done, 0);
  });

  testWidgets('页面能力默认关闭，先开读节点才能开截图 OCR', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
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
      uiPrefs: prefs,
      onDone: () async {},
    );

    LedgerSwitch switchAt(String key) => tester.widget<LedgerSwitch>(
      find.ancestor(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(LedgerSwitch),
      ),
    );
    final read = switchAt('page-read-switch');
    expect(read.value, isFalse);
    final ocr = switchAt('page-ocr-switch');
    expect(ocr.value, isFalse);
    expect(ocr.onChanged, isNull);

    read.onChanged!(true);
    await tester.pumpAndSettle();
    expect(prefs.pageReadEnabled, isTrue);

    final unlocked = switchAt('page-ocr-switch');
    expect(unlocked.onChanged, isNotNull);
    unlocked.onChanged!(true);
    await tester.pumpAndSettle();
    expect(prefs.pageOcrEnabled, isTrue);
  });
}
