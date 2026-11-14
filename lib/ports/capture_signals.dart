/// 采集队列的唤醒信号：Kotlin 侧在事件完整落盘后发出。
/// 消费方只关心「有新事件」，具体内容仍从待处理队列 drain。
abstract interface class CaptureSignals {
  /// 每个值是来源队列名：`notify` / `sms` / `page`。
  Stream<String> get pending;
}
