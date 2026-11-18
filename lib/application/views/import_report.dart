import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../diagnostics/diagnostic_bundle.dart';

/// 导入的一行：账单草稿与账本里对应的那条流水。
/// 新增行带上本次写入的 id；被判定为已存在的行指向账本里保留的那条。
final class ImportReportRow {
  const ImportReportRow({
    required this.draft,
    required this.txnId,
    this.keptSources = const {},
    this.keptTitle = '',
  });

  final TxnDraft draft;

  /// 新增行：本次写入的流水 id；已存在行：账本里保留的流水 id。
  final String txnId;

  /// 已存在行：保留那条的来源；新增行为空。
  final Set<TxnSource> keptSources;

  /// 已存在行：保留那条的标题；新增行为空。
  final String keptTitle;
}

final class ImportReport {
  const ImportReport({
    required this.batchId,
    required this.rows,
    required this.newTxns,
    required this.merged,
    required this.issues,
    this.pendingCount = 0,
    required this.issueList,
    required this.rejected,
    required this.rejectionReason,
    required this.formatUnverified,
    this.freshRows = const [],
    this.mergedRows = const [],
    this.diagnostics,
  });

  final String batchId;
  final int rows;
  final int newTxns;
  final int merged;
  final int issues;

  /// 无法明确合并、也无法明确新增，留给待对账的行数。
  final int pendingCount;
  final List<ParseIssue> issueList;
  final bool rejected;
  final String? rejectionReason;
  final bool formatUnverified;

  /// 这次真正写进账本 / 因已存在而跳过的行，供导入历史留明细。
  final List<ImportReportRow> freshRows;
  final List<ImportReportRow> mergedRows;

  /// 有行没进来时才有；内容已脱敏，可直接给用户预览。
  final DiagnosticBundle? diagnostics;
}
