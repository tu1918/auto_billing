import 'dart:convert';
import 'dart:io';

import '../../ports/privacy_marker.dart';

/// 原生侧的同意与能力开关，写在 `files/privacy_consent.json`。
///
/// `pageRead` / `pageOcr` 是 Android 后台无障碍采集的细粒度开关；服务可能先于
/// Flutter 启动，所以采集入口在读取内容前必须检查它们。iOS 截屏分享和相册导入
/// 都是用户主动触发的采集，只取决于整体隐私同意；这里把同意镜像成原生能力位，
/// 避免 iOS 误用 Android 的后台开关。
final class FilePrivacyMarker implements PrivacyMarker {
  FilePrivacyMarker({
    required Directory directory,
    bool? isAndroid,
    bool? isIOS,
    this.onWritten,
  }) : _file = File(
         '${directory.path}${Platform.pathSeparator}privacy_consent.json',
       ),
       _isAndroid = isAndroid ?? Platform.isAndroid,
       _isIOS = isIOS ?? Platform.isIOS;

  final File _file;
  final bool _isAndroid;
  final bool _isIOS;
  final Future<void> Function(Map<String, Object?> payload)? onWritten;

  @override
  Future<void> write({
    required bool granted,
    required String policyVersion,
    required bool pageRead,
    required bool pageOcr,
    bool autoOpenCaptureReview = false,
    bool captureMissedNotify = false,
  }) async {
    final androidPageRead = granted && pageRead;
    final androidPageOcr = androidPageRead && pageOcr;
    final iosPageCapture = _isIOS && granted;
    await _file.parent.create(recursive: true);
    final state = <String, Object?>{
      'granted': granted,
      'policyVersion': policyVersion,
      'pageRead': _isAndroid ? androidPageRead : iosPageCapture,
      'pageOcr': _isAndroid ? androidPageOcr : iosPageCapture,
      'autoOpenCaptureReview': granted && autoOpenCaptureReview,
      'captureMissedNotify': granted && captureMissedNotify,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    final payload = jsonEncode(state);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(payload, flush: true);
    try {
      await tmp.rename(_file.path);
    } on FileSystemException {
      if (await _file.exists()) await _file.delete();
      await tmp.rename(_file.path);
    }
    await onWritten?.call(state);
  }
}
