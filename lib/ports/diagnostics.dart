enum LogLevel { debug, info, warning, error }

final class FileRef {
  const FileRef(this.path);

  final String path;

  @override
  String toString() => 'FileRef($path)';
}

/// 本地诊断：环形日志 + 用户主动触发的导出。实现不得联网。
abstract interface class Diagnostics {
  void log(LogLevel level, String event, [Map<String, Object?>? fields]);

  Future<FileRef> exportBundle({Map<String, Object?>? payload});
}
