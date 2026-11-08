import '../../core/mail_account.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/registry.dart' as parser;
import '../../domain/rules/mail_bill.dart';
import '../../ports/bill_inbox.dart';
import '../../ports/bill_unpacker.dart';
import '../../ports/mailbox.dart';
import '../session/ledger_session.dart';
import 'import_bill.dart';

enum BillParseStatus { parsed, needsPassword, failed }

final class BillParseResult {
  const BillParseResult({
    required this.bill,
    required this.status,
    this.message,
  });

  final InboxBill? bill;
  final BillParseStatus status;
  final String? message;

  int get newTxns => bill?.newTxns ?? 0;

  int get merged => bill?.merged ?? 0;
}

/// 「获取账单」只负责把邮件附件收进本机收件箱，不解析；
/// 解析由用户逐份填解压码触发，已经解析过的文件保留、下次不再重复获取。
final class BillFetchReport {
  const BillFetchReport({
    required this.bills,
    required this.fetched,
    required this.existing,
    required this.skipped,
    required this.mailboxCount,
    required this.messageCount,
    this.folders = const [],
  });

  final List<InboxBill> bills;
  final int fetched;
  final int existing;
  final int skipped;
  final int mailboxCount;
  final int messageCount;
  final List<MailboxFolderScan> folders;

  bool get isEmpty => bills.isEmpty;
}

/// 把「邮箱里的账单附件」接到现有的 CSV 导入链路上。
/// 不新增写入口：所有写入仍然经过 ImportBillUseCase → LedgerSession。
final class ImportFromMailboxUseCase {
  ImportFromMailboxUseCase({
    required this.mailbox,
    required this.unpacker,
    required this.inbox,
    required this.session,
    required this.decode,
  });

  final MailboxSource mailbox;
  final BillUnpacker unpacker;
  final BillInbox inbox;
  final LedgerSession session;
  final String Function(List<int> bytes) decode;

  Future<void> verify(MailboxAccount account) => mailbox.verify(account);

  Future<List<InboxBill>> listBills() => inbox.list();

  Future<BillFetchReport> fetchBills({
    required MailboxAccount account,
    required int rangeDays,
  }) async {
    final now = session.now;
    final scan = await mailbox.fetchBillAttachments(
      account: account,
      since: now.subtract(Duration(days: rangeDays)),
    );

    final seen = <String>{};
    var fetched = 0;
    var existing = 0;
    var skipped = 0;

    for (final attachment in scan.attachments) {
      final key = '${attachment.messageId}/${attachment.fileName}';
      if (!seen.add(key)) continue;

      final source = billSourceOfAttachment(
        attachment.fileName,
        subject: attachment.subject,
      );
      if (source == null) {
        skipped++;
        continue;
      }

      final already = await inbox.contains(
        messageId: attachment.messageId,
        fileName: attachment.fileName,
      );
      await inbox.save(attachment: attachment, source: source, fetchedAt: now);
      if (already) {
        existing++;
      } else {
        fetched++;
      }
    }

    return BillFetchReport(
      bills: await inbox.list(),
      fetched: fetched,
      existing: existing,
      skipped: skipped,
      mailboxCount: scan.mailboxCount,
      messageCount: scan.messageCount,
      folders: scan.folders,
    );
  }

  Future<BillParseResult> parseBill(String billId, {String? password}) async {
    final bill = await inbox.find(billId);
    if (bill == null) {
      return const BillParseResult(
        bill: null,
        status: BillParseStatus.failed,
        message: '找不到这份账单，请重新获取',
      );
    }
    if (bill.state == BillInboxState.parsed) {
      return BillParseResult(bill: bill, status: BillParseStatus.parsed);
    }

    final bytes = await inbox.read(billId);
    if (bytes == null || bytes.isEmpty) {
      final missing = await _saveState(
        bill.copyWith(state: BillInboxState.failed, message: '账单文件已丢失，请重新获取'),
      );
      return BillParseResult(
        bill: missing,
        status: BillParseStatus.failed,
        message: missing.message,
      );
    }

    List<UnpackedBill> unpacked;
    try {
      unpacked = await unpacker.unpack(
        bytes,
        fileName: bill.fileName,
        password: password,
      );
    } on UnpackFailure catch (error) {
      final needsPassword =
          error.kind == UnpackFailureKind.passwordRequired ||
          error.kind == UnpackFailureKind.wrongPassword;
      final updated = await _saveState(
        bill.copyWith(
          state: needsPassword ? BillInboxState.pending : BillInboxState.failed,
          message: error.message,
        ),
      );
      return BillParseResult(
        bill: updated,
        status: needsPassword
            ? BillParseStatus.needsPassword
            : BillParseStatus.failed,
        message: error.message,
      );
    } catch (error) {
      final updated = await _saveState(
        bill.copyWith(state: BillInboxState.failed, message: '解压失败：$error'),
      );
      return BillParseResult(
        bill: updated,
        status: BillParseStatus.failed,
        message: updated.message,
      );
    }

    if (unpacked.isEmpty) {
      final updated = await _saveState(
        bill.copyWith(state: BillInboxState.failed, message: '压缩包里没有可解析的账单'),
      );
      return BillParseResult(
        bill: updated,
        status: BillParseStatus.failed,
        message: updated.message,
      );
    }

    final firstRun = session.view.txns.isEmpty;
    var newTxns = 0;
    var merged = 0;
    var issues = 0;
    String? failure;

    for (final file in unpacked) {
      try {
        final period =
            billPeriodOfFileName(bill.fileName) ??
            billPeriodOfFileName(file.fileName) ??
            _derivePeriod(file.bytes, bill.source, session.now);
        final report =
            await ImportBillUseCase(
              session: session,
              decode: decode,
              firstRun: firstRun,
            )(
              bytes: file.bytes,
              source: bill.source,
              rangeStart: period.start,
              rangeEnd: period.end,
              fileName: file.fileName,
            );
        newTxns += report.newTxns;
        merged += report.merged;
        issues += report.issues;
        if (report.rejected) {
          failure ??= '整批被拒：${report.rejectionReason ?? '超过坏行阈值'}';
        }
      } catch (error) {
        failure ??= '导入失败：$error';
      }
    }

    if (failure != null) {
      final updated = await _saveState(
        bill.copyWith(
          state: BillInboxState.failed,
          newTxns: newTxns,
          merged: merged,
          message: failure,
        ),
      );
      return BillParseResult(
        bill: updated,
        status: BillParseStatus.failed,
        message: failure,
      );
    }

    final updated = await _saveState(
      bill.copyWith(
        state: BillInboxState.parsed,
        newTxns: newTxns,
        merged: merged,
        message: issues == 0 ? null : '$issues 行未导入',
        clearMessage: issues == 0,
      ),
    );
    return BillParseResult(
      bill: updated,
      status: BillParseStatus.parsed,
      message: updated.message,
    );
  }

  Future<InboxBill> _saveState(InboxBill bill) async {
    await inbox.update(bill);
    return bill;
  }

  BillPeriod _derivePeriod(List<int> bytes, BillSource source, DateTime now) {
    try {
      final parsed = parser.parseBill(source, decode(bytes));
      if (parsed.drafts.isEmpty) return BillPeriod(now, now);
      var start = parsed.drafts.first.occurredAt;
      var end = start;
      for (final draft in parsed.drafts.skip(1)) {
        if (draft.occurredAt.isBefore(start)) start = draft.occurredAt;
        if (draft.occurredAt.isAfter(end)) end = draft.occurredAt;
      }
      return BillPeriod(
        DateTime(start.year, start.month, start.day),
        DateTime(end.year, end.month, end.day),
      );
    } on FormatException {
      return BillPeriod(now, now);
    } on ParseFormatException {
      return BillPeriod(now, now);
    }
  }
}
