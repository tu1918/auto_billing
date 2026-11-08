import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/capture_source.dart';
import 'package:flowledger/ports/diagnostics.dart';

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
  final logs =
      <({LogLevel level, String event, Map<String, Object?>? fields})>[];

  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {
    logs.add((level: level, event: event, fields: fields));
  }

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

final class FakeCaptureSource implements CaptureSource {
  FakeCaptureSource(this.batches);

  final List<List<CapturedEvent>> batches;
  int drainCount = 0;
  int ackCount = 0;
  CaptureStatus currentStatus = const CaptureStatus();

  @override
  Future<List<CapturedEvent>> drain() async {
    drainCount++;
    if (batches.isEmpty) return const [];
    return batches.removeAt(0);
  }

  @override
  Future<CaptureStatus> status() async => currentStatus;

  @override
  Future<void> ack() async => ackCount++;

  @override
  Future<void> openNotificationSettings() async {}

  @override
  Future<void> requestSmsPermission() async {}

  @override
  Future<bool> saveFile(String path) async => true;
}

Future<LedgerSession> emptySession() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

CapturedEvent notification({
  String id = 'e1',
  String payload = '微信支付\n支付成功 ¥12.00 收款方: 便利店',
}) => CapturedEvent(
  id: id,
  kind: CaptureKind.wechatNotify,
  payload: payload,
  occurredAt: t0,
  meta: const {'package': 'com.tencent.mm'},
);

void main() {
  test('通知事件解析成流水，并保留原文与诊断日志', () async {
    final session = await emptySession();
    final diagnostics = RecordingDiagnostics();
    final source = FakeCaptureSource([
      [notification()],
    ]);
    final useCase = CaptureEventsUseCase(
      session: session,
      source: source,
      diagnostics: diagnostics,
    );

    final report = await useCase();

    expect(report.received, 1);
    expect(report.stored, 1);
    expect(report.drafts, 1);
    expect(report.issues, 0);
    expect(source.ackCount, 1);

    final raw = session.evidence.raws['raw:e1'];
    expect(raw, isNotNull);
    expect(raw!.source, CaptureKind.wechatNotify);
    expect(raw.payload, contains('¥12.00'));
    expect(raw.meta['package'], 'com.tencent.mm');

    final parsed = session.evidence.parsedByRaw['raw:e1'];
    expect(parsed!.drafts, hasLength(1));
    expect(session.view.txns.single.amountCents, 1200);
    expect(session.view.txns.single.accountId, 'acct:零钱');
    expect(session.view.txns.single.description, '微信支付通知');

    expect(
      diagnostics.logs.where((entry) => entry.event == 'capture.event'),
      hasLength(1),
    );
    expect(
      diagnostics.logs.where((entry) => entry.event == 'capture.applied'),
      hasLength(1),
    );
  });

  test('银行短信写入余额，供后续对账使用', () async {
    final session = await emptySession();
    final source = FakeCaptureSource([
      [
        CapturedEvent(
          id: 'sms-1',
          kind: CaptureKind.bankSms,
          payload: '【招商银行】您账户尾号1234于11月09日10:30支出12.00元，余额1000.00元',
          occurredAt: t0,
          meta: const {'sender': '95555'},
        ),
      ],
    ]);
    final useCase = CaptureEventsUseCase(
      session: session,
      source: source,
      diagnostics: RecordingDiagnostics(),
    );

    final report = await useCase();

    expect(report.drafts, 1);
    final raw = session.evidence.raws['raw:sms-1'];
    expect(raw!.source, CaptureKind.bankSms);
    expect(raw.meta['balance'], '1000.00');
    expect(session.view.txns.single.accountId, 'acct:招商银行储蓄卡(1234)');
    expect(session.view.txns.single.amountCents, 1200);
    expect(session.view.txns.single.direction, Direction.outflow);
    expect(session.view.balancesCents['acct:招商银行储蓄卡(1234)'], -1200);
  });

  test('重复 drain 同一事件时按 raw id 幂等跳过', () async {
    final session = await emptySession();
    final source = FakeCaptureSource([
      [notification()],
      [notification()],
    ]);
    final useCase = CaptureEventsUseCase(
      session: session,
      source: source,
      diagnostics: RecordingDiagnostics(),
    );

    final first = await useCase();
    final second = await useCase();

    expect(first.stored, 1);
    expect(second.received, 1);
    expect(second.stored, 0);
    expect(second.skipped, 1);
    expect(session.evidence.raws, hasLength(1));
    expect(session.view.txns, hasLength(1));
    expect(source.ackCount, 2);
  });

  test('解析失败也保留原文，并把问题挂到同一条 raw 上', () async {
    final session = await emptySession();
    final source = FakeCaptureSource([
      [notification(id: 'e-bad', payload: '支付宝\n一条没有金额的通知')],
    ]);
    final diagnostics = RecordingDiagnostics();
    final useCase = CaptureEventsUseCase(
      session: session,
      source: source,
      diagnostics: diagnostics,
    );

    final report = await useCase();

    expect(report.stored, 1);
    expect(report.drafts, 0);
    expect(report.issues, 1);
    final parsed = session.evidence.parsedByRaw['raw:e-bad']!;
    expect(parsed.issues, hasLength(1));
    expect(parsed.issues.single.field, '金额');
    expect(
      diagnostics.logs.where((entry) => entry.event == 'capture.event'),
      hasLength(1),
    );
    expect(
      (diagnostics.logs
              .singleWhere((entry) => entry.event == 'capture.event')
              .fields!['payload']
          as String),
      contains('没有金额'),
    );
  });

  test('空队列不写账本也不 ack', () async {
    final session = await emptySession();
    final source = FakeCaptureSource([]);
    final useCase = CaptureEventsUseCase(
      session: session,
      source: source,
      diagnostics: RecordingDiagnostics(),
    );

    final report = await useCase();

    expect(report.received, 0);
    expect(source.ackCount, 0);
    expect(session.evidence.raws, isEmpty);
  });
}
