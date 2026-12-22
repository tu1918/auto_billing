/// 常驻托盘的页面。
///
/// 首页永远留在托盘里；其余展示页都可以在页面右上角的「更多操作」里
/// 选择加入 / 移出托盘，顺序固定，不随加入先后变化。
/// 托盘里只剩首页时，界面隐藏托盘并把「记一笔」居中。
enum TrayPage {
  home('首页'),
  income('收入'),
  allocation('分配'),
  debts('债务往来'),
  accounts('账户'),
  settings('设置');

  const TrayPage(this.label);

  final String label;

  /// 永远留在托盘里的页面：只有首页。
  static const permanent = [TrayPage.home];

  /// 可以从页面右上角「更多操作」加入托盘的页面；顺序即托盘里的排列顺序。
  static const pinnable = [
    TrayPage.income,
    TrayPage.allocation,
    TrayPage.debts,
    TrayPage.accounts,
    TrayPage.settings,
  ];

  /// 首次使用时的默认托盘：首页 + 收入、分配、往来。
  static const defaults = {
    TrayPage.income,
    TrayPage.allocation,
    TrayPage.debts,
  };
}

/// 按用户偏好得到托盘的页面与顺序：首页在前，已加入的展示页随后。
///
/// [pinned] 为 null 表示从未配置过，读默认托盘；空集合表示用户把首页之外的
/// 页面全部移出，此时结果只剩首页。
List<TrayPage> resolveTrayPages(
  Set<TrayPage>? pinned, {
  bool accountsEnabled = true,
}) {
  final selected = pinned ?? TrayPage.defaults;
  return [
    ...TrayPage.permanent,
    for (final page in TrayPage.pinnable)
      if (selected.contains(page) &&
          (page != TrayPage.accounts || accountsEnabled))
        page,
  ];
}