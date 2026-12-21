/// 常驻托盘的页面。
///
/// 首页与规划是常驻的两页，不能移出；其余管理页可以在页面右上角的
/// 「更多操作」里选择加入 / 移出托盘，顺序固定，不随加入先后变化。
enum TrayPage {
  home('首页'),
  planning('规划'),
  plans('计划管理'),
  debts('债务往来'),
  recurring('周期管理'),
  accounts('账户'),
  settings('设置');

  const TrayPage(this.label);

  final String label;

  /// 永远留在托盘里的两页。
  static const permanent = [TrayPage.home, TrayPage.planning];

  /// 可以从页面右上角「更多操作」加入托盘的页面；顺序即托盘里的排列顺序。
  static const pinnable = [
    TrayPage.plans,
    TrayPage.debts,
    TrayPage.recurring,
    TrayPage.accounts,
    TrayPage.settings,
  ];
}

/// 按用户偏好得到托盘的页面与顺序：首页、规划在前，已加入的管理页随后。
List<TrayPage> resolveTrayPages(
  Set<TrayPage> pinned, {
  bool accountsEnabled = true,
}) => [
  ...TrayPage.permanent,
  for (final page in TrayPage.pinnable)
    if (pinned.contains(page) &&
        (page != TrayPage.accounts || accountsEnabled))
      page,
];
