import '../../core/mail_account.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/registry.dart';
import '../../domain/rules/mail_bill.dart';
import '../../ports/bill_unpacker.dart';
import '../../ports/mailbox.dart';
import '../session/ledger_session.dart';
import '../views/import_report.dart';
import 'import_bill.dart';

enum MailImportStatus { imported, needsPassword, unsupported, failed }

final class MailImportItem {
  const MailImportItem({
    required this.fileName,
    required this.subject,
    required this.receivedAt,
    required this.source,
    required this.status,
    this.report,
    this.message,
  });

  final String fileName;
  final String subject;
  final DateTime receivedAt;
  final BillSource? source;
  final MailImportStatus status;
  final ImportReport? report;
  final String? message;

  int get newTxns => report?.newTxns ?? 0;

  int get merged => report?.merged ?? 0;

  bool get rejected => report?.rejected ?? false;

  String get sourceLabel => switch (source) {
        BillSource.wechatCsv => '微信',
        BillSource.alipayCsv => '支付宝',
        BillSource.pouchCsv => '小荷包',
        null => '未知来源',
      };

  bool get isWechat => source == BillSource.wechatCsv;

  bool get isPouch => source == BillSource.pouchCsv;
}

final class MailImportReport {
  const MailImportReport({
    required this.items,
    required this.mailboxCount,
    required this.messageCount,
    this.folders = const [],
  });

  final List<MailImportItem> items;

  /// 这次扫描过的邮件文件夹数与候选邮件数，用来解释「为什么没找到」。
  final int mailboxCount;
  final int messageCount;
  final List<MailboxFolderScan> folders;

  int get newTxns => items.fold(0, (sum, item) => sum + item.newTxns);

  int get merged => items.fold(0, (sum, item) => sum + item.merged);

  int get needsPassword => items
      .where((item) => item.status == MailImportStatus.needsPassword)
      .length;

  int get failed => items
      .where((item) =>
          item.status == MailImportStatus.failed || item.rejected)
      .length;

  bool get isEmpty => items.isEmpty;
}

/// 把「邮箱里的账单附件」接到现有的 CSV 导入链路上。
/// 不新增写入口：所有写入仍然经过 ImportBillUseCase → LedgerSession。
final class ImportFromMailboxUseCase {
  ImportFromMailboxUseCase({
    required this.mailbox,
    required this.unpacker,
    required this.session,
    required this.decode,
  });

  final MailboxSource mailbox;
  final BillUnpacker unpacker;
  final LedgerSession session;
  final String Function(List<int> bytes) decode;

  Future<void> verify(MailboxAccount account) => mailbox.verify(account);

  Future<MailImportReport> call({
    required MailboxAccount account,
    required int rangeDays,
    String? wechatZipPassword,
    String? alipayZipPassword,
    String? pouchZipPassword,
  }) async {
    final now = session.now;
    final scan = await mailbox.fetchBillAttachments(
      account: account,
      since: now.subtract(Duration(days: rangeDays)),
    );

    final firstRun = session.view.txns.isEmpty;
    final seen = <String>{};
    final items = <MailImportItem>[];

    for (final attachment in scan.attachments) {
      final key = '${attachment.messageId}/${attachment.fileName}';
      if (!seen.add(key)) continue;

      final source =
          billSourceOfAttachment(attachment.fileName, subject: attachment.subject);
      if (source == null) {
        items.add(_item(
          attachment,
          source: null,
          status: MailImportStatus.unsupported,
          message: '不是微信、支付宝或小荷包的账单附件',
        ));
        continue;
      }

      final password = switch (source) {
        BillSource.wechatCsv => wechatZipPassword,
        BillSource.alipayCsv => alipayZipPassword,
        BillSource.pouchCsv => pouchZipPassword,
      };

      List<UnpackedBill> bills;
      try {
        bills = await unpacker.unpack(
          attachment.bytes,
          fileName: attachment.fileName,
          password: password,
        );
      } on UnpackFailure catch (error) {
        final needsPassword = error.kind == UnpackFailureKind.passwordRequired ||
            error.kind == UnpackFailureKind.wrongPassword;
        items.add(_item(
          attachment,
          source: source,
          status: needsPassword
              ? MailImportStatus.needsPassword
              : MailImportStatus.failed,
          message: error.message,
        ));
        continue;
      } catch (error) {
        items.add(_item(
          attachment,
          source: source,
          status: MailImportStatus.failed,
          message: '解压失败：$error',
        ));
        continue;
      }

      for (final bill in bills) {
        try {
          final period = billPeriodOfFileName(attachment.fileName) ??
              billPeriodOfFileName(bill.fileName) ??
              _derivePeriod(bill.bytes, source, now);
          final report = await ImportBillUseCase(
            session: session,
            decode: decode,
            firstRun: firstRun,
          )(
            bytes: bill.bytes,
            source: source,
            rangeStart: period.start,
            rangeEnd: period.end,
            fileName: bill.fileName,
          );
          items.add(_item(
            attachment,
            source: source,
            status: MailImportStatus.imported,
            report: report,
            message: bill.fileName,
          ));
        } catch (error) {
          items.add(_item(
            attachment,
            source: source,
            status: MailImportStatus.failed,
            message: '导入失败：$error',
          ));
        }
      }
    }

    items.sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    return MailImportReport(
      items: items,
      mailboxCount: scan.mailboxCount,
      messageCount: scan.messageCount,
      folders: scan.folders,
    );
  }

  MailImportItem _item(
    MailAttachment attachment, {
    required BillSource? source,
    required MailImportStatus status,
    ImportReport? report,
    String? message,
  }) =>
      MailImportItem(
        fileName: attachment.fileName,
        subject: attachment.subject,
        receivedAt: attachment.receivedAt,
        source: source,
        status: status,
        report: report,
        message: message,
      );

  BillPeriod _derivePeriod(List<int> bytes, BillSource source, DateTime now) {
    try {
      final parsed = parseBill(source, decode(bytes));
      if (parsed.drafts.isEmpty) return BillPeriod(now, now);
      var start = parsed.drafts.first.occurredAt;
      var end = start;
      for (final draft in parsed.drafts.skip(1)) {
        if (draft.occurredAt.isBefore(start)) start = draft.occurredAt;
        if (draft.occurredAt.isAfter(end)) end = draft.occurredAt;
      }
      return BillPeriod(DateTime(start.year, start.month, start.day),
          DateTime(end.year, end.month, end.day));
    } on FormatException {
      return BillPeriod(now, now);
    } on ParseFormatException {
      return BillPeriod(now, now);
    }
  }
}
