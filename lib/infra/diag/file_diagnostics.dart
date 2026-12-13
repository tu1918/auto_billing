import 'dart:convert';
import 'dart:io';

import '../../core/clock.dart';
import '../../ports/diagnostics.dart';

const int _defaultMaxBytes = 256 * 1024;
const int _defaultMaxExports = 5;

typedef SharedLogPaths = Future<List<String>> Function();

final class FileDiagnostics implements Diagnostics {
  FileDiagnostics({
    required this._directory,
    this.maxBytes = _defaultMaxBytes,
    this.maxExports = _defaultMaxExports,
    this.sharedCaptureLogPaths,
    Clock clock = const SystemClock(),
  }) : _clock = clock;

  final Directory _directory;
  final int maxBytes;
  final int maxExports;
  final Clock _clock;
  final SharedLogPaths? sharedCaptureLogPaths;

  File get _logFile =>
      File('${_directory.path}${Platform.pathSeparator}diagnostics.log');

  /// Kotlin 采集侧与 Dart 写在同一个诊断目录，导出时一起带走。
  File get _captureLogFile =>
      File('${_directory.path}${Platform.pathSeparator}capture.log');

  /// 未识别页面的本机样本（包名、Activity、时间、页面文字）。
  File get _pageSampleFile =>
      File('${_directory.path}${Platform.pathSeparator}page_samples.jsonl');

  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {
    _directory.createSync(recursive: true);
    final line = jsonEncode({
      'at': _clock.now().toUtc().toIso8601String(),
      'level': level.name,
      'event': event,
      'fields': ?fields,
    });
    final file = _logFile;
    file.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    if (file.lengthSync() > maxBytes) _trim(file);
  }

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async {
    _directory.createSync(recursive: true);
    final exportedAt = _clock.now();
    final file = _uniqueExportFile(exportedAt);
    final content = const JsonEncoder.withIndent('  ').convert({
      'format': 'diag-export-1',
      'exportedAt': exportedAt.toUtc().toIso8601String(),
      'payload': payload,
      'logs': _readJsonLines(_logFile),
      'captureLogs': [
        ..._readJsonLines(_captureLogFile),
        ...await _sharedCaptureLogLines(),
      ],
      'pageSamples': _readJsonLines(_pageSampleFile),
    });
    await file.writeAsString(content, flush: true);
    _pruneExports();
    return FileRef(file.path);
  }

  /// 只丢最旧的行，保留从行首开始的完整尾部。
  void _trim(File file) {
    final bytes = file.readAsBytesSync();
    var start = bytes.length - maxBytes;
    while (start < bytes.length && bytes[start] != 0x0A) {
      start++;
    }
    start++;
    final temp = File('${file.path}.tmp');
    temp.writeAsBytesSync(bytes.sublist(start), flush: true);
    temp.renameSync(file.path);
  }

  Future<List<Object?>> _sharedCaptureLogLines() async {
    final provider = sharedCaptureLogPaths;
    if (provider == null) return const [];
    try {
      final paths = await provider();
      return [
        for (final path in paths) ..._readJsonLines(File(path)),
      ];
    } on Object {
      // 共享日志读不到时导出仍应成功；主诊断日志会保留本地错误。
      return const [];
    }
  }

  List<Object?> _readJsonLines(File file) {
    if (!file.existsSync()) return const [];
    final logs = <Object?>[];
    for (final line in file.readAsStringSync().split('\n')) {
      if (line.isEmpty) continue;
      try {
        logs.add(jsonDecode(line));
      } catch (_) {
        // 损坏的日志行不应让整份导出失败。
      }
    }
    return logs;
  }

  File _uniqueExportFile(DateTime at) {
    final base = 'diagnostics-${at.millisecondsSinceEpoch}';
    var file = File('${_directory.path}${Platform.pathSeparator}$base.json');
    var suffix = 1;
    while (file.existsSync()) {
      file = File(
        '${_directory.path}${Platform.pathSeparator}$base-$suffix.json',
      );
      suffix++;
    }
    return file;
  }

  void _pruneExports() {
    final files =
        _directory.listSync().whereType<File>().where((file) {
          final name = file.uri.pathSegments.last;
          return name.startsWith('diagnostics-') && name.endsWith('.json');
        }).toList()..sort((a, b) {
          final byTime = a.statSync().modified.compareTo(b.statSync().modified);
          return byTime != 0 ? byTime : a.path.compareTo(b.path);
        });
    while (files.length > maxExports) {
      files.removeAt(0).deleteSync();
    }
  }
}
