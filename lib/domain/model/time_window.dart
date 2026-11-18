/// 一笔流水的真实发生时间可能落在的区间。
///
/// 账单写出的交易时间是点；成功页、通知只有「事件之后才观测到」的时刻，
/// 所以区间是单边的。补录没有时间证据时用 `null`，不拿当前时间冒充。
final class TimeWindow {
  const TimeWindow(this.from, this.to);

  const TimeWindow.point(DateTime at) : from = at, to = at;

  final DateTime from;
  final DateTime to;

  bool get isPoint => from == to;

  Duration get width => to.difference(from);

  bool overlaps(TimeWindow other) =>
      !to.isBefore(other.from) && !other.to.isBefore(from);

  /// 两个区间能否描述同一笔。两份原文都只给到秒时，差一秒仍算同一时刻：
  /// 不同平台记录同一笔的粒度不同。
  bool compatible(TimeWindow other) =>
      overlaps(other) ||
      (isPoint &&
          other.isPoint &&
          from.difference(other.from).abs() <= const Duration(seconds: 1));

  TimeWindow? intersect(TimeWindow other) {
    final start = from.isAfter(other.from) ? from : other.from;
    final end = to.isBefore(other.to) ? to : other.to;
    return start.isAfter(end) ? null : TimeWindow(start, end);
  }

  Map<String, Object?> toJson() => {
    'from': from.toIso8601String(),
    'to': to.toIso8601String(),
  };

  static TimeWindow? fromJson(Object? json) {
    if (json is! Map) return null;
    final from = json['from'];
    final to = json['to'];
    if (from is! String || to is! String) return null;
    return TimeWindow(DateTime.parse(from), DateTime.parse(to));
  }
}

/// 采集到页面文字的延迟上限：支付已完成，页面才出现，只可能往前错。
/// 与默认合并窗一致：页面可能停留数分钟才被重读。
const captureLag = Duration(minutes: 10);

/// 通知、短信到达延迟上限。
const arrivalLag = Duration(minutes: 5);

/// 下单到付款的常见间隔，用于只有「创建时间」的页面。
const createdToPaid = Duration(minutes: 30);
