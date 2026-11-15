import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/bill_archive.dart';
import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/domain/model/bill_archive.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/infra/mail/memory_bill_inbox.dart';
import 'package:flowledger/infra/mail/zip_bill_unpacker.dart';
import 'package:flowledger/infra/store/file_bill_archive_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ports/bill_inbox.dart';
import 'package:flowledger/ports/bill_password_store.dart';
import 'package:flowledger/ports/bill_unpacker.dart';
import 'package:flowledger/ports/mailbox.dart';

final t0 = DateTime(2026, 11, 15, 21);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class MemoryBillPasswordStore implements BillPasswordStore {
  BillPasswordBook book = BillPasswordBook.empty();

  @override
  Future<BillPasswordBook> load() async => book;

  @override
  Future<void> save(BillPasswordBook next) async => book = next;
}

final class CountingUnpacker implements BillUnpacker {
  final List<String?> attempts = [];
  final ZipBillUnpacker _inner = const ZipBillUnpacker();

  @override
  Future<List<UnpackedBill>> unpack(
    List<int> bytes, {
    String? fileName,
    String? password,
  }) {
    attempts.add(password);
    return _inner.unpack(bytes, fileName: fileName, password: password);
  }
}

final class StubMailbox implements MailboxSource {
  @override
  Future<void> verify(MailboxAccount account) async {}

  @override
  Future<MailboxScan> fetchBillAttachments({
    required MailboxAccount account,
    required DateTime since,
  }) async =>
      const MailboxScan(attachments: [], mailboxCount: 0, messageCount: 0);
}

LedgerSession newSession() => LedgerSession(
  store: MemoryStore(),
  clock: FixedClock(),
  idGen: SeqIdGen(),
  deviceId: 'dev',
);

Future<InboxBill> saveBill(
  MemoryBillInbox inbox, {
  required List<int> bytes,
  required String fileName,
  BillSource source = BillSource.wechatCsv,
}) => inbox.save(
  attachment: MailAttachment(
    messageId: 'm1',
    subject: '微信支付账单',
    receivedAt: t0,
    fileName: fileName,
    bytes: bytes,
  ),
  source: source,
  fetchedAt: t0,
);

List<int> encryptedBill() =>
    File('test/fixtures/bill_encrypted.zip').readAsBytesSync();

ImportFromMailboxUseCase useCaseFor(
  LedgerSession session,
  MemoryBillInbox inbox,
  BillPasswords passwords, [
  BillArchive? archive,
]) => ImportFromMailboxUseCase(
  mailbox: StubMailbox(),
  unpacker: const ZipBillUnpacker(),
  inbox: inbox,
  session: session,
  decode: decodeCsvBytes,
  passwords: passwords,
  archive: archive,
);

void main() {
  test('新解压码直接解压对应应用的待解析 zip，绑定并归档', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final bill = await saveBill(
      inbox,
      bytes: encryptedBill(),
      fileName: '微信支付账单(20261001-20261031).zip',
    );

    final report = await useCaseFor(session, inbox, passwords, archive)
        .unpackPending(
          platform: BillPasswordPlatform.wechat,
          codes: ['000000', '123456'],
        );

    expect(report.attempted, 1);
    expect(report.parsed, 1);
    expect(report.failed, 0);
    expect(report.newTxns, 1);
    expect(session.view.txns, hasLength(1));
    expect((await inbox.find(bill.id))!.state, BillInboxState.parsed);
    expect(
      passwords.book.boundCode(
        'wechatCsv:微信支付账单(20261001-20261031).zip:${bill.sizeBytes}',
      ),
      '123456',
    );
    expect(archive.entries, hasLength(1));
    expect(archive.entries.single.fileName, bill.fileName);
    expect(archive.entries.single.password, '123456');
    expect(archive.entries.single.newTxns, 1);
  });

  test('只碰对应平台的包，别的应用桶不动', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final bill = await saveBill(
      inbox,
      bytes: encryptedBill(),
      fileName: '微信支付账单(20261001-20261031).zip',
    );

    final report = await useCaseFor(
      session,
      inbox,
      passwords,
      archive,
    ).unpackPending(platform: BillPasswordPlatform.alipay, codes: ['123456']);

    expect(report.attempted, 0);
    expect((await inbox.find(bill.id))!.state, BillInboxState.pending);
    expect(archive.entries, isEmpty);
  });

  test('非 zip 的账单不走自动解压', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final bill = await saveBill(
      inbox,
      bytes: const [1, 2, 3],
      fileName: '微信支付账单(20261001-20261031).csv',
    );

    final report = await useCaseFor(
      session,
      inbox,
      passwords,
      archive,
    ).unpackPending(platform: BillPasswordPlatform.wechat, codes: ['123456']);

    expect(report.attempted, 0);
    expect((await inbox.find(bill.id))!.state, BillInboxState.pending);
  });

  test('码都不对时保持待解析，不写归档', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final bill = await saveBill(
      inbox,
      bytes: encryptedBill(),
      fileName: '微信支付账单(20261001-20261031).zip',
    );

    final report = await useCaseFor(
      session,
      inbox,
      passwords,
      archive,
    ).unpackPending(platform: BillPasswordPlatform.wechat, codes: ['111111']);

    expect(report.attempted, 1);
    expect(report.parsed, 0);
    expect(report.failed, 1);
    expect((await inbox.find(bill.id))!.state, BillInboxState.pending);
    expect(archive.entries, isEmpty);
  });

  test('旧版本已解析账单一次性回填，能试出的密码一起带上', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final encrypted = await saveBill(
      inbox,
      bytes: encryptedBill(),
      fileName: '微信支付账单(20261001-20261031).zip',
    );
    final plain = await saveBill(
      inbox,
      bytes: const [1, 2, 3],
      fileName: '支付宝交易明细(20261001-20261031).csv',
      source: BillSource.alipayCsv,
    );
    await inbox.update(
      plain.copyWith(state: BillInboxState.parsed, newTxns: 2, merged: 1),
    );

    // 模拟旧版本：解析成功时还没有归档，也没有「码 → 包」绑定。
    await useCaseFor(
      session,
      inbox,
      BillPasswords(store: MemoryBillPasswordStore(), clock: FixedClock()),
    ).parseBill(encrypted.id, password: '123456');

    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
      initial: BillPasswordBook.empty().withCodes(BillPasswordPlatform.wechat, [
        '123456',
      ], at: t0),
    );
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final importer = useCaseFor(session, inbox, passwords, archive);

    expect(await archive.isInitialized, isFalse);
    expect(await importer.backfillArchive(), 2);

    final zipEntry = archive.entries.firstWhere(
      (item) => item.fileName.endsWith('.zip'),
    );
    expect(zipEntry.password, '123456');
    expect(zipEntry.newTxns, 1);
    final csvEntry = archive.entries.firstWhere(
      (item) => item.fileName.endsWith('.csv'),
    );
    expect(csvEntry.password, isNull);
    expect(csvEntry.newTxns, 2);
    expect(csvEntry.merged, 1);
    expect(
      passwords.book.boundCode(
        'wechatCsv:微信支付账单(20261001-20261031).zip:${encrypted.sizeBytes}',
      ),
      '123456',
    );

    // 已经回填过的账单不会再写一遍。
    expect(await importer.backfillArchive(), 0);

    await archive.markInitialized();
    expect(await archive.isInitialized, isTrue);

    final emptyArchive = BillArchive(store: MemoryBillArchiveStore());
    await emptyArchive.load();
    await emptyArchive.markInitialized();
    expect(await emptyArchive.isInitialized, isTrue);
  });

  test('新码能回头补上旧归档没记录的密码', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final bill = await saveBill(
      inbox,
      bytes: encryptedBill(),
      fileName: '支付宝交易明细(20261010-20261110).zip',
      source: BillSource.alipayCsv,
    );
    await inbox.update(bill.copyWith(state: BillInboxState.parsed, newTxns: 3));

    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    await archive.add(
      BillArchiveEntry(
        id: bill.id,
        fileName: bill.fileName,
        source: bill.source,
        parsedAt: t0,
        newTxns: 3,
      ),
    );
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
      initial: BillPasswordBook.empty().withCodes(BillPasswordPlatform.alipay, [
        '123456',
      ], at: t0),
    );
    final importer = useCaseFor(session, inbox, passwords, archive);

    final recovery = await importer.recoverArchivedPasswords(
      platform: BillPasswordPlatform.alipay,
      codes: ['000000', '123456'],
    );
    expect(recovery.recovered, 1);
    expect(recovery.files, ['支付宝交易明细(20261010-20261110).zip']);
    expect(archive.entries.single.password, '123456');
    expect(
      passwords.book.boundCode(
        'alipayCsv:支付宝交易明细(20261010-20261110).zip:${bill.sizeBytes}',
      ),
      '123456',
    );
    // 已经补过的记录不再重复试。
    final again = await importer.recoverArchivedPasswords(
      platform: BillPasswordPlatform.alipay,
      codes: ['123456'],
    );
    expect(again.recovered, 0);
    expect(again.files, isEmpty);
  });

  test('已经有码的归档不再拿新码重试', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final bill = await saveBill(
      inbox,
      bytes: encryptedBill(),
      fileName: '支付宝交易明细(20261010-20261110).zip',
      source: BillSource.alipayCsv,
    );
    await inbox.update(bill.copyWith(state: BillInboxState.parsed));

    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    await archive.add(
      BillArchiveEntry(
        id: bill.id,
        fileName: bill.fileName,
        source: bill.source,
        password: 'oldcode',
        parsedAt: t0,
      ),
    );

    final unpacker = CountingUnpacker();
    final importer = ImportFromMailboxUseCase(
      mailbox: StubMailbox(),
      unpacker: unpacker,
      inbox: inbox,
      session: session,
      decode: decodeCsvBytes,
      passwords: BillPasswords(
        store: MemoryBillPasswordStore(),
        clock: FixedClock(),
      ),
      archive: archive,
    );

    final recovery = await importer.recoverArchivedPasswords(
      platform: BillPasswordPlatform.alipay,
      codes: ['123456'],
    );
    expect(recovery.recovered, 0);
    expect(recovery.files, isEmpty);
    expect(unpacker.attempts, isEmpty);
    expect(archive.entries.single.password, 'oldcode');
  });
}
