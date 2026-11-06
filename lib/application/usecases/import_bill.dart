
import 'package:crypto/crypto.dart';

import '../../domain/model/draft.dart';
import '../../domain/model/op.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/registry.dart';
import '../session/ledger_session.dart';
import '../views/import_report.dart';

export '../../domain/parser/registry.dart' show BillSource;

/// 坏行超过阈值就整批不写：宁可少一份账，也不能让一份错账污染账本。
const _dailyBadRatioLimit = 0.2;
const _firstRunBadRowLimit = 20;

final class ImportBillUseCase {
  ImportBillUseCase({
    required LedgerSession session,
    required this.decode,
    this.firstRun = false,
  }) : _session = session;

  final LedgerSession _session;

  /// 编码探测由组合根注入，用例不直接认识 infra。
  final String Function(List<int> bytes) decode;

  final bool firstRun;

  Future<ImportReport> call({
    required List<int> bytes,
    required BillSource source,
    required DateTime rangeStart,
    required DateTime rangeEnd,
  }) async {
    final digest = sha256.convert(bytes).toString();
    final batchId = 'batch:${source.name}:$digest';

    String text;
    try {
      text = decode(bytes);
    } on FormatException {
      return _reject(
        batchId: batchId,
        source: source,
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
        reason: '无法解码文件内容：可能不是账单 CSV（编码或格式不符）',
        formatUnverified: true,
        rows: 0,
        issueList: const [],
      );
    }

    CsvParseResult parsed;
    try {
      parsed = parseBill(source, text);
    } on ParseFormatException catch (error) {
      return _reject(
        batchId: batchId,
        source: source,
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
        reason: '格式已变：缺少列 ${error.missingColumns.join('、')}',
        formatUnverified: true,
        rows: text.split('\n').where((line) => line.trim().isNotEmpty).length,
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
        formatUnverified: !parsed.verified,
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
    final mergedCount = parsed.drafts.length - fresh.length;

    final before = _session.view.txns.length;
    final rawId = 'raw:$digest';

    await _session.run((tx) async {
      if (fresh.isNotEmpty) {
        tx.append(
          (_, now) => RawCaptured(
            id: rawId,
            deviceId: tx.deviceId,
            recordedAt: now,
            source: captureKindOf(source),
            payload: 'csv:${source.name}:sha256=$digest:rows=$rows',
            occurredAt: rangeEnd,
            meta: {
              'rows': '$rows',
              'digest': digest,
              'verified': '${parsed.verified}',
            },
          ),
        );
        tx.append(
          (id, now) => Parsed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            rawId: rawId,
            parserVersion: source == BillSource.alipayCsv
                ? alipayParserVersion
                : wechatParserVersion,
            drafts: fresh,
            issues: parsed.issues,
          ),
        );
      }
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
          merged: mergedCount,
          issues: badRows,
          rejectedReason: null,
        ),
      );
    });

    return ImportReport(
      batchId: batchId,
      rows: rows,
      newTxns: _session.view.txns.length - before,
      merged: mergedCount,
      issues: badRows,
      issueList: parsed.issues,
      rejected: false,
      rejectionReason: null,
      formatUnverified: !parsed.verified,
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
