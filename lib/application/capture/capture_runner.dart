import 'dart:async';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/wechat_transfer.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/capture_signals.dart';
import '../../ports/device_bridge.dart';
import '../../ports/diagnostics.dart';
import '../../ports/txn_notifier.dart';
import '../../ports/ui_prefs.dart';
import 'capture_commit_gateway.dart';
import '../usecases/capture_events.dart';
import '../usecases/ui_prefs.dart';
import 'watcher_registry.dart';

/// 采集轮询器：事件落盘后由 [signals] 立即唤醒，定时器只作兜底；
/// 回到前台时界面还会主动补一次。所有失败都写诊断日志，不向界面抛异常。
final class CaptureRunner {
  CaptureRunner({
    required this.registry,
    required this.capture,
    required this.diagnostics,
    required this.device,
    this.notifier,
    this.uiPrefs,
    this.signals,
    this.interval = const Duration(seconds: 20),
    this.wakeupDelay = const Duration(milliseconds: 150),
  });

  final WatcherRegistry registry;
  final CaptureEventsUseCase capture;
  final Diagnostics diagnostics;
  final DeviceBridge device;

  /// 识别到新增流水时发系统通知；测试与不支持通知的平台可以不传。
  final TxnNotifier? notifier;

  /// 设置页维护的通知类型开关；不传时全部视为开启。
  final UiPrefsUseCase? uiPrefs;

  /// 落盘唤醒信号；没有它时只靠 [interval] 轮询。
  final CaptureSignals? signals;
  final Duration interval;

  /// 一次落盘可能连续发多个信号，先合并再 drain。
  final Duration wakeupDelay;

  Timer? _timer;
  Timer? _wakeup;
  StreamSubscription<String>? _signalSub;
  bool _busy = false;
  bool _repeat = false;
  final _reports = StreamController<CaptureCommit>.broadcast();

  bool get running => _timer != null;

  /// 每轮真正写入了新证据时发一次，界面据此重建。
  Stream<CaptureCommit> get reports => _reports.stream;

  void start() {
    if (_timer != null) return;
    diagnostics.log(LogLevel.info, 'capture.runner_started', {
      'intervalSeconds': interval.inSeconds,
      'signalDriven': signals != null,
    });
    _timer = Timer.periodic(interval, (_) => unawaited(poll()));
    _signalSub = signals?.pending.listen(
      _onPending,
      onError: (Object error, StackTrace stack) {
        diagnostics.log(LogLevel.error, 'capture.signal_failed', {
          'error': '$error',
          'stack': '$stack',
        });
      },
    );
    unawaited(poll());
  }

  void stop() {
    if (_timer == null) return;
    _timer?.cancel();
    _timer = null;
    _wakeup?.cancel();
    _wakeup = null;
    unawaited(_signalSub?.cancel());
    _signalSub = null;
    _repeat = false;
    diagnostics.log(LogLevel.info, 'capture.runner_stopped');
  }

  void _onPending(String queue) {
    diagnostics.log(LogLevel.debug, 'capture.signalled', {'queue': queue});
    _wakeup?.cancel();
    _wakeup = Timer(wakeupDelay, () => unawaited(poll()));
  }

  Future<CaptureCommit?> poll() async {
    if (_busy) {
      // 正在处理时又落盘：当前轮结束后立即补一轮，不等下一个定时器。
      _repeat = true;
      return null;
    }
    _busy = true;
    try {
      final transfersBefore = _transferStates();
      final report = await capture();
      if (report.received > 0) {
        diagnostics.log(LogLevel.info, 'capture.runner_polled', {
          'received': report.received,
          'drafts': report.drafts,
          'issues': report.issues,
          'newTxns': report.newTxns,
        });
      }
      if (report.newTxns > 0) {
        await _notify(report);
      }
      if (report.received > 0) {
        await _notifyMissedCapture(report);
        await _notifyTransfers(transfersBefore);
        _reports.add(report);
      }
      return report;
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.runner_failed', {
        'error': '$error',
        'stack': '$stack',
      });
      return null;
    } finally {
      _busy = false;
      if (_repeat && _timer != null) {
        _repeat = false;
        unawaited(poll());
      }
    }
  }

  bool _notifyEnabled(TxnNotifyType type) =>
      uiPrefs?.isNotificationEnabled(type) ?? true;

  /// 用户主动分享截图或跑快捷指令，但这次没有识别出任何流水时提醒一次。
  /// 识别结果并入已有流水时 drafts > 0，不代表漏记，也不发提醒。
  /// 后台通知 / 短信 / 页面采集不触发，避免把日常轮询变成噪音。
  Future<void> _notifyMissedCapture(CaptureCommit report) async {
    if (report.manualReceived <= 0) return;
    if (report.newTxns > 0 || report.skipped > 0 || report.drafts > 0) return;
    if (!_notifyEnabled(TxnNotifyType.captureMissed)) return;
    final notifier = this.notifier;
    if (notifier == null) return;
    try {
      final posted = await notifier.notifyCaptureMissed();
      diagnostics.log(LogLevel.info, 'capture.missed_notified', {
        'manualReceived': report.manualReceived,
        'stored': report.stored,
        'issues': report.issues,
        'posted': posted,
      });
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.missed_notify_failed', {
        'manualReceived': report.manualReceived,
        'error': '$error',
        'stack': '$stack',
      });
    }
  }

  Future<void> _notify(CaptureCommit report) async {
    final notifier = this.notifier;
    if (notifier == null) return;

    final unread = _unreadNewTxns(report);
    if (unread.isNotEmpty && _notifyEnabled(TxnNotifyType.accountConfirm)) {
      final txnId = unread.first.id;
      try {
        final posted = await notifier.notifyAccountConfirmation(
          unread.length,
          txnId: txnId,
        );
        diagnostics.log(LogLevel.info, 'capture.account_confirm_notified', {
          'count': unread.length,
          'txnId': txnId,
          'posted': posted,
        });
      } catch (error, stack) {
        diagnostics.log(LogLevel.error, 'capture.account_confirm_failed', {
          'count': unread.length,
          'txnId': txnId,
          'error': '$error',
          'stack': '$stack',
        });
      }
    }

    if (!_notifyEnabled(TxnNotifyType.newTxn)) return;
    final count = report.newTxns;
    final txnId = report.newTxnIds.firstOrNull;
    try {
      final posted = await notifier.notifyNewTxns(count, txnId: txnId);
      diagnostics.log(LogLevel.info, 'capture.notified', {
        'count': count,
        'txnId': txnId,
        'posted': posted,
      });
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.notify_failed', {
        'count': count,
        'txnId': txnId,
        'error': '$error',
        'stack': '$stack',
      });
    }
  }

  List<Txn> _unreadNewTxns(CaptureCommit report) {
    if (report.newTxnIds.isEmpty) return const [];
    final byId = {for (final txn in capture.session.view.txnsOf()) txn.id: txn};
    return [
      for (final id in report.newTxnIds)
        if (byId[id]?.isAccountUnread ?? false) byId[id]!,
    ];
  }

  Map<String, WechatTransferEventKind> _transferStates() => {
    for (final transfer in capture.session.view.wechatTransferInbox.transfers)
      transfer.transferId: transfer.state,
  };

  /// 发起与对方收款各提醒一次：发起后用户能确认「这笔转出去了」，对方收款后
  /// 也知道状态变了；缺出账账户时明确说出来，否则用户不打开 App 就不知道
  /// 要不要补账户。同一笔的两条通知共用一个系统通知位，后一条覆盖前一条。
  Future<void> _notifyTransfers(
    Map<String, WechatTransferEventKind> statesBefore,
  ) async {
    if (notifier == null) return;
    if (!_notifyEnabled(TxnNotifyType.wechatTransfer)) return;

    final initiated = _freshTransfers(
      statesBefore,
      WechatTransferEventKind.initiated,
    );
    if (initiated.isNotEmpty) {
      await _postTransferNotice(
        logEvent: 'capture.transfer_initiated_notified',
        title: '微信转账已发起',
        status: '待对方确认',
        fresh: initiated,
      );
    }

    final confirmed = _freshTransfers(
      statesBefore,
      WechatTransferEventKind.confirmed,
    );
    if (confirmed.isNotEmpty) {
      await _postTransferNotice(
        logEvent: 'capture.transfer_notified',
        title: '微信转账已确认',
        status: '已收款',
        fresh: confirmed,
      );
    }
  }

  List<WechatTransferView> _freshTransfers(
    Map<String, WechatTransferEventKind> statesBefore,
    WechatTransferEventKind kind,
  ) => [
    for (final transfer in capture.session.view.wechatTransferInbox.transfers)
      if (transfer.state == kind && statesBefore[transfer.transferId] != kind)
        transfer,
  ];

  Future<void> _postTransferNotice({
    required String logEvent,
    required String title,
    required String status,
    required List<WechatTransferView> fresh,
  }) async {
    final notifier = this.notifier;
    if (notifier == null) return;
    final needAccount = fresh
        .where((transfer) => transfer.accountMissing)
        .length;
    final first = fresh.first;
    final amount = first.amountCents == null
        ? '金额未识别'
        : '¥${Money(first.amountCents!)}';
    final body = StringBuffer('${first.counterparty} $amount $status');
    if (fresh.length > 1) body.write(' 等 ${fresh.length} 笔');
    if (needAccount > 0) body.write(' · 待确定出账账户');
    try {
      final posted = await notifier.notifyWechatTransfer(
        title: title,
        body: body.toString(),
      );
      diagnostics.log(LogLevel.info, logEvent, {
        'count': fresh.length,
        'needAccount': needAccount,
        'posted': posted,
      });
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.transfer_notify_failed', {
        'title': title,
        'count': fresh.length,
        'error': '$error',
        'stack': '$stack',
      });
    }
  }

  Future<CaptureOverview> status() async {
    try {
      return CaptureOverview(await registry.statusAll());
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.status_failed', {
        'error': '$error',
        'stack': '$stack',
      });
      return const CaptureOverview([]);
    }
  }

  Future<bool> saveFile(String path) => device.saveFile(path);

  Future<bool> shareFile(String path) => device.shareFile(path);

  Future<FileRef> exportDiagnostics() =>
      diagnostics.exportBundle(payload: const {'format': 'capture-export-1'});
}
