import 'dart:typed_data';

/// 一份由系统文件选择器或分享入口交给 App 的本地账单文件。
///
/// `id` 只用于给原生分享队列回执；文件选择器拿到的文件不回写队列。
final class LocalBillFile {
  const LocalBillFile({
    required this.id,
    required this.fileName,
    required this.receivedAt,
    required this.bytes,
  });

  final String id;
  final String fileName;
  final DateTime receivedAt;
  final Uint8List bytes;
}

/// 快捷指令 / 分享识别完却没有产出待入账时，原生侧留下的一次性说明。
/// 开关打开时 App 会被直接拉起，这条说明就是届时前台弹窗的内容。
final class CaptureOutcomeNotice {
  const CaptureOutcomeNotice({
    required this.title,
    required this.message,
    required this.at,
  });

  final String title;
  final String message;
  final DateTime at;
}

/// 保活相关的设备状态。自启动与最近任务锁定无法查询，只记用户确认过的时间。
final class DeviceHealthStatus {
  const DeviceHealthStatus({
    this.accessibilityEnabled = false,
    this.batteryOptimizationIgnored = false,
    this.autoStartConfirmedAt,
    this.recentTaskLockedConfirmedAt,
  });

  final bool accessibilityEnabled;
  final bool batteryOptimizationIgnored;
  final DateTime? autoStartConfirmedAt;
  final DateTime? recentTaskLockedConfirmedAt;
}

/// 与采集无关的系统能力：导出文件、保活状态与系统设置跳转。
abstract interface class DeviceBridge {
  /// 把导出的诊断文件交给系统保存面板。返回 false 表示用户取消。
  Future<bool> saveFile(String path);

  /// 把导出的诊断文件交给系统分享面板。返回 false 表示没打开或平台不支持。
  Future<bool> shareFile(String path);

  /// 让用户选一份 JSON 适配文件，返回文件内容；取消或平台不支持时返回 null。
  Future<String?> pickJsonFile();

  /// 让用户选一份主题包（zip 或 JSON），返回原始字节；取消或平台不支持时返回 null。
  Future<Uint8List?> pickThemePack();

  /// 让用户选一张背景图，返回原始字节；取消或平台不支持时返回 null。
  Future<Uint8List?> pickBackgroundImage();

  /// 重启应用，让页面适配文件重新加载。平台不支持时静默返回。
  Future<void> restartApp();

  /// 打开本 App 的系统设置页。
  Future<void> openAppSettings();

  /// 打开系统的快捷指令 App；iOS 的截图与短信采集从这里配置。
  Future<void> openShortcuts();

  /// 打开「支付截图快捷指令」的 iCloud 共享页（快捷指令 App）。
  /// 在共享页点「添加快捷指令」即可完成「获取当前 App → 截屏 → 寄己记识别」配置。
  Future<void> openPaymentShortcutSetup();

  /// 从相册选择一张截图并交给平台完成识别。返回给用户看的结果文案；
  /// 用户取消或平台不支持时返回 null。
  Future<String?> importScreenshot();

  /// 分享扩展请求打开待入账时返回 true，并消费一次性请求。
  Future<bool> takePendingCaptureReview();

  /// 取走并清空原生侧留下的识别失败说明；没有时返回 null。
  Future<CaptureOutcomeNotice?> takePendingCaptureOutcomeNotice();

  /// 打开系统文件管理器，让用户直接选择一份本地账单。
  Future<LocalBillFile?> pickBillFile();

  /// 读取从其他 App 分享到寄己记、但还没确认导入的账单文件。
  Future<List<LocalBillFile>> pendingSharedBillFiles();

  /// 账单已经写入本地收件箱，确认删除原生分享队列里的副本。
  Future<void> ackSharedBillFiles(Set<String> ids);

  /// 读当前设备状态；读不到的字段给默认值，不抛异常。
  Future<DeviceHealthStatus> health();

  /// 以下跳转只负责打开系统页面，打不开时由平台侧写日志。
  Future<void> openAccessibilitySettings();

  Future<void> openBatteryOptimizationSettings();

  /// 直接弹出系统的电池优化豁免确认框；已豁免或平台不支持时静默返回。
  Future<void> requestBatteryOptimizationExemption();

  Future<void> openAutoStartSettings();

  /// 自启动 / 最近任务锁定没有可查询的系统状态，记下用户确认的时间。
  Future<void> confirmAutoStart();

  Future<void> confirmRecentTaskLocked();
}
