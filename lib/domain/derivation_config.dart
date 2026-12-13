final class DerivationConfig {
  const DerivationConfig({
    this.mergeWindow = const Duration(minutes: 10),
    this.pairWindow = const Duration(minutes: 10),
    this.repayWindow = const Duration(hours: 2),
    this.autoThreshold = 0.8,
    this.pendingThreshold = 0.5,
    this.appDefaultAccounts = const {},
    this.historyImportInProgress = false,
    this.accountTrackingEnabled = true,
    this.planningPastMonths = 12,
    this.planningAheadMonths = 24,
  });

  /// 弱匹配键（同账户、同金额、同方向）的时间窗。强键 `externalId`
  /// 不受这个窗口限制。
  final Duration mergeWindow;
  final Duration pairWindow;
  final Duration repayWindow;
  final double autoThreshold;
  final double pendingThreshold;

  /// 应用（渠道或包名）→ 默认账户 id。解析器没识别到账户时，流水先显示
  /// 这个账户但保持未读；用户读过之后才落账户锁并计入余额。
  final Map<String, String> appDefaultAccounts;

  /// 初始化导入正在逐份写入。导入完成前，账单覆盖区间里的空白日也可能
  /// 只是还没轮到导入，派生层先不报「整天无流水」缺口。
  final bool historyImportInProgress;
  final bool accountTrackingEnabled;
  final int planningPastMonths;
  final int planningAheadMonths;

  DerivationConfig copyWith({
    Duration? mergeWindow,
    Duration? pairWindow,
    Duration? repayWindow,
    double? autoThreshold,
    double? pendingThreshold,
    Map<String, String>? appDefaultAccounts,
    bool? historyImportInProgress,
    bool? accountTrackingEnabled,
    int? planningPastMonths,
    int? planningAheadMonths,
  }) => DerivationConfig(
    mergeWindow: mergeWindow ?? this.mergeWindow,
    pairWindow: pairWindow ?? this.pairWindow,
    repayWindow: repayWindow ?? this.repayWindow,
    autoThreshold: autoThreshold ?? this.autoThreshold,
    pendingThreshold: pendingThreshold ?? this.pendingThreshold,
    appDefaultAccounts: appDefaultAccounts ?? this.appDefaultAccounts,
    historyImportInProgress:
        historyImportInProgress ?? this.historyImportInProgress,
    accountTrackingEnabled:
        accountTrackingEnabled ?? this.accountTrackingEnabled,
    planningPastMonths: planningPastMonths ?? this.planningPastMonths,
    planningAheadMonths: planningAheadMonths ?? this.planningAheadMonths,
  );
}
