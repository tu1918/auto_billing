/// 支付识别链路的关键节点出口。应用层只依赖这个端口，
/// 具体写到 logcat 还是别处由组合根决定。
abstract interface class CaptureTrace {
  Future<void> log(String event, Map<String, Object?> fields);
}
