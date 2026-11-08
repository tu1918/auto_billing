import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/capture_runner.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/capture_source.dart';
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

final class FakeCaptureSource implements CaptureSource {
  FakeCaptureSource(this.batches);

  final List<List<CapturedEvent>> batches;
  CaptureStatus currentStatus = const CaptureStatus();
  int openSettingsCount = 0;
  int requestSmsCount = 0;
  String? savedPath;

  @override
  Future<List<CapturedEvent>> drain() async {
    if (batches.isEmpty) return const [];
    return batches.removeAt(0);
  }

  @override
  Future<CaptureStatus> status() async => currentStatus;

  @override
  Future<void> ack() async {}

  @override
  Future<void> openNotificationSettings() async => openSettingsCount++;

  @override
  Future<void> requestSmsPermission() async => requestSmsCount++;

  @override
  Future<bool> saveFile(String path) async {
    savedPath = path;
    return true;
  }
}

Future<CaptureRunner> runnerWith(FakeCaptureSource source) async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return CaptureRunner(
    source: source,
    capture: CaptureEventsUseCase(
      session: session,
      source: source,
      diagnostics: RecordingDiagnostics(),
    ),
    diagnostics: RecordingDiagnostics(),
  );
}

Widget card(CaptureRunner runner) => MaterialApp(
  home: Scaffold(body: CaptureStatusCard(runner: runner)),
);

void main() {
  testWidgets('采集卡显示权限状态，并可以立即采集', (tester) async {
    final source =
        FakeCaptureSource([
            [
              CapturedEvent(
                id: 'e1',
                kind: CaptureKind.wechatNotify,
                payload: '微信支付\n支付成功 ¥12.00 收款方: 便利店',
                occurredAt: t0,
              ),
            ],
          ])
          ..currentStatus = const CaptureStatus(
            notificationAccess: true,
            smsPermission: false,
            pending: 1,
          );
    final runner = await runnerWith(source);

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

  testWidgets('权限入口与诊断导出会调用采集端口', (tester) async {
    final source = FakeCaptureSource([])
      ..currentStatus = const CaptureStatus(pending: 0);
    final runner = await runnerWith(source);

    await tester.pumpWidget(card(runner));
    await tester.pumpAndSettle();

    await tester.tap(find.text('去开启'));
    await tester.tap(find.text('去授权'));
    await tester.pumpAndSettle();
    expect(source.openSettingsCount, 1);
    expect(source.requestSmsCount, 1);

    await tester.tap(find.text('导出诊断'));
    await tester.pumpAndSettle();

    expect(source.savedPath, '/tmp/diagnostics.json');
    expect(find.text('诊断日志已导出'), findsOneWidget);
  });

  testWidgets('空队列提示没有新的采集记录', (tester) async {
    final source = FakeCaptureSource([]);
    final runner = await runnerWith(source);

    await tester.pumpWidget(card(runner));
    await tester.pumpAndSettle();

    await tester.tap(find.text('立即采集'));
    await tester.pumpAndSettle();

    expect(find.text('没有新的采集记录'), findsOneWidget);
  });
}
