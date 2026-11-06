import '../../domain/model/draft.dart';
import '../../domain/model/op.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/registry.dart';
import '../../infra/text/text_decoder.dart';
import '../session/ledger_session.dart';
import '../views/import_report.dart';

export '../../domain/parser/registry.dart' show BillSource;

/// 坏行超过阈值就整批不写：宁可少一份账，也不能让一份错账污染账本。
const _dailyBadRatioLimit = 0.2;
const _firstRunBadRowLimit = 20;

final class ImportBillUseCase {
  ImportBillUseCase({required LedgerSession session, this.firstRun = false})
      : _session = session;

  final LedgerSession _session;
  final bool firstRun;

  Future<ImportReport> call({
    required List<int> bytes,
    required BillSource source,
    required DateTime rangeStart,
    required DateTime rangeEnd,
  }) async {
    final batchId =
        'batch:${source.name}:${rangeStart.toIso8601String()}:${rangeEnd.toIso8601String()}';

    CsvParseResult parsed;
    try {
      parsed = parseBill(source, decodeCsvBytes(bytes));
    } on ParseFormatException catch (error) {
      return _reject(
        batchId: batchId,
        source: source,
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
        reason: '格式已变：缺少列 ${error.missingColumns.join('、')}',
        formatUnverified: true,
        rows: 0,
        issueList: const [],
      );
    }

    final rows = parsed.drafts.length + parsed.issues.length;
    final badRows = parsed.issues.length;
    final overLimit = firstRun
        ? badRows > _firstRunBadRowLimit
        : rows > 0 && badRows / rows > _dailyBadRatioLimit;

    if (overLimit) {
      return _reject(
        batchId: batchId,
        source: source,
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
        reason: '坏行 $badRows / $rows，超过阈值',
        formatUnverified: false,
        rows: rows,
        issueList: parsed.issues,
      );
    }

    final knownExternalIds = <String>{
      for (final parsedRaw in _session.evidence.parsedByRaw.values)
        for (final draft in parsedRaw.drafts)
          if (draft.externalId != null) draft.externalId!,
    };

    final fresh = parsed.drafts
        .where((draft) =>
            draft.externalId == null ||
            !knownExternalIds.contains(draft.externalId))
        .toList();
    final merged = parsed.drafts.length - fresh.length;

    final before = _session.view.txns.length;

    if (fresh.isNotEmpty) {
      final rawId = 'raw:$batchId';
      _session.run((tx) async {
        tx.append(
          (_, now) => RawCaptured(
            id: rawId,
            deviceId: tx.deviceId,
            recordedAt: now,
            source: captureKindOf(source),
            payload: 'csv:${source.name}:rows=$rows',
            occurredAt: rangeEnd,
            meta: {'rows': '$rows'},
          ),
        );
        tx.append(
          (id, now) => Parsed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            rawId: rawId,
            parserVersion: wechatParserVersion,
            drafts: fresh,
            issues: parsed.issues,
          ),
        );
      });
    }

    await _session.run((tx) async {
      tx.append(
        (id, now) => ImportBatchRecorded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          batchId: batchId,
          source: captureKindOf(source),
          rangeStart: rangeStart,
          rangeEnd: rangeEnd,
          rows: rows,
          newTxns: fresh.length,
          merged: merged,
          issues: badRows,
          rejectedReason: null,
        ),
      );
    });

    return ImportReport(
      batchId: batchId,
      rows: rows,
      newTxns: _session.view.txns.length - before,
      merged: merged,
      issues: badRows,
      issueList: parsed.issues,
      rejected: false,
      rejectionReason: null,
      formatUnverified: false,
    );
  }

  Future<ImportReport> _reject({
    required String batchId,
    required BillSource source,
    required DateTime rangeStart,
    required DateTime rangeEnd,
    required String reason,
    required bool formatUnverified,
    required int rows,
    required List<ParseIssue> issueList,
  }) async {
    await _session.run((tx) async {
      tx.append(
        (id, now) => ImportBatchRecorded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          batchId: batchId,
          source: captureKindOf(source),
          rangeStart: rangeStart,
          rangeEnd: rangeEnd,
          rows: rows,
          newTxns: 0,
          merged: 0,
          issues: issueList.length,
          rejectedReason: reason,
        ),
      );
    });

    return ImportReport(
      batchId: batchId,
      rows: rows,
      newTxns: 0,
      merged: 0,
      issues: issueList.length,
      issueList: issueList,
      rejected: true,
      rejectionReason: reason,
      formatUnverified: formatUnverified,
    );
  }
}
