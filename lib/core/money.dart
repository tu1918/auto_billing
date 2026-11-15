/// 金额一律用整数分表示，禁止浮点。
final class Money {
  const Money(this.cents);

  final int cents;

  static final RegExp _pattern = RegExp(
    r'^(-)?¥?(\d{1,3}(?:,\d{3})*|\d+)(?:\.(\d{1,2}))?$',
  );

  static Money? tryParse(String raw) {
    final match = _pattern.firstMatch(raw.trim());
    if (match == null) return null;
    final negative = match.group(1) == '-';
    final yuan = int.parse(match.group(2)!.replaceAll(',', ''));
    final fraction = (match.group(3) ?? '').padRight(2, '0');
    final value = yuan * 100 + int.parse(fraction);
    return Money(negative ? -value : value);
  }

  Money operator +(Money other) => Money(cents + other.cents);

  Money operator -(Money other) => Money(cents - other.cents);

  Money abs() => Money(cents.abs());

  @override
  String toString() {
    final sign = cents < 0 ? '-' : '';
    final magnitude = cents.abs();
    final yuan = magnitude ~/ 100;
    final fraction = (magnitude % 100).toString().padLeft(2, '0');
    return '$sign$yuan.$fraction';
  }

  @override
  bool operator ==(Object other) => other is Money && other.cents == cents;

  @override
  int get hashCode => cents.hashCode;
}
