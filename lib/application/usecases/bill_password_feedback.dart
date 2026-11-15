import '../../domain/model/bill_password.dart';
import '../../ports/bill_password_notifier.dart';
import 'import_from_mailbox.dart';

/// 识别到新解压码后给用户一条看得懂的结果通知：
/// 识别到哪几个码、自动导入了哪个压缩包、匹配了导入历史里的哪份账单。
final class BillPasswordFeedback {
  const BillPasswordFeedback({required this.notifier});

  final BillPasswordNotifier notifier;

  Future<bool> notify({
    required BillPasswordPlatform platform,
    required List<String> codes,
    BillAutoUnpackReport? unpack,
    BillArchiveRecoveryReport? matched,
    bool autoUnpack = true,
  }) {
    if (codes.isEmpty) return Future.value(false);

    final imported = unpack?.imported ?? const <BillAutoUnpackItem>[];
    final files = matched?.files ?? const <String>[];
    final lines = <String>['解压码：${codes.join('、')}'];

    if (imported.isNotEmpty) {
      lines.add('已自动导入：');
      for (final item in imported) {
        final detail = item.merged > 0
            ? '新增 ${item.newTxns} 笔，合并 ${item.merged} 笔'
            : '新增 ${item.newTxns} 笔';
        lines.add('· ${item.fileName}（$detail）');
      }
    }
    if (files.isNotEmpty) {
      lines.add('已匹配导入历史：');
      for (final file in files) {
        lines.add('· $file');
      }
    }
    if (imported.isEmpty && files.isEmpty) {
      final label = billPasswordPlatformLabel(platform);
      lines.add(
        autoUnpack ? '已记入$label解压码桶；暂无可导入或匹配的压缩包' : '自动解压已关闭，码已记入$label解压码桶',
      );
    }

    final title = codes.length == 1 ? '识别到 1 个解压码' : '识别到 ${codes.length} 个解压码';
    return notifier.notify(title: title, body: lines.join('\n'));
  }
}
