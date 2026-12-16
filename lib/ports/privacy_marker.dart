/// 写给 Android 原生侧的隐私标记。
///
/// 通知监听与无障碍服务可能先于 Flutter 启动，原生侧只认这个落盘标记：
/// 没有有效同意时不读取、不入队；页面文字读取与截图 OCR 还要各自的开关。
abstract interface class PrivacyMarker {
  Future<void> write({
    required bool granted,
    required String policyVersion,
    required bool pageRead,
    required bool pageOcr,
    bool autoOpenCaptureReview = false,
    bool captureMissedNotify = false,
  });
}
