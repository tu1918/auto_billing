import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/capture_runner.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/device_bridge.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ui/widgets/capture_status_card.dart';

final t0 = DateTime(2026, 11, 9, 10, 30);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class RecordingDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

final class FakeDeviceBridge implements DeviceBridge {
  String? savedPath;

  @override
  Future<bool> saveFile(String path) async {
    savedPath = path;
    return true;
  }

  @override
  Future<DeviceHealthStatus> health() async => const DeviceHealthStatus();

  @override
  Future<void> openAccessibilitySettings() async {}

  @override
  Future<void> openBatteryOptimizationSettings() async {}

  @override
  Future<void> openAutoStartSettings() async {}

  @override
  Future<void> confirmAutoStart() async {}

  @override
  Future<void> confirmRecentTaskLocked() async {}
}

final class FakeWatcher implements BillingWatcher {
  FakeWatcher({
    required this.source,
    this.parser = _noDrafts,
    this.events = const [],
    WatcherStatus? watcherStatus,
  }) : watcherStatus =
           watcherStatus ??
           WatcherStatus(
             source: source,
             running: false,
             permissionGranted: false,
           );

  static CsvParseResult _noDrafts(CapturedEvent event) =>
      const CsvParseResult();

  @override
  final TxnSource source;

  @override
  final BillingEventParser parser;

  final List<CapturedEvent> events;
  WatcherStatus watcherStatus;

  int permissionCount = 0;
  int ackCount = 0;

  @override
  int get parserVersion => 1;

  @override
  Future<WatcherStatus> status() async => watcherStatus;

  @override
  Future<List<CapturedEvent>> drain() async => events;

  @override
  Future<void> ack() async => ackCount++;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async => permissionCount++;
}

Future<CaptureRunner> runnerWith(
  List<BillingWatcher> watchers, {
  FakeDeviceBridge? device,
}) async {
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
      diagnostics: RecordingDiagnostics(),
    ),
    diagnostics: RecordingDiagnostics(),
    device: device ?? FakeDeviceBridge(),
  );
}

Widget card(CaptureRunner runner) => MaterialApp(
  home: Scaffold(body: CaptureStatusCard(runner: runner, startExpanded: true)),
);

void main() {
  testWidgets('采集卡显示权限状态，并可以立即采集', (tester) async {
    final notify = FakeWatcher(
      source: TxnSource.notify,
      parser: parseNotifyEvent,
      events: [
        CapturedEvent(
          id: 'e1',
          kind: CaptureKind.wechatNotify,
          payload: '微信支付\n支付成功 ¥12.00 收款方: 便利店',
          occurredAt: t0,
        ),
      ],
      watcherStatus: const WatcherStatus(
        source: TxnSource.notify,
        running: true,
        permissionGranted: true,
        pending: 1,
      ),
    );
    final sms = FakeWatcher(source: TxnSource.sms);
    final runner = await runnerWith([notify, sms]);

    await tester.pumpWidget(card(runner));
    await tester.pumpAndSettle();

    expect(find.text('自动记账采集'), findsOneWidget);
    expect(find.text('已开启'), findsOneWidget);
    expect(find.text('未授权'), findsOneWidget);
    expect(find.textContaining('1 条待写入'), findsOneWidget);

    await tester.tap(find.text('立即采集'));
    await tester.pumpAndSettle();

    expect(find.text('已处理 1 条，新增 1 笔流水'), findsOneWidget);
  });

  testWidgets('权限入口与诊断导出会调用来源与设备端口', (tester) async {
    final notify = FakeWatcher(source: TxnSource.notify);
    final sms = FakeWatcher(source: TxnSource.sms);
    final device = FakeDeviceBridge();
    final runner = await runnerWith([notify, sms], device: device);

    await tester.pumpWidget(card(runner));
    await tester.pumpAndSettle();

    await tester.tap(find.text('去开启'));
    await tester.tap(find.text('去授权'));
    await tester.pumpAndSettle();
    expect(notify.permissionCount, 1);
    expect(sms.permissionCount, 1);

    await tester.tap(find.text('导出诊断'));
    await tester.pumpAndSettle();

    expect(device.savedPath, '/tmp/diagnostics.json');
    expect(find.text('诊断日志已导出'), findsOneWidget);
  });

  testWidgets('没有任何来源运行时默认展开', (tester) async {
    final runner = await runnerWith([
      FakeWatcher(source: TxnSource.notify),
      FakeWatcher(source: TxnSource.sms),
    ]);

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: CaptureStatusCard(runner: runner))),
    );
    await tester.pumpAndSettle();

    expect(find.text('去开启'), findsOneWidget);
    expect(find.text('去授权'), findsOneWidget);
  });

  testWidgets('只开了通知时收起也能进到短信授权', (tester) async {
    final notify = FakeWatcher(
      source: TxnSource.notify,
      watcherStatus: const WatcherStatus(
        source: TxnSource.notify,
        running: true,
        permissionGranted: true,
      ),
    );
    final sms = FakeWatcher(source: TxnSource.sms);
    final runner = await runnerWith([notify, sms]);

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: CaptureStatusCard(runner: runner))),
    );
    await tester.pumpAndSettle();

    expect(find.text('去授权'), findsNothing);

    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();

    expect(find.text('去授权'), findsOneWidget);
    await tester.tap(find.text('去授权'));
    await tester.pumpAndSettle();
    expect(sms.permissionCount, 1);
  });

  testWidgets('空队列提示没有新的采集记录', (tester) async {
    final runner = await runnerWith([
      FakeWatcher(source: TxnSource.notify),
      FakeWatcher(source: TxnSource.sms),
    ]);

    await tester.pumpWidget(card(runner));
    await tester.pumpAndSettle();

    await tester.tap(find.text('立即采集'));
    await tester.pumpAndSettle();

    expect(find.text('没有新的采集记录'), findsOneWidget);
  });
}
