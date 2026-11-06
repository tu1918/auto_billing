import 'dart:convert';

import '../../domain/model/draft.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/registry.dart';
import '../../domain/rules/mask.dart';

const diagnosticFormatVersion = 'diag-1';

const _maxSamples = 5;
const _maxSampleLength = 200;

final class DiagnosticSample {
  const DiagnosticSample({required this.rowIndex, required this.text});

  final int rowIndex;
  final String text;

  Map<String, Object?> toJson() => {'rowIndex': rowIndex, 'text': text};
}

final class DiagnosticBundle {
  const DiagnosticBundle({
    required this.format,
    required this.generatedAt,
    required this.batchId,
    required this.source,
    required this.parserVersion,
    required this.fileName,
    required this.fileSha256,
    required this.fileBytes,
    required this.rows,
    required this.badRows,
    required this.rejected,
    required this.rejectionReason,
    required this.formatUnverified,
    required this.missingColumns,
    required this.seenColumns,
    required this.samples,
    required this.samplesOmitted,
  });

  final String format;
  final DateTime generatedAt;
  final String batchId;
  final String source;
  final int parserVersion;
  final String? fileName;
  final String fileSha256;
  final int fileBytes;
  final int rows;
  final int badRows;
  final bool rejected;
  final String? rejectionReason;
  final bool formatUnverified;
  final List<String> missingColumns;
  final List<String> seenColumns;
  final List<DiagnosticSample> samples;
  final int samplesOmitted;

  Map<String, Object?> toJson() => {
        'format': format,
        'generatedAt': generatedAt.toIso8601String(),
        'batchId': batchId,
        'source': source,
        'parserVersion': parserVersion,
        'fileName': fileName,
        'fileSha256': fileSha256,
        'fileBytes': fileBytes,
        'rows': rows,
        'badRows': badRows,
        'rejected': rejected,
        'rejectionReason': rejectionReason,
        'formatUnverified': formatUnverified,
        'missingColumns': missingColumns,
        'seenColumns': seenColumns,
        'samples': samples.map((sample) => sample.toJson()).toList(),
        'samplesOmitted': samplesOmitted,
      };

  String toPrettyJson() =>
      const JsonEncoder.withIndent('  ').convert(toJson());
}

/// 只为「有行没进来」生成诊断包；干净导入返回 null。
DiagnosticBundle? buildParseFailureBundle({
  required String text,
  required BillSource source,
  required String batchId,
  required DateTime generatedAt,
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
}) {
  if (issues.isEmpty && !rejected) return null;

  final lines = text.split(RegExp(r'\r?\n'));
  final indexes = <int>{};
  for (final issue in issues) {
    if (issue.rowIndex >= 1 && issue.rowIndex <= lines.length) {
      indexes.add(issue.rowIndex);
    }
  }
  final ordered = indexes.toList()..sort();

  final samples = <DiagnosticSample>[];
  for (final rowIndex in ordered.take(_maxSamples)) {
    final masked = maskCsvLine(lines[rowIndex - 1], seenColumns);
    samples.add(
      DiagnosticSample(
        rowIndex: rowIndex,
        text: masked.length > _maxSampleLength
            ? masked.substring(0, _maxSampleLength)
            : masked,
      ),
    );
  }

  return DiagnosticBundle(
    format: diagnosticFormatVersion,
    generatedAt: generatedAt,
    batchId: batchId,
    source: source.name,
    parserVersion: 1,
    fileName: fileName,
    fileSha256: fileSha256,
    fileBytes: fileBytes,
    rows: rows,
    badRows: issues.length,
    rejected: rejected,
    rejectionReason: rejectionReason,
    formatUnverified: formatUnverified,
    missingColumns: missingColumns,
    seenColumns: seenColumns,
    samples: samples,
    samplesOmitted: ordered.length - samples.length,
  );
}
