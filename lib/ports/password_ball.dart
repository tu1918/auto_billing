/// Android 侧解压码悬浮球的显隐控制。其它平台没有这个球，注入 null 即可。
abstract interface class PasswordBall {
  Future<void> setEnabled(bool enabled);

  /// 原生侧当前是否开启；读不到时返回 null。
  Future<bool?> isEnabled();
}
