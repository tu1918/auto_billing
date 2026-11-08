import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/op.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/notify.dart';
import '../../domain/parser/sms.dart';
import '../../ports/capture_source.dart';
import '../../ports/diagnostics.dart';
import '../session/ledger_session.dart';

final class CaptureReport {
  const CaptureReport({
    this.received = 0,
    this.stored = 0,
    this.skipped = 0,
    this.drafts = 0,
    this.issues = 0,
  });

  /// 本次 drain 拿到的事件数。
  final int received;

  /// 新写入账本的原始事件数。
  final int stored;

  /// 已经入过账、被幂等跳过的数量。
  final int skipped;

  /// 解析出的候选流水数。
  final int drafts;

  /// 解析问题数。
  final int issues;
}

/// 把通知 / 短信采集队列写进账本。每个事件都保留原文，
/// 解析失败也不丢，问题以 ParseIssue 的形式挂在同一条 raw 上。
final class CaptureEventsUseCase {
  const CaptureEventsUseCase({
    required this.session,
    required this.source,
    required this.diagnostics,
  });

  final LedgerSession session;
  final CaptureSource source;
  final Diagnostics diagnostics;

  Future<CaptureReport> call() async {
    final events = await source.drain();
    if (events.isEmpty) return const CaptureReport();

    diagnostics.log(LogLevel.info, 'capture.drained', {
      'count': events.length,
      'sources': [for (final event in events) event.kind.name],
    });

    final fresh = <({CapturedEvent event, CsvParseResult parsed})>[];
    var skipped = 0;
    for (final event in events) {
      final rawId = _rawIdOf(event);
      if (session.evidence.raws.containsKey(rawId)) {
        skipped++;
        continue;
      }

      CsvParseResult parsed;
      try {
        parsed = _parse(event);
      } catch (error, stack) {
        diagnostics.log(LogLevel.error, 'capture.parse_failed', {
          'id': event.id,
          'source': event.kind.name,
          'payload': event.payload,
          'error': '$error',
          'stack': '$stack',
        });
        parsed = CsvParseResult(
          issues: [
            ParseIssue(rowIndex: 0, field: '采集', message: '解析异常：$error'),
          ],
        );
      }

      diagnostics.log(LogLevel.info, 'capture.event', {
        'id': event.id,
        'source': event.kind.name,
        'occurredAt': event.occurredAt.toIso8601String(),
        'payload': event.payload,
        'drafts': parsed.drafts.length,
        'issues': parsed.issues.length,
        'balanceCents': parsed.balanceCents,
        'meta': event.meta,
      });
      fresh.add((event: event, parsed: parsed));
    }

    var stored = 0;
    var drafts = 0;
    var issues = 0;
    if (fresh.isNotEmpty) {
      await session.run((tx) async {
        for (final item in fresh) {
          final event = item.event;
          final parsed = item.parsed;
          final meta = <String, String>{
            ...event.meta,
            'capturedAt': event.occurredAt.toIso8601String(),
            if (parsed.balanceCents != null)
              'balance': Money(parsed.balanceCents!).toString(),
          };
          tx.append(
            (_, now) => RawCaptured(
              id: _rawIdOf(event),
              deviceId: tx.deviceId,
              recordedAt: now,
              source: event.kind,
              payload: event.payload,
              occurredAt: event.occurredAt,
              meta: meta,
            ),
          );
          tx.append(
            (id, now) => Parsed(
              id: id,
              deviceId: tx.deviceId,
              recordedAt: now,
              rawId: _rawIdOf(event),
              parserVersion: _parserVersionOf(event.kind),
              drafts: parsed.drafts,
              issues: parsed.issues,
            ),
          );
          stored++;
          drafts += parsed.drafts.length;
          issues += parsed.issues.length;
        }
      });
    }

    try {
      await source.ack();
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.ack_failed', {
        'error': '$error',
        'stack': '$stack',
      });
    }

    final report = CaptureReport(
      received: events.length,
      stored: stored,
      skipped: skipped,
      drafts: drafts,
      issues: issues,
    );
    diagnostics.log(LogLevel.info, 'capture.applied', {
      'received': report.received,
      'stored': report.stored,
      'skipped': report.skipped,
      'drafts': report.drafts,
      'issues': report.issues,
    });
    return report;
  }

  String _rawIdOf(CapturedEvent event) => 'raw:${event.id}';

  CsvParseResult _parse(CapturedEvent event) => switch (event.kind) {
    CaptureKind.wechatNotify || CaptureKind.alipayNotify => parseNotify(
      event.kind,
      event.payload,
      recordedAt: event.occurredAt,
    ),
    CaptureKind.bankSms => parseBankSms(
      event.payload,
      recordedAt: event.occurredAt,
    ),
    CaptureKind.csvWechat ||
    CaptureKind.csvAlipay ||
    CaptureKind.csvPouch ||
    CaptureKind.csvJd ||
    CaptureKind.csvMeituan => const CsvParseResult(
      issues: [ParseIssue(rowIndex: 0, field: '来源', message: 'CSV 不应走实时采集通道')],
    ),
  };

  int _parserVersionOf(CaptureKind kind) => switch (kind) {
    CaptureKind.wechatNotify || CaptureKind.alipayNotify => notifyParserVersion,
    CaptureKind.bankSms => smsParserVersion,
    CaptureKind.csvWechat ||
    CaptureKind.csvAlipay ||
    CaptureKind.csvPouch ||
    CaptureKind.csvJd ||
    CaptureKind.csvMeituan => 1,
  };
}
