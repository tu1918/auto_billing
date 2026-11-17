import 'dart:convert';
import 'dart:io';

import '../../ports/privacy_marker.dart';

/// 原生侧的同意与能力开关，写在 `files/privacy_consent.json`。
///
/// Kotlin 在通知、短信、无障碍三个入口每次读取前检查这个文件；Dart 在
/// 同意、撤回或切换页面能力时原子覆盖。文件不存在或损坏一律按“未同意”处理。
final class FilePrivacyMarker implements PrivacyMarker {
  FilePrivacyMarker({required Directory directory})
    : _file = File(
        '${directory.path}${Platform.pathSeparator}privacy_consent.json',
      );

  final File _file;

  @override
  Future<void> write({
    required bool granted,
    required String policyVersion,
    required bool pageRead,
    required bool pageOcr,
  }) async {
    await _file.parent.create(recursive: true);
    final payload = jsonEncode({
      'granted': granted,
      'policyVersion': policyVersion,
      'pageRead': granted && pageRead,
      'pageOcr': granted && pageRead && pageOcr,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    });
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(payload, flush: true);
    try {
      await tmp.rename(_file.path);
    } on FileSystemException {
      if (await _file.exists()) await _file.delete();
      await tmp.rename(_file.path);
    }
  }
}
