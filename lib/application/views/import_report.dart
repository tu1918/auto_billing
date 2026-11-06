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

  /// 有行没进来时才有；内容已脱敏，可直接给用户预览。
  final DiagnosticBundle? diagnostics;
}
