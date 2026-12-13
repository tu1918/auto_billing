import '../../ports/device_bridge.dart';
import 'import_from_mailbox.dart';

/// 用户可见的本地账单导入结果，合并分享队列与文件选择器两种来源。
final class LocalBillImportReport {
  const LocalBillImportReport({
    this.cancelled = false,
    this.received = 0,
    this.imported = 0,
    this.duplicates = 0,
    this.skipped = 0,
    this.needsPassword = 0,
    this.failed = 0,
    this.newTxns = 0,
    this.merged = 0,
  });

  final bool cancelled;
  final int received;
  final int imported;
  final int duplicates;
  final int skipped;
  final int needsPassword;
  final int failed;
  final int newTxns;
  final int merged;

  bool get hasChanges =>
      imported > 0 || duplicates > 0 || skipped > 0 || failed > 0;

  String get message {
    if (cancelled || received == 0) return '';
    if (skipped == received) return '没有识别到支持的账单文件';
    final parts = <String>[
      if (imported > 0) '导入 $imported 份',
      if (duplicates > 0) '重复 $duplicates 份',
      if (skipped > 0) '跳过 $skipped 份',
      if (needsPassword > 0) '待解压 $needsPassword 份',
      if (failed > 0) '失败 $failed 份',
    ];
    final counts = parts.isEmpty ? '处理完成' : parts.join('，');
    if (newTxns == 0 && merged == 0) return counts;
    return '$counts；新增 $newTxns 笔，合并 $merged 笔';
  }
}

/// 把系统分享和文件管理器送来的本地账单接入既有导入链路。
///
/// 分享队列只在原文件成功写入账单收件箱、或确认不是账单后回执删除；
/// App 异常退出时会保留原文件，下次启动继续处理。
final class ImportLocalBillsUseCase {
  ImportLocalBillsUseCase({required this.device, required this.importer});

  final DeviceBridge device;
  final ImportFromMailboxUseCase importer;

  Future<LocalBillImportReport>? _syncing;

  /// 读取系统分享到寄己记的文件。多个页面同时触发时共用同一轮处理。
  Future<LocalBillImportReport> syncShared() {
    final running = _syncing;
    if (running != null) return running;
    late final Future<LocalBillImportReport> next;
    next = _syncShared().whenComplete(() {
      if (identical(_syncing, next)) _syncing = null;
    });
    _syncing = next;
    return next;
  }

  Future<LocalBillImportReport> _syncShared() async {
    final files = await device.pendingSharedBillFiles();
    if (files.isEmpty) return const LocalBillImportReport();
    final result = await importer.importLocalFiles(files);
    await device.ackSharedBillFiles(result.handledIds);
    return _reportOf(result);
  }

  /// 打开系统文件管理器，选择一份本地账单后立即导入。
  Future<LocalBillImportReport> pickAndImport() async {
    final file = await device.pickBillFile();
    if (file == null) return const LocalBillImportReport(cancelled: true);
    final result = await importer.importLocalFiles([file]);
    return _reportOf(result);
  }

  LocalBillImportReport _reportOf(BillLocalImportResult result) =>
      LocalBillImportReport(
        received: result.received,
        imported: result.imported,
        duplicates: result.duplicates,
        skipped: result.skipped,
        needsPassword: result.needsPassword,
        failed: result.failed,
        newTxns: result.newTxns,
        merged: result.merged,
      );
}
