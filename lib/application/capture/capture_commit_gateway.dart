import '../../domain/model/bill_password.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/recognition/recognition_result.dart';
import '../../ports/billing_watcher.dart';

/// 新码入桶后触发；由组合根决定怎么拿新码回头试解压缩包。
typedef NewBillPasswords = Future<void> Function(
  BillPasswordPlatform platform,
  List<String> codes,
);

final class RecognizedCapture {
  const RecognizedCapture({
    required this.event,
    required this.source,
    required this.recognizerId,
    required this.parserVersion,
    required this.result,
  });

  final CapturedEvent event;
  final TxnSource source;
  final String recognizerId;
  final int parserVersion;
  final RecognitionResult result;
}

final class CaptureSubmission {
  const CaptureSubmission(this.captures);

  final List<RecognizedCapture> captures;
}

final class CaptureCommit {
  const CaptureCommit({
    this.received = 0,
    this.stored = 0,
    this.skipped = 0,
    this.drafts = 0,
    this.issues = 0,
    this.newTxnIds = const [],
    this.newReviewIds = const [],
    this.mergedIntoExistingIds = const [],
    this.manualReceived = 0,
    this.perSource = const {},
    this.storedBySource = const {},
    this.skippedBySource = const {},
  });

  /// 本轮提交的事件数。
  final int received;

  /// 新写入账本的原始事件数。
  final int stored;

  /// 已经入过账、被幂等跳过的数量。
  final int skipped;

  /// 识别出的候选流水数。
  final int drafts;

  /// 识别问题数。
  final int issues;

  /// 本轮新增流水的 id，按时间从新到旧。通知点开时用第一条。
  final List<String> newTxnIds;

  /// 本轮新增流水里进入待入账的 id；只有这些才值得自动跳转复核卡片。
  final List<String> newReviewIds;

  /// 识别成功、但和账上已有流水是同一笔时被合并进去的那条流水 id。
  /// 这种情况没有新增流水，也不该报「截图未识别」，要告诉用户并到了哪里。
  final List<String> mergedIntoExistingIds;

  /// 本轮提交的用户主动识别事件数（分享截图 / 快捷指令）。
  final int manualReceived;

  /// 每个来源本轮 drain 到的事件数。
  final Map<TxnSource, int> perSource;

  final Map<TxnSource, int> storedBySource;

  final Map<TxnSource, int> skippedBySource;

  int get newTxns => newTxnIds.length;

  /// 本轮有几笔识别结果被并进了已有流水。
  int get mergedIntoExisting => mergedIntoExistingIds.length;

  bool get hasNewReview => newReviewIds.isNotEmpty;
}

abstract interface class CaptureCommitGateway {
  Future<CaptureCommit> submit(CaptureSubmission submission);
}
