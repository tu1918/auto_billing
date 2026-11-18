import 'dart:convert';
import 'dart:io';

import '../../domain/model/op.dart';
import '../../ports/ledger_store.dart';

const int opLogFormatVersion = 1;

const int _newline = 0x0A;

/// 追加式 op_log。一行是一个提交批次，批次内 op 要么整体生效，要么整体丢弃。
final class FileStore implements LedgerStore {
  FileStore({required Directory directory, String fileName = 'op_log.jsonl'})
    : _file = File('${directory.path}${Platform.pathSeparator}$fileName');

  final File _file;
  final List<Op> _ops = [];
  int _version = 0;
  Future<void>? _loading;

  Future<void> _ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    if (!await _file.exists()) {
      await _file.parent.create(recursive: true);
      await _file.create();
      return;
    }

    final bytes = await _file.readAsBytes();
    var length = bytes.length;
    if (length > 0 && bytes[length - 1] != _newline) {
      var cut = length - 1;
      while (cut >= 0 && bytes[cut] != _newline) {
        cut--;
      }
      length = cut + 1;
      final tail = await _file.open(mode: FileMode.append);
      try {
        await tail.truncate(length);
      } finally {
        await tail.close();
      }
    }
    if (length == 0) return;

    final String text;
    try {
      text = utf8.decode(bytes.sublist(0, length));
    } catch (error) {
      throw StoreFailure('op_log 不是有效的 UTF-8：$error');
    }

    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (i == lines.length - 1 && line.isEmpty) break;
      if (line.isEmpty) throw StoreFailure('op_log 第 ${i + 1} 行为空');
      try {
        _applyBatch(jsonDecode(line), i + 1);
      } on StoreFailure {
        rethrow;
      } catch (error) {
        throw StoreFailure('op_log 第 ${i + 1} 行损坏：$error');
      }
    }
  }

  void _applyBatch(Object? decoded, int lineNumber) {
    if (decoded is! Map<String, Object?>) {
      throw StoreFailure('op_log 第 $lineNumber 行不是对象');
    }
    if (decoded['format'] != opLogFormatVersion) {
      throw const StoreFailure('不支持的 op_log 格式版本');
    }
    final base = decoded['base'];
    if (base != _version) {
      throw StoreFailure('op_log 版本不连续：期望 $_version，实际 $base');
    }
    final rawOps = decoded['ops'];
    if (rawOps is! List) {
      throw StoreFailure('op_log 第 $lineNumber 行缺少 ops');
    }
    final ops = [
      for (final raw in rawOps)
        if (raw is Map<String, Object?>)
          Op.fromJson(raw)
        else
          throw StoreFailure('op_log 第 $lineNumber 行的 op 不是对象'),
    ];
    _ops.addAll(ops);
    _version += ops.length;
  }

  @override
  Future<int> version() async {
    await _ensureLoaded();
    return _version;
  }

  @override
  Future<List<Op>> readAll() async {
    await _ensureLoaded();
    return List.unmodifiable(_ops);
  }

  @override
  Future<AppendResult> append(List<Op> ops, {required int base}) async {
    await _ensureLoaded();
    if (base != _version) return AppendRejected(_version);
    if (ops.isEmpty) {
      return AppendAccepted(AppendOutcome(version: _version, opIds: const []));
    }

    final record = jsonEncode({
      'format': opLogFormatVersion,
      'base': _version,
      'ops': [for (final op in ops) op.toJson()],
    });
    await _file.writeAsString('$record\n', mode: FileMode.append, flush: true);

    _ops.addAll(ops);
    _version += ops.length;
    return AppendAccepted(
      AppendOutcome(version: _version, opIds: ops.map((op) => op.id).toList()),
    );
  }

  @override
  Future<void> rewrite(List<Op> ops) async {
    await _ensureLoaded();
    final payload = ops.isEmpty
        ? ''
        : '${jsonEncode({
            'format': opLogFormatVersion,
            'base': 0,
            'ops': [for (final op in ops) op.toJson()],
          })}\n';
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.rewrite');
    await tmp.writeAsString(payload, flush: true);
    try {
      await tmp.rename(_file.path);
    } on FileSystemException {
      if (await _file.exists()) await _file.delete();
      await tmp.rename(_file.path);
    }
    _ops
      ..clear()
      ..addAll(ops);
    _version = ops.length;
  }
}
