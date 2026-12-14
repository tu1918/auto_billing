import 'dart:async';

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
import 'package:flowledger/infra/device/unsupported_device_bridge.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/capture_signals.dart';
import 'package:flowledger/ports/diagnostics.dart';

final t0 = DateTime(2026, 11, 14, 10, 30);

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

final class FakeSignals implements CaptureSignals {
  final _controller = StreamController<String>.broadcast();

  @override
  Stream<String> get pending => _controller.stream;

  void emit(String queue) => _controller.add(queue);

  Future<void> close() => _controller.close();
}

/// 记录 drain 次数；[gate] 用来卡住一轮，模拟处理中又落盘。
final class CountingWatcher implements BillingWatcher {
  int drainCount = 0;
  Completer<void>? gate;

  @override
  TxnSource get source => TxnSource.notify;

  @override
  int get parserVersion => 1;

  @override
  BillingEventParser get parser =>
      (_) => const CsvParseResult();

  @override
  Future<WatcherStatus> status() async =>
      WatcherStatus(source: source, running: true, permissionGranted: true);

  @override
  Future<List<CapturedEvent>> drain() async {
    drainCount++;
    final blocker = gate;
    if (blocker != null) {
      gate = null;
      await blocker.future;
    }
    return const [];
  }

  @override
  Future<void> ack() async {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {}
}

Future<LedgerSession> loadedSession() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

Future<CaptureRunner> runnerWith(
  LedgerSession session,
  CountingWatcher watcher,
  CaptureSignals signals, {
  Duration wakeupDelay = Duration.zero,
}) async {
  final registry = WatcherRegistry([watcher]);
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
    device: const UnsupportedDeviceBridge(),
    signals: signals,
    interval: const Duration(hours: 1),
    wakeupDelay: wakeupDelay,
  );
}

Future<void> settle([int milliseconds = 30]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

void main() {
  test('落盘信号立即 drain，不等 20 秒轮询', () async {
    final session = await loadedSession();
    final watcher = CountingWatcher();
    final signals = FakeSignals();
    final runner = await runnerWith(session, watcher, signals);

    runner.start();
    await settle();
    expect(watcher.drainCount, 1, reason: '启动时先补一次');

    signals.emit('page');
    await settle();
    expect(watcher.drainCount, 2, reason: '信号到达后立即再 drain');

    runner.stop();
    await signals.close();
  });

  test('连续信号在去抖窗口内合并为一次 drain', () async {
    final session = await loadedSession();
    final watcher = CountingWatcher();
    final signals = FakeSignals();
    final runner = await runnerWith(
      session,
      watcher,
      signals,
      wakeupDelay: const Duration(milliseconds: 40),
    );

    runner.start();
    await settle();
    expect(watcher.drainCount, 1);

    signals.emit('page');
    signals.emit('notify');
    signals.emit('sms');
    await settle(120);
    expect(watcher.drainCount, 2);

    runner.stop();
    await signals.close();
  });

  test('stop 之后信号不再触发 drain', () async {
    final session = await loadedSession();
    final watcher = CountingWatcher();
    final signals = FakeSignals();
    final runner = await runnerWith(session, watcher, signals);

    runner.start();
    await settle();
    expect(watcher.drainCount, 1);

    runner.stop();
    signals.emit('page');
    await settle();

    expect(watcher.drainCount, 1);
    await signals.close();
  });

  test('处理中收到信号时，当前轮结束后立即补一轮', () async {
    final session = await loadedSession();
    final gate = Completer<void>();
    final watcher = CountingWatcher()..gate = gate;
    final signals = FakeSignals();
    final runner = await runnerWith(session, watcher, signals);

    runner.start();
    await settle(10);
    expect(watcher.drainCount, 1, reason: '首轮被 gate 卡住');

    signals.emit('page');
    await settle();
    expect(watcher.drainCount, 1, reason: '处理中不会并发 drain');

    gate.complete();
    await settle();
    expect(watcher.drainCount, 2, reason: '当前轮结束后补一轮');

    runner.stop();
    await signals.close();
  });
}
