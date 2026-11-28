import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
import 'package:flowledger/ui/widgets/capture_status_card.dart';

import 'fake_device_bridge.dart';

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
  int startCount = 0;
  int ackCount = 0;
  VoidCallback? onStart;

  @override
  int get parserVersion => 1;

  @override
  Future<WatcherStatus> status() async => watcherStatus;

  @override
  Future<List<CapturedEvent>> drain() async => events;

  @override
  Future<void> ack() async => ackCount++;

  @override
  Future<void> start() async {
    startCount++;
    onStart?.call();
  }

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

/// 按来源定位行内按钮：同一行文案在三行里重复出现。
Finder rowAction(TxnSource source, String label) => find.descendant(
  of: find.byKey(ValueKey('capture-source-${source.name}')),
  matching: find.text(label),
);

void main() {
  testWidgets('W-10 采集卡按来源列出权限与待处理数', (tester) async {
    final watchers = [
      FakeWatcher(
        source: TxnSource.notify,
        watcherStatus: const WatcherStatus(
          source: TxnSource.notify,
          running: true,
          permissionGranted: true,
          pending: 1,
        ),
      ),
      FakeWatcher(
        source: TxnSource.sms,
        watcherStatus: const WatcherStatus(
          source: TxnSource.sms,
          running: false,
          permissionGranted: false,
        ),
      ),
      FakeWatcher(
        source: TxnSource.page,
        watcherStatus: const WatcherStatus(
          source: TxnSource.page,
          running: false,
          permissionGranted: false,
        ),
      ),
    ];
    await tester.pumpWidget(card(await runnerWith(watchers)));
    await tester.pumpAndSettle();

    expect(find.text('通知自动记账'), findsOneWidget);
    expect(find.text('短信自动记账'), findsOneWidget);
    expect(find.text('支付页面记账'), findsOneWidget);
    expect(find.text('2/3 未开启 · 1 条待写入'), findsOneWidget);
    expect(find.textContaining('1 条待写入'), findsOneWidget);
    expect(find.text('待写入 1 条'), findsOneWidget);
  });

  testWidgets('采集卡显示权限状态，并可以刷新状态', (tester) async {
    final notify = FakeWatcher(
      source: TxnSource.notify,
      watcherStatus: const WatcherStatus(
        source: TxnSource.notify,
        running: true,
        permissionGranted: true,
        pending: 1,
      ),
    );
    final sms = FakeWatcher(source: TxnSource.sms);
    final page = FakeWatcher(source: TxnSource.page);
    final runner = await runnerWith([notify, sms, page]);

    await tester.pumpWidget(card(runner));
    await tester.pumpAndSettle();

    expect(find.text('自动记账采集'), findsOneWidget);
    expect(find.text('通知自动记账'), findsOneWidget);
    expect(find.text('短信自动记账'), findsOneWidget);
    expect(find.text('支付页面记账'), findsOneWidget);
    expect(find.text('去开启'), findsNWidgets(2));
    expect(find.textContaining('1 条待写入'), findsOneWidget);
    expect(find.text('立即采集'), findsNothing);
    expect(find.text('刷新状态'), findsOneWidget);

    notify.watcherStatus = const WatcherStatus(
      source: TxnSource.notify,
      running: true,
      permissionGranted: true,
      pending: 2,
    );
    await tester.tap(find.text('刷新状态'));
    await tester.pumpAndSettle();

    expect(find.text('2/3 未开启 · 2 条待写入'), findsOneWidget);
    expect(find.text('待写入 2 条'), findsOneWidget);
  });

  testWidgets('权限入口与诊断导出会调用来源与设备端口', (tester) async {
    final notify = FakeWatcher(source: TxnSource.notify);
    final sms = FakeWatcher(source: TxnSource.sms);
    final page = FakeWatcher(source: TxnSource.page);
    final device = FakeDeviceBridge();
    final runner = await runnerWith([notify, sms, page], device: device);

    await tester.pumpWidget(card(runner));
    await tester.pumpAndSettle();

    await tester.tap(rowAction(TxnSource.notify, '去开启'));
    await tester.tap(rowAction(TxnSource.sms, '去开启'));
    await tester.tap(rowAction(TxnSource.page, '去开启'));
    await tester.pumpAndSettle();
    expect(notify.permissionCount, 1);
    expect(sms.permissionCount, 1);
    expect(page.permissionCount, 1);

    await tester.tap(find.byTooltip('诊断'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出诊断'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();

    expect(device.savedPath, '/tmp/diagnostics.json');
    expect(find.text('诊断日志已导出'), findsOneWidget);

    await tester.tap(find.byTooltip('诊断'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分享诊断'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    expect(device.sharedPath, '/tmp/diagnostics.json');
  });

  testWidgets('已授权但服务未连接时不显示为正常', (tester) async {
    final notify = FakeWatcher(
      source: TxnSource.notify,
      watcherStatus: const WatcherStatus(
        source: TxnSource.notify,
        running: false,
        permissionGranted: true,
      ),
    );
    final sms = FakeWatcher(
      source: TxnSource.sms,
      watcherStatus: const WatcherStatus(
        source: TxnSource.sms,
        running: true,
        permissionGranted: true,
      ),
    );
    final page = FakeWatcher(
      source: TxnSource.page,
      watcherStatus: const WatcherStatus(
        source: TxnSource.page,
        running: true,
        permissionGranted: true,
      ),
    );

    await tester.pumpWidget(card(await runnerWith([notify, sms, page])));
    await tester.pumpAndSettle();

    expect(find.text('1/3 未运行'), findsOneWidget);
    expect(find.text('服务未连接'), findsOneWidget);
    expect(rowAction(TxnSource.notify, '重新连接'), findsOneWidget);
  });

  testWidgets('重新连接会启动已授权但掉线的采集来源', (tester) async {
    final notify = FakeWatcher(
      source: TxnSource.notify,
      watcherStatus: const WatcherStatus(
        source: TxnSource.notify,
        running: false,
        permissionGranted: true,
      ),
    );
    notify.onStart = () {
      notify.watcherStatus = const WatcherStatus(
        source: TxnSource.notify,
        running: true,
        permissionGranted: true,
      );
    };

    await tester.pumpWidget(card(await runnerWith([notify])));
    await tester.pumpAndSettle();
    await tester.tap(rowAction(TxnSource.notify, '重新连接'));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();

    expect(notify.startCount, 1);
    expect(find.text('已重新连接'), findsOneWidget);
    expect(notify.permissionCount, 0);
  });

  testWidgets('系统忽略自动重连时引导重新授权', (tester) async {
    final notify = FakeWatcher(
      source: TxnSource.notify,
      watcherStatus: const WatcherStatus(
        source: TxnSource.notify,
        running: false,
        permissionGranted: true,
      ),
    );

    await tester.pumpWidget(card(await runnerWith([notify])));
    await tester.pumpAndSettle();
    await tester.tap(rowAction(TxnSource.notify, '重新连接'));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();

    expect(find.text('自动重连失败'), findsOneWidget);
    expect(find.textContaining('关闭再开启'), findsOneWidget);

    await tester.tap(find.text('去重新授权'));
    await tester.pump();

    expect(notify.permissionCount, 1);
  });

  testWidgets('默认收起，点标题后展开来源', (tester) async {
    final runner = await runnerWith([
      FakeWatcher(source: TxnSource.notify),
      FakeWatcher(source: TxnSource.sms),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CaptureStatusCard(runner: runner)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2/2 未开启'), findsOneWidget);
    expect(find.text('通知自动记账'), findsNothing);

    await tester.tap(find.text('自动记账采集'));
    await tester.pumpAndSettle();

    expect(find.text('通知自动记账'), findsOneWidget);
    expect(find.text('短信自动记账'), findsOneWidget);
    expect(rowAction(TxnSource.notify, '去开启'), findsOneWidget);
    expect(rowAction(TxnSource.sms, '去开启'), findsOneWidget);
  });

  testWidgets('权限齐全后显示已开启，仍可手动展开', (tester) async {
    final runner = await runnerWith([
      FakeWatcher(
        source: TxnSource.notify,
        watcherStatus: const WatcherStatus(
          source: TxnSource.notify,
          running: true,
          permissionGranted: true,
        ),
      ),
      FakeWatcher(
        source: TxnSource.sms,
        watcherStatus: const WatcherStatus(
          source: TxnSource.sms,
          running: true,
          permissionGranted: true,
        ),
      ),
      FakeWatcher(
        source: TxnSource.page,
        watcherStatus: const WatcherStatus(
          source: TxnSource.page,
          running: true,
          permissionGranted: true,
        ),
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CaptureStatusCard(runner: runner)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('已开启'), findsOneWidget);
    expect(find.text('通知自动记账'), findsNothing);
    expect(find.text('开启'), findsNothing);

    await tester.tap(find.text('自动记账采集'));
    await tester.pumpAndSettle();

    expect(find.text('通知自动记账'), findsOneWidget);
    expect(find.text('短信自动记账'), findsOneWidget);
    expect(find.text('支付页面记账'), findsOneWidget);
  });
}
