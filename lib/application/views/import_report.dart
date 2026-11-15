import '../../domain/model/draft.dart';
import '../diagnostics/diagnostic_bundle.dart';

final class ImportReport {
  const ImportReport({
    required this.batchId,
    required this.rows,
    required this.newTxns,
    required this.merged,
    required this.issues,
    required this.issueList,
    required this.rejected,
    required this.rejectionReason,
    required this.formatUnverified,
    this.freshDrafts = const [],
    this.mergedDrafts = const [],
    this.diagnostics,
  });

  final String batchId;
  final int rows;
  final int newTxns;
  final int merged;
  final int issues;
  final List<ParseIssue> issueList;
  final bool rejected;
  final String? rejectionReason;
  final bool formatUnverified;

  /// 这次真正写进账本 / 因已存在而跳过的行，供导入历史留明细。
  final List<TxnDraft> freshDrafts;
  final List<TxnDraft> mergedDrafts;

  /// 有行没进来时才有；内容已脱敏，可直接给用户预览。
  final DiagnosticBundle? diagnostics;
}
