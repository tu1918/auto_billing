import '../model/planning.dart';

DateTime occurrenceAt(DateTime anchor, int index, RecurrenceSpec spec) {
  if (index < 0 || spec.interval <= 0) {
    throw ArgumentError('周期参数无效');
  }
  switch (spec.unit) {
    case RecurrenceUnit.week:
      return DateTime(
        anchor.year,
        anchor.month,
        anchor.day + 7 * spec.interval * index,
        anchor.hour,
        anchor.minute,
        anchor.second,
        anchor.millisecond,
        anchor.microsecond,
      );
    case RecurrenceUnit.month:
      return _addMonthsClamped(anchor, spec.interval * index);
    case RecurrenceUnit.year:
      return _addMonthsClamped(anchor, 12 * spec.interval * index);
  }
}

List<DateTime> occurrencesBetween({
  required DateTime anchor,
  required RecurrenceSpec spec,
  required DateTime start,
  required DateTime end,
  int maxOccurrences = 1000,
}) {
  if (spec.interval <= 0 || maxOccurrences < 0) {
    throw ArgumentError('周期参数无效');
  }
  if (!start.isBefore(end)) return const [];

  final values = <DateTime>[];
  for (var index = 0; index < maxOccurrences; index++) {
    final value = occurrenceAt(anchor, index, spec);
    if (!value.isBefore(end)) break;
    if (!value.isBefore(start) && value.isBefore(end)) values.add(value);
  }
  return values;
}

DateTime _addMonthsClamped(DateTime anchor, int months) {
  final first = DateTime(anchor.year, anchor.month + months);
  final lastDay = DateTime(first.year, first.month + 1, 0).day;
  final day = anchor.day > lastDay ? lastDay : anchor.day;
  return DateTime(
    first.year,
    first.month,
    day,
    anchor.hour,
    anchor.minute,
    anchor.second,
    anchor.millisecond,
    anchor.microsecond,
  );
}
