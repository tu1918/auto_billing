import 'package:crypto/crypto.dart';

import '../../domain/derive.dart' show canonicalAccountHint, sourceOf, txnIdOf;
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/registry.dart';
import '../diagnostics/diagnostic_bundle.dart';
import '../session/ledger_session.dart';
import '../views/import_report.dart';
import 'import_match.dart';

export '../../domain/parser/registry.dart' show BillSource;
export '../diagnostics/diagnostic_bundle.dart' show DiagnosticBundle;

/// 坏行超过阈值就整批不写：宁可少一份账，也不能让一份错账污染账本。
const _dailyBadRatioLimit = 0.2;
const _firstRunBadRowLimit = 20;

/// 账本里已存在的那条流水：用于说明这次跳过了哪一行、保留的是哪一笔。
typedef _KeptRef = ({String txnId, Set<TxnSource> sources, String title});

/// 标记资金转移后生成的对侧镜像腿，按弱键兜底去重时需要带上 id 与来源。
typedef _TransferLeg = ({
  DateTime at,
  String txnId,
  Set<TxnSource> sources,
  String title,
});

/// 导入时按金额 / 方向 / 账户唯一匹配到的已有流水。
final class _AutoMerge {
  const _AutoMerge({
    required this.rowIndex,
    required this.keep,
    required this.calibrateTime,
  });

  final int rowIndex;
  final Txn keep;
  final bool calibrateTime;
}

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
    final rawId = 'raw:$digest';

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
    String txnAccountHint(Txn txn) {
      final accountId = txn.accountId;
      if (accountId == null) return '';
      return accountId.startsWith('acct:')
          ? accountId.substring('acct:'.length)
          : accountId;
    }

    /// 账本里已存在的那条流水：用于说明这次跳过了哪一行、保留的是哪一笔。
    final knownByKey = <String, _KeptRef>{};
    for (final parsedRaw in _session.evidence.parsedByRaw.entries) {
      final raw = _session.evidence.raws[parsedRaw.key];
      final sources = {raw == null ? TxnSource.csv : sourceOf(raw.source)};
      for (final draft in parsedRaw.value.drafts) {
        if (draft.externalId == null) continue;
        knownByKey[dedupeKey(draft)] = (
          txnId: txnIdOf(parsedRaw.key, draft.rowIndex),
          sources: sources,
          title: _titleOf(draft.counterparty, draft.description),
        );
      }
    }
    for (final txn in _session.view.txnsOf()) {
      if (!txn.id.startsWith('transferMark:') ||
          txn.externalId == null ||
          txn.externalId!.isEmpty) {
        continue;
      }
      knownByKey['${txn.externalId}\u0000${canonicalAccountHint(txnAccountHint(txn))}'] =
          (txnId: txn.id, sources: txn.sources, title: txn.displayTitle);
    }

    /// 对侧账单可能用另一个交易号记录同一笔转账，单号对不上时按
    /// 账户、金额、方向与时间窗兜底。只针对标记资金转移生成的镜像腿，
    /// 避免把普通账单行也按弱键误吞。
    String weakKey(String hint, int amountCents, Direction direction) =>
        '${canonicalAccountHint(hint)}\u0000$amountCents\u0000${direction.name}';

    final generatedTransferLegs = <String, List<_TransferLeg>>{};
    for (final txn in _session.view.txnsOf()) {
      if (!txn.id.startsWith('transferMark:') ||
          txn.flow != FlowKind.transfer) {
        continue;
      }
      final leg = (
        at: txn.occurredAt,
        txnId: txn.id,
        sources: txn.sources,
        title: txn.displayTitle,
      );
      generatedTransferLegs
          .putIfAbsent(
            weakKey(txnAccountHint(txn), txn.amountCents, txn.direction),
            () => [],
          )
          .add(leg);
    }

    _KeptRef? keptOf(TxnDraft draft) {
      if (draft.externalId != null) {
        final ref = knownByKey[dedupeKey(draft)];
        if (ref != null) return ref;
      }
      final legs =
          generatedTransferLegs[weakKey(
            draft.accountHint,
            draft.amountCents,
            draft.direction,
          )];
      if (legs == null) return null;
      for (final leg in legs) {
        if (leg.at.difference(draft.occurredAt).abs() <=
            _session.config.mergeWindow) {
          return (txnId: leg.txnId, sources: leg.sources, title: leg.title);
        }
      }
      return null;
    }

    final freshRows = <ImportReportRow>[];
    final mergedRows = <ImportReportRow>[];
    final pendingRows = <int>[];
    final writeDrafts = <TxnDraft>[];
    final autoMerges = <_AutoMerge>[];
    for (final draft in parsed.drafts) {
      final kept = keptOf(draft);
      if (kept != null) {
        mergedRows.add(
          ImportReportRow(
            draft: draft,
            txnId: kept.txnId,
            keptSources: kept.sources,
            keptTitle: kept.title,
          ),
        );
        continue;
      }
      final match = matchImportDraft(
        draft: draft,
        txns: _session.view.txnsOf(),
        rawId: rawId,
        mergeWindow: _session.config.mergeWindow,
      );
      switch (match.kind) {
        case ImportMatchKind.fresh:
          writeDrafts.add(draft);
          freshRows.add(
            ImportReportRow(
              draft: draft,
              txnId: txnIdOf(rawId, draft.rowIndex),
            ),
          );
        case ImportMatchKind.pending:
          writeDrafts.add(draft);
          pendingRows.add(draft.rowIndex);
          freshRows.add(
            ImportReportRow(
              draft: draft,
              txnId: txnIdOf(rawId, draft.rowIndex),
            ),
          );
        case ImportMatchKind.autoBound:
          final keep = match.keep!;
          writeDrafts.add(draft);
          autoMerges.add(
            _AutoMerge(
              rowIndex: draft.rowIndex,
              keep: keep,
              calibrateTime: match.calibrateTime,
            ),
          );
          mergedRows.add(
            ImportReportRow(
              draft: draft,
              txnId: keep.id,
              keptSources: keep.sources,
              keptTitle: keep.displayTitle,
            ),
          );
      }
    }
    final mergedCount = mergedRows.length;

    await _session.run((tx) async {
      if (writeDrafts.isNotEmpty) {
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
            drafts: writeDrafts,
            issues: parsed.issues,
          ),
        );
      }
      for (final merge in autoMerges) {
        final draft = parsed.drafts.firstWhere(
          (item) => item.rowIndex == merge.rowIndex,
        );
        tx.append(
          (id, now) => TxnMergeConfirmed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            txnIds: [merge.keep.id, txnIdOf(rawId, merge.rowIndex)],
            keepTxnId: merge.keep.id,
            overrideTime: merge.calibrateTime ? draft.occurredAt : null,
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
          newTxns: freshRows.length,
          merged: mergedCount,
          issues: badRows,
          rejectedReason: null,
          rawId: rawId,
          pendingRows: pendingRows,
        ),
      );
    });

    return ImportReport(
      batchId: batchId,
      rows: rows,
      newTxns: freshRows.length,
      merged: mergedCount,
      pendingCount: pendingRows.length,
      issues: badRows,
      issueList: parsed.issues,
      rejected: false,
      rejectionReason: null,
      formatUnverified: !parsed.verified,
      freshRows: freshRows,
      mergedRows: mergedRows,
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

/// 账本列表里的标题口径：对方优先，没有对方时退回说明。
String _titleOf(String counterparty, String description) {
  final party = counterparty.trim();
  if (party.isNotEmpty) return party;
  return description.trim();
}
