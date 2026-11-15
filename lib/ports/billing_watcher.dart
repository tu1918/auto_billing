import '../domain/model/draft.dart';
import '../domain/model/ledger_view.dart';
import '../domain/parser/csv_result.dart';

/// 一条到达本机的原始采集事件。Kotlin 侧只做传输层过滤，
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

/// 界面上的渠道引导类型。iOS 用「最近一次事件时间」判断渠道是否真的在工作；
/// `none` 表示这个来源在当前平台没有替代通道（如 iOS 的通知）。
enum SetupHint { screenshot, sms, hint, none }

/// 单个采集来源当前的状态。各来源并列，没有优先级。
final class WatcherStatus {
  const WatcherStatus({
    required this.source,
    required this.running,
    required this.permissionGranted,
    this.pending = 0,
    this.lastError,
    this.lastEventAt,
    this.setupHint,
  });

  final TxnSource source;
  final bool running;
  final bool permissionGranted;

  /// 尚未写入账本的事件数。
  final int pending;
  final String? lastError;

  /// 该渠道最近一次收到事件的时间。iOS 用它代替「服务是否开启」，
  /// 因为快捷指令自动化是否配置无法查询。Android 为 null。
  final DateTime? lastEventAt;

  /// 渠道引导类型；null 表示沿用 Android 原有的权限展示。
  final SetupHint? setupHint;
}

typedef BillingEventParser = CsvParseResult Function(CapturedEvent event);

/// 一个采集来源：通知、短信、支付页面各有一个实现。
/// 队列按来源独立，drain 出来的事件在 [ack] 前不会丢。
abstract interface class BillingWatcher {
  TxnSource get source;

  /// 解析器版本，写入 [Parsed] 时随事件一起落库。
  int get parserVersion;
  BillingEventParser get parser;

  Future<WatcherStatus> status();
  Future<List<CapturedEvent>> drain();
  Future<void> ack();
  Future<void> start();
  Future<void> stop();
  Future<void> requestPermission();
}

/// 一轮 drain 里某个来源拿到的事件。
final class WatchBatch {
  const WatchBatch({required this.watcher, required this.events});

  final BillingWatcher watcher;
  final List<CapturedEvent> events;
}

/// 所有来源的状态汇总，界面只读这一层。
final class CaptureOverview {
  const CaptureOverview(this.watchers);

  final List<WatcherStatus> watchers;

  int get pending => watchers.fold(0, (sum, item) => sum + item.pending);
  bool get anyRunning => watchers.any((item) => item.running);
}
