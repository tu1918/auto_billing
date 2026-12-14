import 'dart:convert';

/// 首页流水的时间范围。
enum HomeFlowPeriod {
  today('今日'),
  month('本月'),
  quarter('本季度'),
  year('今年');

  const HomeFlowPeriod(this.label);
  final String label;
}

/// 首页内容的显示配置。
///
/// 口径只有一套：待收 / 待还是实际债务（欠条）按时间窗的到期切片，
/// 预计转移是计划层期次的窗口合计。这里只决定首页显示哪几条，
/// 不改变任何口径。
final class HomeStripsSettings {
  const HomeStripsSettings({
    this.monthReceivable = true,
    this.monthPayable = true,
    this.monthPlannedTransfer = false,
    this.upcomingDues = false,
    this.upcomingDays = 7,
    this.showCalendar = false,
    this.flowPeriod = HomeFlowPeriod.month,
  });

  /// 未配置过时的默认值：只显示本月待收 / 待还，保持首页干净。
  const HomeStripsSettings.fallback() : this();

  static const _minUpcomingDays = 1;
  static const _maxUpcomingDays = 365;

  /// 本月待收：窗口内到期的对外应收（含分期期次）。
  final bool monthReceivable;

  /// 本月待还：窗口内到期的对外应付（含分期期次）。
  final bool monthPayable;

  /// 本月预计转移：计划层转移期次的窗口合计，措辞用「预计」与债务区分。
  final bool monthPlannedTransfer;

  /// 未来 N 天待收待还：自定义时间窗的到期切片。
  final bool upcomingDues;

  /// 自定义时间窗的天数，[1, 365]。
  final int upcomingDays;

  /// 首页是否显示收支日历。
  final bool showCalendar;

  /// 首页流水范围；日 / 月视图只按天分组，季度和年保留月份分组。
  final HomeFlowPeriod flowPeriod;

  HomeStripsSettings copyWith({
    bool? monthReceivable,
    bool? monthPayable,
    bool? monthPlannedTransfer,
    bool? upcomingDues,
    int? upcomingDays,
    bool? showCalendar,
    HomeFlowPeriod? flowPeriod,
  }) => HomeStripsSettings(
    monthReceivable: monthReceivable ?? this.monthReceivable,
    monthPayable: monthPayable ?? this.monthPayable,
    monthPlannedTransfer: monthPlannedTransfer ?? this.monthPlannedTransfer,
    upcomingDues: upcomingDues ?? this.upcomingDues,
    upcomingDays: upcomingDays ?? this.upcomingDays,
    showCalendar: showCalendar ?? this.showCalendar,
    flowPeriod: flowPeriod ?? this.flowPeriod,
  );

  Map<String, Object?> toJson() => {
    'monthReceivable': monthReceivable,
    'monthPayable': monthPayable,
    'monthPlannedTransfer': monthPlannedTransfer,
    'upcomingDues': upcomingDues,
    'upcomingDays': upcomingDays,
    'showCalendar': showCalendar,
    'flowPeriod': flowPeriod.name,
  };

  /// JSON 里缺字段或数值越界时回落到默认值，保证旧配置可读。
  factory HomeStripsSettings.fromJson(Map<String, Object?> json) {
    bool flag(String key, bool fallback) =>
        json[key] is bool ? json[key]! as bool : fallback;
    final days = json['upcomingDays'];
    final upcomingDays = days is int
        ? days.clamp(_minUpcomingDays, _maxUpcomingDays)
        : 7;
    final periodName = json['flowPeriod'];
    return HomeStripsSettings(
      monthReceivable: flag('monthReceivable', true),
      monthPayable: flag('monthPayable', true),
      monthPlannedTransfer: flag('monthPlannedTransfer', false),
      upcomingDues: flag('upcomingDues', false),
      upcomingDays: upcomingDays,
      showCalendar: flag('showCalendar', false),
      flowPeriod: HomeFlowPeriod.values.firstWhere(
        (period) => period.name == periodName,
        orElse: () => HomeFlowPeriod.month,
      ),
    );
  }

  factory HomeStripsSettings.fromJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, Object?>
          ? HomeStripsSettings.fromJson(decoded)
          : const HomeStripsSettings.fallback();
    } on FormatException {
      return const HomeStripsSettings.fallback();
    }
  }

  String toJsonString() => jsonEncode(toJson());
}
