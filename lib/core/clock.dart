abstract interface class Clock {
  DateTime now();
}

abstract interface class IdGen {
  String newId();
}

final class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now();
}

/// 时间有序的 id：同一毫秒内用自增序号保证全序。
final class UuidV7IdGen implements IdGen {
  UuidV7IdGen();

  int _sequence = 0;

  @override
  String newId() {
    final millis = DateTime.now().millisecondsSinceEpoch;
    final sequence = (_sequence++ & 0xFFF).toRadixString(16).padLeft(3, '0');
    return '${millis.toRadixString(16).padLeft(12, '0')}-$sequence';
  }
}
