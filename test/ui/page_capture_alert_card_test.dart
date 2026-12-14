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
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ui/widgets/page_capture_alert_card.dart';

import 'fake_device_bridge.dart';

final t0 = DateTime(2026, 11, 15, 20, 0);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class SilentDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

/// 状态可变的页面来源替身：测试中途改它来模拟系统侧状态变化。
final class FakeWatcher implements BillingWatcher {
  FakeWatcher({required this.source, required this.watcherStatus});

  @override
  final TxnSource source;

  WatcherStatus watcherStatus;

  @override
  Future<WatcherStatus> status() async => watcherStatus;

  @override
  Future<List<CapturedEvent>> drain() async => const [];

  @override
  Future<void> ack() async {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {}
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
      diagnostics: SilentDiagnostics(),
    ),
    diagnostics: SilentDiagnostics(),
    device: FakeDeviceBridge(),
  );
}

/// 页面来源的状态：授权与运行分开给，覆盖「设置里有、服务没跑」。
FakeWatcher pageWatcher({
  required bool permissionGranted,
  required bool running,
}) => FakeWatcher(
  source: TxnSource.page,
  watcherStatus: WatcherStatus(
    source: TxnSource.page,
    running: running,
    permissionGranted: permissionGranted,
  ),
);

Widget host(CaptureRunner runner, {VoidCallback? onEnable}) => MaterialApp(
  home: Scaffold(
    body: PageCaptureAlertCard(runner: runner, onEnable: onEnable ?? () {}),
  ),
);

void main() {
  testWidgets('未授权时提示页面识别已关闭', (tester) async {
    final runner = await runnerWith([
      pageWatcher(permissionGranted: false, running: false),
    ]);

    await tester.pumpWidget(host(runner));
    await tester.pumpAndSettle();

    expect(find.text('页面识别已关闭，自动记账不会生效'), findsOneWidget);
    expect(find.text('开启'), findsOneWidget);
  });

  testWidgets('授权但服务没运行时提示未在运行', (tester) async {
    final runner = await runnerWith([
      pageWatcher(permissionGranted: true, running: false),
    ]);

    await tester.pumpWidget(host(runner));
    await tester.pumpAndSettle();

    expect(find.text('页面识别未在运行，自动记账已暂停'), findsOneWidget);
    expect(find.text('页面识别已关闭，自动记账不会生效'), findsNothing);
  });

  testWidgets('授权且运行时不打扰', (tester) async {
    final runner = await runnerWith([
      pageWatcher(permissionGranted: true, running: true),
    ]);

    await tester.pumpWidget(host(runner));
    await tester.pumpAndSettle();

    expect(find.text('开启'), findsNothing);
    expect(find.byType(PageCaptureAlertCard), findsOneWidget);
  });

  testWidgets('没有页面来源时（桌面 / iOS）不提示', (tester) async {
    final runner = await runnerWith([
      FakeWatcher(
        source: TxnSource.notify,
        watcherStatus: const WatcherStatus(
          source: TxnSource.notify,
          running: false,
          permissionGranted: false,
        ),
      ),
    ]);

    await tester.pumpWidget(host(runner));
    await tester.pumpAndSettle();

    expect(find.text('开启'), findsNothing);
    expect(find.text('页面识别已关闭，自动记账不会生效'), findsNothing);
  });

  testWidgets('关闭后交给上层记住，不随重建重新出现', (tester) async {
    final runner = await runnerWith([
      pageWatcher(permissionGranted: false, running: false),
    ]);
    var dismissed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageCaptureAlertCard(
            runner: runner,
            onEnable: () {},
            onDismiss: () => dismissed++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('页面识别已关闭，自动记账不会生效'), findsOneWidget);
    await tester.tap(find.byTooltip('稍后处理'));
    await tester.pumpAndSettle();

    expect(find.text('页面识别已关闭，自动记账不会生效'), findsNothing);
    expect(dismissed, 1);
  });

  testWidgets('上层标记关闭后直接不显示', (tester) async {
    final runner = await runnerWith([
      pageWatcher(permissionGranted: false, running: false),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageCaptureAlertCard(
            runner: runner,
            onEnable: () {},
            dismissed: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('页面识别已关闭，自动记账不会生效'), findsNothing);
  });

  testWidgets('点击开启调用系统无障碍页', (tester) async {
    var opened = 0;
    final runner = await runnerWith([
      pageWatcher(permissionGranted: false, running: false),
    ]);

    await tester.pumpWidget(host(runner, onEnable: () => opened++));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();

    expect(opened, 1);
  });

  testWidgets('关掉后本次会话不再提示', (tester) async {
    final runner = await runnerWith([
      pageWatcher(permissionGranted: false, running: false),
    ]);

    await tester.pumpWidget(host(runner));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('稍后处理'));
    await tester.pumpAndSettle();

    expect(find.text('页面识别已关闭，自动记账不会生效'), findsNothing);
  });

  testWidgets('回到前台重新检查，授权后才出现的提示会补上', (tester) async {
    final watcher = pageWatcher(permissionGranted: true, running: true);
    final runner = await runnerWith([watcher]);

    await tester.pumpWidget(host(runner));
    await tester.pumpAndSettle();
    expect(find.text('开启'), findsNothing);

    watcher.watcherStatus = const WatcherStatus(
      source: TxnSource.page,
      running: false,
      permissionGranted: false,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text('页面识别已关闭，自动记账不会生效'), findsOneWidget);
  });
}
