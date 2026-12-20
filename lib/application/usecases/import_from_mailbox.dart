import 'package:crypto/crypto.dart';

import '../../core/mail_account.dart';
import '../../domain/model/bill_archive.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/registry.dart' as parser;
import '../../domain/rules/mail_bill.dart';
import '../../ports/bill_inbox.dart';
import '../../ports/bill_unpacker.dart';
import '../../ports/device_bridge.dart';
import '../../ports/mailbox.dart';
import '../session/ledger_session.dart';
import '../views/import_report.dart';
import 'bill_archive.dart';
import 'bill_passwords.dart';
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

  int get pending => bill?.pending ?? 0;
}

/// 自动解压成功的一份账单，通知里用它说清楚导入了哪个包。
final class BillAutoUnpackItem {
  const BillAutoUnpackItem({
    required this.fileName,
    required this.newTxns,
    required this.merged,
  });

  final String fileName;
  final int newTxns;
  final int merged;
}

/// 识别到解压码后，在对应应用桶里自动试解的结果。
final class BillAutoUnpackReport {
  const BillAutoUnpackReport({
    this.attempted = 0,
    this.parsed = 0,
    this.failed = 0,
    this.newTxns = 0,
    this.merged = 0,
    this.imported = const [],
  });

  /// 尝试过的待解析压缩包数。
  final int attempted;
  final int parsed;
  final int failed;
  final int newTxns;
  final int merged;

  /// 成功导入的压缩包与每包的流水数。
  final List<BillAutoUnpackItem> imported;
}

/// 新码回头匹配旧归档的结果。
final class BillArchiveRecoveryReport {
  const BillArchiveRecoveryReport({this.files = const []});

  final List<String> files;

  int get recovered => files.length;
}

/// 「获取账单」把邮件附件收进本机收件箱并直接试解：CSV / PDF 不需要密码，
/// 压缩包按密码桶逐个试码；失败留在待处理列表，由用户手动识别后再试。
/// 已经解析过的文件保留、下次不再重复获取。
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

/// 本地文件直接导入的结果。`handledIds` 只包含已经落入账单收件箱、
/// 或确认不是账单的文件；原生分享队列据此删除副本。
final class BillLocalImportResult {
  const BillLocalImportResult({
    this.received = 0,
    this.imported = 0,
    this.duplicates = 0,
    this.skipped = 0,
    this.needsPassword = 0,
    this.failed = 0,
    this.newTxns = 0,
    this.merged = 0,
    this.handledIds = const {},
  });

  final int received;
  final int imported;
  final int duplicates;
  final int skipped;
  final int needsPassword;
  final int failed;
  final int newTxns;
  final int merged;
  final Set<String> handledIds;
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
    this.passwords,
    this.archive,
  });

  final MailboxSource mailbox;
  final BillUnpacker unpacker;
  final BillInbox inbox;
  final LedgerSession session;
  final String Function(List<int> bytes) decode;

  /// 自动试解的密码本；不传时退回「必须手填」的老行为。
  final BillPasswords? passwords;

  /// 解析成功后的导入历史；不传时只解析，不留档。
  final BillArchive? archive;

  Future<void> verify(MailboxAccount account) => mailbox.verify(account);

  Future<List<InboxBill>> listBills() => inbox.list();

  /// 逐个导入时先关掉「整天无流水」缺口，等整轮导入结束再按完整结果算。
  var _importDepth = 0;

  Future<T> _duringImport<T>(Future<T> Function() body) async {
    final root = _importDepth++ == 0;
    try {
      if (root) await session.setHistoryImportInProgress(true);
      return await body();
    } finally {
      _importDepth--;
      if (root) await session.setHistoryImportInProgress(false);
    }
  }

  Future<BillFetchReport> fetchBills({
    required MailboxAccount account,
    required int rangeDays,
  }) =>
      _duringImport(() => _fetchBills(account: account, rangeDays: rangeDays));

  Future<BillFetchReport> _fetchBills({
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
    final fresh = <InboxBill>[];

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
      final bill = await inbox.save(
        attachment: attachment,
        source: source,
        fetchedAt: now,
      );
      if (already) {
        existing++;
      } else {
        fetched++;
        fresh.add(bill);
      }
    }

    // 新到的账单直接试解：CSV / PDF 不需要密码，压缩包按密码桶逐个试码。
    // 失败留在待处理列表，等用户手动识别新码后再试。
    for (final bill in fresh) {
      if (bill.state != BillInboxState.pending) continue;
      try {
        await parseBill(bill.id);
      } catch (_) {
        // 自动试解失败不影响已经收取的账单，仍可在列表里手动处理。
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

  /// 文件管理器选择和系统分享共用这一入口，保证本地文件与邮件附件
  /// 使用同一套来源识别、去重、密码试解和归档逻辑。
  Future<BillLocalImportResult> importLocalFiles(
    Iterable<LocalBillFile> files,
  ) => _duringImport(() => _importLocalFiles(files));

  Future<BillLocalImportResult> _importLocalFiles(
    Iterable<LocalBillFile> files,
  ) async {
    final received = files.toList(growable: false);
    if (received.isEmpty) return const BillLocalImportResult();

    final knownHashes = {
      for (final bill in await inbox.list()) ?bill.contentHash,
    };
    var imported = 0;
    var duplicates = 0;
    var skipped = 0;
    var needsPassword = 0;
    var failed = 0;
    var newTxns = 0;
    var merged = 0;
    final handledIds = <String>{};

    for (final file in received) {
      final source = billSourceOfAttachment(
        file.fileName,
        subject: file.fileName,
      );
      if (source == null) {
        skipped++;
        handledIds.add(file.id);
        continue;
      }

      final digest = sha256.convert(file.bytes).toString();
      if (knownHashes.contains(digest)) {
        duplicates++;
        handledIds.add(file.id);
        continue;
      }

      late final InboxBill saved;
      try {
        saved = await inbox.save(
          attachment: MailAttachment(
            messageId: 'local:$digest',
            subject: file.fileName,
            receivedAt: file.receivedAt,
            fileName: file.fileName,
            bytes: file.bytes,
          ),
          source: source,
          fetchedAt: session.now,
        );
        handledIds.add(file.id);
        knownHashes.add(digest);
      } catch (_) {
        failed++;
        continue;
      }

      imported++;
      try {
        final result = await parseBill(saved.id);
        newTxns += result.newTxns;
        merged += result.merged;
        switch (result.status) {
          case BillParseStatus.parsed:
            break;
          case BillParseStatus.needsPassword:
            needsPassword++;
            break;
          case BillParseStatus.failed:
            failed++;
            break;
        }
      } catch (_) {
        // 文件已经收进账单列表，仍可让用户在里面手动重试。
        failed++;
      }
    }

    return BillLocalImportResult(
      received: received.length,
      imported: imported,
      duplicates: duplicates,
      skipped: skipped,
      needsPassword: needsPassword,
      failed: failed,
      newTxns: newTxns,
      merged: merged,
      handledIds: handledIds,
    );
  }

  Future<BillParseResult> parseBill(String billId, {String? password}) =>
      _duringImport(() => _parseBill(billId, password: password));

  Future<BillParseResult> _parseBill(String billId, {String? password}) async {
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

    final platform = parser.billPasswordPlatformOf(bill.source);
    final archiveKey = _archiveKeyOf(bill);
    // 先不给密码试一次：CSV / PDF 和未加密的包会直接成功，不会误把桶里的码
    // 绑到这单上。手填密码时只试这一个，避免拿无关的码反复试开。
    final candidates = <String?>[
      if (password != null) password else null,
      if (password == null)
        ...?passwords?.allCandidates(archiveKey: archiveKey),
    ];

    List<UnpackedBill>? unpacked;
    UnpackFailure? unpackFailure;
    Object? unpackError;
    String? usedPassword;
    for (final candidate in candidates) {
      try {
        unpacked = await unpacker.unpack(
          bytes,
          fileName: bill.fileName,
          password: candidate,
        );
        usedPassword = candidate;
        if (candidate != null && candidate.isNotEmpty) {
          // 试出来的码绑到这份包上，下次直接命中；手填的码也进桶。
          await passwords?.bind(archiveKey: archiveKey, code: candidate);
          await passwords?.remember(platform, [candidate]);
        }
        break;
      } on UnpackFailure catch (error) {
        unpackFailure = error;
        // 包本身坏了，换码也没用。
        if (error.kind == UnpackFailureKind.corrupt) break;
      } catch (error) {
        unpackError = error;
        break;
      }
    }

    if (unpacked == null) {
      final failure = unpackFailure;
      final needsPassword =
          failure?.kind == UnpackFailureKind.passwordRequired ||
          failure?.kind == UnpackFailureKind.wrongPassword;
      final message =
          failure?.message ??
          (unpackError != null ? '解压失败：$unpackError' : '解压失败');
      final updated = await _saveState(
        bill.copyWith(
          state: needsPassword ? BillInboxState.pending : BillInboxState.failed,
          message: message,
        ),
      );
      return BillParseResult(
        bill: updated,
        status: needsPassword
            ? BillParseStatus.needsPassword
            : BillParseStatus.failed,
        message: message,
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

    final firstRun = session.view.txnsOf().isEmpty;
    var newTxns = 0;
    var merged = 0;
    var pending = 0;
    var issues = 0;
    final newItems = <BillArchiveTxn>[];
    final mergedItems = <BillArchiveTxn>[];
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
        pending += report.pendingCount;
        issues += report.issues;
        newItems.addAll(report.freshRows.map(_archiveTxnOf));
        mergedItems.addAll(report.mergedRows.map(_archiveTxnOf));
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
          pending: pending,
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
        parsedAt: session.now,
        newTxns: newTxns,
        merged: merged,
        pending: pending,
        message: issues == 0 ? null : '$issues 行未导入',
        clearMessage: issues == 0,
      ),
    );
    await _archiveParsed(
      updated,
      password: usedPassword,
      newItems: newItems,
      mergedItems: mergedItems,
    );
    return BillParseResult(
      bill: updated,
      status: BillParseStatus.parsed,
      message: updated.message,
    );
  }

  /// 识别到新解压码后，直接试解还没解析的压缩包。
  /// 不分平台：码可能和账单来源对不上（例如小荷包的码在支付宝页面识别），
  /// 所以所有未解析、扩展名是 zip 的账单都试一遍；成功时 [parseBill] 会顺手绑定码。
  Future<BillAutoUnpackReport> unpackPending({
    required Iterable<String> codes,
  }) => _duringImport(() => _unpackPending(codes: codes));

  Future<BillAutoUnpackReport> _unpackPending({
    required Iterable<String> codes,
  }) async {
    final usable = [
      for (final code in codes)
        if (code.trim().isNotEmpty) code.trim(),
    ];
    if (usable.isEmpty) return const BillAutoUnpackReport();

    var attempted = 0;
    var parsed = 0;
    var failed = 0;
    var newTxns = 0;
    var merged = 0;
    final imported = <BillAutoUnpackItem>[];

    for (final bill in await inbox.list()) {
      if (bill.state == BillInboxState.parsed) continue;
      if (!bill.fileName.toLowerCase().endsWith('.zip')) continue;

      attempted++;
      var done = false;
      for (final code in usable) {
        final result = await parseBill(bill.id, password: code);
        if (result.status == BillParseStatus.parsed) {
          parsed++;
          newTxns += result.newTxns;
          merged += result.merged;
          imported.add(
            BillAutoUnpackItem(
              fileName: bill.fileName,
              newTxns: result.newTxns,
              merged: result.merged,
            ),
          );
          done = true;
          break;
        }
        if (result.status == BillParseStatus.failed) {
          failed++;
          done = true;
          break;
        }
      }
      if (!done) failed++;
    }

    return BillAutoUnpackReport(
      attempted: attempted,
      parsed: parsed,
      failed: failed,
      newTxns: newTxns,
      merged: merged,
      imported: List.unmodifiable(imported),
    );
  }

  /// 旧版本解析过的账单没有归档记录：启动时补一次。
  /// 密码优先取绑定，其次拿该平台桶里的码实际试开；都失败时按「未记录」归档。
  Future<int> backfillArchive() async {
    final archive = this.archive;
    if (archive == null) return 0;
    final known = {for (final entry in archive.entries) entry.id};
    var added = 0;
    for (final bill in await inbox.list()) {
      if (bill.state != BillInboxState.parsed) continue;
      if (known.contains(bill.id)) continue;
      known.add(bill.id);
      final password = await _recoverPassword(bill);
      await _archiveParsed(bill, password: password, parsedAt: bill.fetchedAt);
      added++;
    }
    return added;
  }

  /// 用新识别到的码回头匹配已解析、但当时没记下密码的归档。
  /// 不限平台：码和账单来源可能对不上，所有没记码的 zip 都试。
  Future<BillArchiveRecoveryReport> recoverArchivedPasswords({
    required Iterable<String> codes,
  }) async {
    final archive = this.archive;
    if (archive == null) return const BillArchiveRecoveryReport();
    final usable = [
      for (final code in codes)
        if (code.trim().isNotEmpty) code.trim(),
    ];
    if (usable.isEmpty) return const BillArchiveRecoveryReport();

    final recoveredFiles = <String>[];
    for (final entry in archive.entries) {
      // 已有码的记录不再重复解压；只有当时没记下密码的才值得试。
      if (entry.password != null) continue;
      if (!entry.fileName.toLowerCase().endsWith('.zip')) continue;
      final bill = await inbox.find(entry.id);
      final bytes = bill == null ? null : await inbox.read(entry.id);
      if (bytes == null || bytes.isEmpty) continue;

      for (final code in usable) {
        try {
          await unpacker.unpack(
            bytes,
            fileName: entry.fileName,
            password: code,
          );
          await archive.setPassword(entry.id, code);
          if (bill != null) {
            await passwords?.bind(archiveKey: _archiveKeyOf(bill), code: code);
          }
          recoveredFiles.add(entry.fileName);
          break;
        } on UnpackFailure {
          // 换下一个码；包本身坏了会一直失败，保持「未记录」。
        } catch (_) {
          break;
        }
      }
    }
    return BillArchiveRecoveryReport(files: List.unmodifiable(recoveredFiles));
  }

  /// 启动时用密码本里已有的码补匹配一次旧归档。
  Future<BillArchiveRecoveryReport> recoverAllArchivedPasswords() =>
      recoverArchivedPasswords(codes: passwords?.allCandidates() ?? const []);

  Future<String?> _recoverPassword(InboxBill bill) async {
    final passwords = this.passwords;
    if (passwords == null) return null;
    final archiveKey = _archiveKeyOf(bill);
    final bound = passwords.book.boundCode(archiveKey);
    if (bound != null && bound.isNotEmpty) return bound;
    // 非压缩包不会用到密码；zip 才值得拿桶里的码逐个试开。
    if (!bill.fileName.toLowerCase().endsWith('.zip')) return null;
    final bytes = await inbox.read(bill.id);
    if (bytes == null || bytes.isEmpty) return null;
    for (final code in passwords.allCandidates()) {
      try {
        await unpacker.unpack(bytes, fileName: bill.fileName, password: code);
        await passwords.bind(archiveKey: archiveKey, code: code);
        return code;
      } on UnpackFailure {
        // 换下一个码；包本身坏了会一直失败，最终按未记录归档。
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// 归档只是解析结果的历史索引，写失败不回滚已完成的导入。
  Future<void> _archiveParsed(
    InboxBill bill, {
    String? password,
    DateTime? parsedAt,
    List<BillArchiveTxn> newItems = const [],
    List<BillArchiveTxn> mergedItems = const [],
  }) async {
    final archive = this.archive;
    if (archive == null) return;
    try {
      await archive.add(
        BillArchiveEntry(
          id: bill.id,
          fileName: bill.fileName,
          source: bill.source,
          password: password == null || password.isEmpty ? null : password,
          parsedAt: parsedAt ?? session.now,
          newTxns: bill.newTxns,
          merged: bill.merged,
          newItems: newItems,
          mergedItems: mergedItems,
        ),
      );
    } catch (_) {
      // 归档落盘失败不影响账本；下次解析成功会再写一次。
    }
  }

  /// 绑定键：平台 + 文件名 + 体积。包被重新导出（体积变了）就不会误用旧码。
  String _archiveKeyOf(InboxBill bill) =>
      '${bill.source.name}:${bill.fileName}:${bill.sizeBytes}';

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

BillArchiveTxn _archiveTxnOf(ImportReportRow row) {
  final draft = row.draft;
  return BillArchiveTxn(
    occurredAt: draft.occurredAt,
    amountCents: draft.amountCents,
    direction: draft.direction,
    counterparty: draft.counterparty,
    description: draft.description,
    txnId: row.txnId,
    keptSources: row.keptSources,
    keptTitle: row.keptTitle,
  );
}
