import '../../domain/model/draft.dart';

/// 一条到达本机的原始采集事件。通知与短信在 Kotlin 侧只做传输层过滤，
/// 语义判断留给 Dart 解析器。
final class CapturedEvent {
  const CapturedEvent({
    required this.id,
    required this.kind,
    required this.payload,
    required this.occurredAt,
    this.meta = const {},
  });

  /// 采集侧生成的事件 id，用来做幂等：同一条事件重复 drain 不会重复入库。
  final String id;
  final CaptureKind kind;

  /// 原样文本，解析失败时也保留。
  final String payload;
  final DateTime occurredAt;
  final Map<String, String> meta;
}

final class CaptureStatus {
  const CaptureStatus({
    this.notificationAccess = false,
    this.smsPermission = false,
    this.pending = 0,
  });

  final bool notificationAccess;
  final bool smsPermission;

  /// 尚未写入账本的采集事件数。
  final int pending;

  bool get ready => notificationAccess && smsPermission;
}

/// 通知 / 短信采集端口。iOS 与测试环境使用空实现。
abstract interface class CaptureSource {
  Future<CaptureStatus> status();

  /// 取出待写入的事件。实现必须保证取出的数据在 [ack] 前不会丢。
  Future<List<CapturedEvent>> drain();

  /// 确认本批事件已经成功写入账本。
  Future<void> ack();

  Future<void> openNotificationSettings();

  Future<void> requestSmsPermission();

  /// 把导出的诊断文件交给系统保存面板。返回 false 表示用户取消。
  Future<bool> saveFile(String path);
}
