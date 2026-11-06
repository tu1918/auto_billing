abstract interface class Clock {
  DateTime now();
}

abstract interface class IdGen {
  String newId();
}
