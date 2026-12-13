/// 启动时冻结的功能能力快照。页面只读取它，不自行切换模块。
final class AppFeatures {
  const AppFeatures({required this.accountTrackingEnabled});

  static const all = AppFeatures(accountTrackingEnabled: true);
  static const noAccounts = AppFeatures(accountTrackingEnabled: false);

  final bool accountTrackingEnabled;
}
