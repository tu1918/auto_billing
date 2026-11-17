/// Android 侧解压码悬浮球的显隐控制。其它平台没有这个球，注入 null 即可。
abstract interface class PasswordBall {
  /// 打开/关闭悬浮球。打开失败时返回原因；关闭或成功返回 null。
  Future<PasswordBallIssue?> setEnabled(bool enabled);

  /// 原生侧当前是否开启；读不到时返回 null。
  Future<bool?> isEnabled();

  /// 当前系统是否支持悬浮球；Android 14 以下没有截图 OCR。
  Future<bool> isSupported();
}

/// 开关打开了却看不到球的几种原因，界面据此给出可操作的提示。
enum PasswordBallIssue {
  /// 无障碍服务没有真正绑定，开关只写进了偏好。
  serviceNotRunning,

  /// 系统版本过低，没有截图 OCR 能力。
  unsupportedSdk,

  /// 系统拒绝了悬浮窗的添加（厂商 ROM 限制等）。
  addFailed,
}
