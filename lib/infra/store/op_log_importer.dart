import 'dart:convert';
import 'dart:io';

import '../../domain/model/op.dart';
import '../../ports/ledger_store.dart';
import 'file_store.dart';

final class ImportedOpBatch {
  const ImportedOpBatch({
    required this.formatVersion,
    required this.base,
    required this.ops,
  });

  final int formatVersion;
  final int base;
  final List<Op> ops;
}

final class ImportedOpLog {
  const ImportedOpLog({required this.batches, required this.opCount});

  final List<ImportedOpBatch> batches;
  final int opCount;
}

/// 读取旧 `op_log.jsonl`，但不修改源文件；写入和切换由调用方负责。
final class OpLogImporter {
  Future<ImportedOpLog> read(File file) async {
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      return const ImportedOpLog(batches: [], opCount: 0);
    }

    var completeLength = bytes.length;
    if (bytes.last != 0x0A) {
      final newline = bytes.lastIndexOf(0x0A);
      completeLength = newline < 0 ? 0 : newline + 1;
    }
    if (completeLength == 0) {
      return const ImportedOpLog(batches: [], opCount: 0);
    }

    final String text;
    try {
      text = utf8.decode(bytes.sublist(0, completeLength));
    } catch (error) {
      throw StoreFailure('op_log 不是有效的 UTF-8：$error');
    }
    final lines = text.split('\n');
    final batches = <ImportedOpBatch>[];
    final seenIds = <String>{};
    var version = 0;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      if (line.isEmpty) {
        if (index == lines.length - 1) break;
        throw StoreFailure('op_log 第 ${index + 1} 行为空');
      }
      final decoded = _decodeLine(line, index + 1);
      if (decoded['format'] != opLogFormatVersion) {
        throw StoreFailure(
          'op_log 第 ${index + 1} 行使用不支持的格式版本：${decoded['format']}',
        );
      }
      final base = decoded['base'];
      if (base is! int) {
        throw StoreFailure('op_log 第 ${index + 1} 行缺少整数 base');
      }
      if (base != version) {
        throw StoreFailure(
          'op_log 版本不连续：期望 $version，实际 $base（第 ${index + 1} 行）',
        );
      }
      final rawOps = decoded['ops'];
      if (rawOps is! List) {
        throw StoreFailure('op_log 第 ${index + 1} 行缺少 ops');
      }
      if (rawOps.isEmpty) {
        throw StoreFailure('op_log 第 ${index + 1} 行包含空批次');
      }
      final ops = <Op>[];
      for (var opIndex = 0; opIndex < rawOps.length; opIndex++) {
        final raw = rawOps[opIndex];
        if (raw is! Map<String, Object?>) {
          throw StoreFailure(
            'op_log 第 ${index + 1} 行第 ${opIndex + 1} 个 op 不是对象',
          );
        }
        final Op op;
        try {
          op = Op.fromJson(raw);
        } on Object catch (error) {
          throw StoreFailure(
            'op_log 第 ${index + 1} 行第 ${opIndex + 1} 个 op 无效：$error',
          );
        }
        if (!seenIds.add(op.id)) {
          throw StoreFailure('op_log 包含重复事件 id：${op.id}');
        }
        ops.add(op);
      }
      batches.add(
        ImportedOpBatch(
          formatVersion: opLogFormatVersion,
          base: base,
          ops: List.unmodifiable(ops),
        ),
      );
      version += ops.length;
    }
    return ImportedOpLog(batches: List.unmodifiable(batches), opCount: version);
  }

  Map<String, Object?> _decodeLine(String line, int lineNumber) {
    try {
      final value = jsonDecode(line);
      if (value is! Map<String, Object?>) {
        throw const FormatException('不是 JSON 对象');
      }
      return value;
    } on Object catch (error) {
      throw StoreFailure('op_log 第 $lineNumber 行损坏：$error');
    }
  }
}
