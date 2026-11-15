import 'package:crypto/crypto.dart';

import '../../domain/derive.dart' show canonicalAccountHint;
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/registry.dart';
import '../diagnostics/diagnostic_bundle.dart';
import '../session/ledger_session.dart';
import '../views/import_report.dart';

export '../../domain/parser/registry.dart' show BillSource;
export '../diagnostics/diagnostic_bundle.dart' show DiagnosticBundle;

/// 坏行超过阈值就整批不写：宁可少一份账，也不能让一份错账污染账本。
const _dailyBadRatioLimit = 0.2;
const _firstRunBadRowLimit = 20;

final class ImportBillUseCase {
  ImportBillUseCase({
    required this._session,
    required this.decode,
    this.firstRun = false,
  });

  final LedgerSession _session;

  /// 编码探测由组合根注入，用例不直接认识 infra。
  final String Function(List<int> bytes) decode;

  final bool firstRun;

  Future<ImportReport> call({
    required List<int> bytes,
    required BillSource source,
    required DateTime rangeStart,
    required DateTime rangeEnd,
    String? fileName,
  }) async {
    final digest = sha256.convert(bytes).toString();
    final batchId = 'batch:${source.name}:$digest';

    String text;
    try {
      text = decode(bytes);
    } on FormatException {
      final diagnostics = _bundle(
        text: '',
        source: source,
        batchId: batchId,
        fileSha256: digest,
        fileBytes: bytes.length,
        fileName: fileName,
        rows: 0,
        issues: const [],
        rejected: true,
        rejectionReason: '无法解码文件内容',
        formatUnverified: true,
      );
      return _reject(
        batchId: batchId,
        source: source,
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
        reason: '无法解码文件内容：可能不是账单 CSV（编码或格式不符）',
        formatUnverified: true,
        rows: 0,
        issueList: const [],
        diagnostics: diagnostics,
      );
    }

    CsvParseResult parsed;
    try {
      parsed = parseBill(source, text);
    } on ParseFormatException catch (error) {
      final lineCount = text
          .split('\n')
          .where((line) => line.trim().isNotEmpty)
          .length;
      final reason = '格式已变：缺少列 ${error.missingColumns.join('、')}';
      return _reject(
        batchId: batchId,
        source: source,
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
        reason: reason,
        formatUnverified: true,
        rows: lineCount,
        issueList: const [],
        diagnostics: _bundle(
          text: text,
          source: source,
          batchId: batchId,
          fileSha256: digest,
          fileBytes: bytes.length,
          fileName: fileName,
          rows: lineCount,
          issues: const [],
          rejected: true,
          rejectionReason: reason,
          formatUnverified: true,
          missingColumns: error.missingColumns,
          seenColumns: error.actualColumns,
        ),
      );
    }

    final rows = parsed.drafts.length + parsed.issues.length;
    final badRows = parsed.issues.length;
    final overLimit = firstRun
        ? badRows > _firstRunBadRowLimit
        : rows > 0 && badRows / rows > _dailyBadRatioLimit;

    if (overLimit) {
      final reason = '坏行 $badRows / $rows，超过阈值';
      return _reject(
        batchId: batchId,
        source: source,
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
        reason: reason,
        formatUnverified: !parsed.verified,
        rows: rows,
        issueList: parsed.issues,
        diagnostics: _bundle(
          text: text,
          source: source,
          batchId: batchId,
          fileSha256: digest,
          fileBytes: bytes.length,
          fileName: fileName,
          rows: rows,
          issues: parsed.issues,
          rejected: true,
          rejectionReason: reason,
          formatUnverified: !parsed.verified,
          seenColumns: parsed.headerColumns,
        ),
      );
    }

    /// 同一笔转账的两侧（外层账户与小荷包）会共用订单号，幂等键必须带上
    /// 账户；否则先导主账单再导小荷包明细时，小荷包这一侧会被当成重复丢掉。
    String dedupeKey(TxnDraft draft) =>
        '${draft.externalId}\u0000${canonicalAccountHint(draft.accountHint)}';

    /// 派生流水也要参与去重：手动标成资金转移后，对侧会生成一条带原单号
    /// 的镜像腿。之后再导对侧账单，这一行已经在账本里，不能再算一次。
    String txnAccountHint(Txn txn) => txn.accountId.startsWith('acct:')
        ? txn.accountId.substring('acct:'.length)
        : txn.accountId;

    final knownExternalIds = <String>{
      for (final parsedRaw in _session.evidence.parsedByRaw.values)
        for (final draft in parsedRaw.drafts)
          if (draft.externalId != null) dedupeKey(draft),
      for (final txn in _session.view.txns)
        if (txn.id.startsWith('transferMark:') &&
            txn.externalId != null &&
            txn.externalId!.isNotEmpty)
          '${txn.externalId}\u0000${canonicalAccountHint(txnAccountHint(txn))}',
    };

    /// 对侧账单可能用另一个交易号记录同一笔转账，单号对不上时按
    /// 账户、金额、方向与时间窗兜底。只针对标记资金转移生成的镜像腿，
    /// 避免把普通账单行也按弱键误吞。
    String weakKey(String hint, int amountCents, Direction direction) =>
        '${canonicalAccountHint(hint)}\u0000$amountCents\u0000${direction.name}';

    final generatedTransferLegs = <String, List<DateTime>>{};
    for (final txn in _session.view.txns) {
      if (!txn.id.startsWith('transferMark:') ||
          txn.flow != FlowKind.transfer) {
        continue;
      }
      generatedTransferLegs
          .putIfAbsent(
            weakKey(txnAccountHint(txn), txn.amountCents, txn.direction),
            () => [],
          )
          .add(txn.occurredAt);
    }

    bool alreadyKnown(TxnDraft draft) {
      if (draft.externalId != null &&
          knownExternalIds.contains(dedupeKey(draft))) {
        return true;
      }
      final times =
          generatedTransferLegs[weakKey(
            draft.accountHint,
            draft.amountCents,
            draft.direction,
          )];
      if (times == null) return false;
      return times.any(
        (time) =>
            time.difference(draft.occurredAt).abs() <=
            _session.config.mergeWindow,
      );
    }

    final fresh = <TxnDraft>[];
    final mergedDrafts = <TxnDraft>[];
    for (final draft in parsed.drafts) {
      if (alreadyKnown(draft)) {
        mergedDrafts.add(draft);
      } else {
        fresh.add(draft);
      }
    }
    final mergedCount = mergedDrafts.length;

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
            parserVersion: switch (source) {
              BillSource.wechatCsv => wechatParserVersion,
              BillSource.alipayCsv => alipayParserVersion,
              BillSource.pouchCsv => pouchParserVersion,
              BillSource.jdCsv => jdParserVersion,
              BillSource.meituanCsv => meituanParserVersion,
              BillSource.douyinPdf => douyinParserVersion,
            },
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
      newTxns: fresh.length,
      merged: mergedCount,
      issues: badRows,
      issueList: parsed.issues,
      rejected: false,
      rejectionReason: null,
      formatUnverified: !parsed.verified,
      freshDrafts: fresh,
      mergedDrafts: mergedDrafts,
      diagnostics: _bundle(
        text: text,
        source: source,
        batchId: batchId,
        fileSha256: digest,
        fileBytes: bytes.length,
        fileName: fileName,
        rows: rows,
        issues: parsed.issues,
        rejected: false,
        rejectionReason: null,
        formatUnverified: !parsed.verified,
        seenColumns: parsed.headerColumns,
      ),
    );
  }

  DiagnosticBundle? _bundle({
    required String text,
    required BillSource source,
    required String batchId,
    required String fileSha256,
    required int fileBytes,
    required String? fileName,
    required int rows,
    required List<ParseIssue> issues,
    required bool rejected,
    required String? rejectionReason,
    required bool formatUnverified,
    List<String> missingColumns = const [],
    List<String> seenColumns = const [],
  }) => buildParseFailureBundle(
    text: text,
    source: source,
    batchId: batchId,
    generatedAt: _session.now,
    fileSha256: fileSha256,
    fileBytes: fileBytes,
    fileName: fileName,
    rows: rows,
    issues: issues,
    rejected: rejected,
    rejectionReason: rejectionReason,
    formatUnverified: formatUnverified,
    missingColumns: missingColumns,
    seenColumns: seenColumns,
  );

  Future<ImportReport> _reject({
    required String batchId,
    required BillSource source,
    required DateTime rangeStart,
    required DateTime rangeEnd,
    required String reason,
    required bool formatUnverified,
    required int rows,
    required List<ParseIssue> issueList,
    required DiagnosticBundle? diagnostics,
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
      diagnostics: diagnostics,
    );
  }
}
