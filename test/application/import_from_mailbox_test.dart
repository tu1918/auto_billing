import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/bill_archive.dart';
import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/infra/mail/memory_bill_inbox.dart';
import 'package:flowledger/infra/mail/zip_bill_unpacker.dart';
import 'package:flowledger/infra/store/file_bill_archive_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ports/bill_inbox.dart';
import 'package:flowledger/ports/bill_password_store.dart';
import 'package:flowledger/ports/device_bridge.dart';
import 'package:flowledger/ports/mailbox.dart';

final t0 = DateTime(2026, 11, 5, 12);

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

final class FakeMailbox implements MailboxSource {
  FakeMailbox(this.attachments, {this.verifyError});

  final List<MailAttachment> attachments;
  final MailFailure? verifyError;
  int fetchCount = 0;

  @override
  Future<void> verify(MailboxAccount account) async {
    final error = verifyError;
    if (error != null) throw error;
  }

  @override
  Future<MailboxScan> fetchBillAttachments({
    required MailboxAccount account,
    required DateTime since,
  }) async {
    fetchCount++;
    return MailboxScan(
      attachments: attachments,
      mailboxCount: 1,
      messageCount: attachments.length,
    );
  }
}

MailboxAccount account() => const MailboxAccount(
  providerId: 'qq',
  host: 'imap.qq.com',
  username: 'me@qq.com',
  password: 'secret',
);

LedgerSession newSession() => LedgerSession(
  store: MemoryStore(),
  clock: FixedClock(),
  idGen: SeqIdGen(),
  deviceId: 'dev',
);

ImportFromMailboxUseCase useCaseFor(
  FakeMailbox mailbox,
  LedgerSession session,
  MemoryBillInbox inbox,
) => ImportFromMailboxUseCase(
  mailbox: mailbox,
  unpacker: const ZipBillUnpacker(),
  inbox: inbox,
  session: session,
  decode: decodeCsvBytes,
);

MailAttachment wechatCsv() => MailAttachment(
  messageId: 'm1',
  subject: '微信支付账单',
  receivedAt: t0,
  fileName: '微信支付账单(20261001-20261031).csv',
  bytes: File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
);

MailAttachment wechatZip() => MailAttachment(
  messageId: 'm2',
  subject: '微信支付账单',
  receivedAt: t0,
  fileName: '微信支付账单(20261001-20261031).zip',
  bytes: File('test/fixtures/bill_encrypted.zip').readAsBytesSync(),
);

void main() {
  test('本地分享账单直接进入同一收件箱并解析，重复内容不会重复收取', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = useCaseFor(FakeMailbox(const []), session, inbox);
    final bytes = File('test/fixtures/wechat_sample.csv').readAsBytesSync();

    final first = await useCase.importLocalFiles([
      LocalBillFile(
        id: 'share-1',
        fileName: '微信支付账单(20261001-20261031).csv',
        receivedAt: t0,
        bytes: Uint8List.fromList(bytes),
      ),
    ]);

    expect(first.received, 1);
    expect(first.imported, 1);
    expect(first.failed, 0);
    expect(first.handledIds, {'share-1'});
    expect(session.view.txnsOf(), isNotEmpty);
    final bills = await inbox.list();
    expect(bills, hasLength(1));
    expect(bills.single.state, BillInboxState.parsed);
    final txnCount = session.view.txnsOf().length;

    final repeated = await useCase.importLocalFiles([
      LocalBillFile(
        id: 'share-2',
        fileName: '改过名字的微信账单.csv',
        receivedAt: t0,
        bytes: Uint8List.fromList(bytes),
      ),
    ]);

    expect(repeated.duplicates, 1);
    expect(repeated.handledIds, {'share-2'});
    expect(session.view.txnsOf(), hasLength(txnCount));
    expect(await inbox.list(), hasLength(1));
  });

  test('非账单文件确认处理但不会进入收件箱', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = useCaseFor(FakeMailbox(const []), session, inbox);

    final result = await useCase.importLocalFiles([
      LocalBillFile(
        id: 'share-3',
        fileName: '购物清单.csv',
        receivedAt: t0,
        bytes: Uint8List.fromList('商品,数量'.codeUnits),
      ),
    ]);

    expect(result.skipped, 1);
    expect(result.handledIds, {'share-3'});
    expect(await inbox.list(), isEmpty);
  });

  test('获取账单会直接导入新文件，再次获取不重复收取', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = useCaseFor(FakeMailbox([wechatCsv()]), session, inbox);

    final first = await useCase.fetchBills(account: account(), rangeDays: 90);
    expect(first.fetched, 1);
    expect(first.existing, 0);
    expect(first.bills.single.state, BillInboxState.parsed);
    final imported = session.view.txnsOf().length;
    expect(imported, greaterThan(0));

    final second = await useCase.fetchBills(account: account(), rangeDays: 90);
    expect(second.fetched, 0);
    expect(second.existing, 1);
    expect(second.bills, hasLength(1));
    expect(session.view.txnsOf(), hasLength(imported));
  });

  test('普通 CSV 不用密码桶里的码，归档也不带密码', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
      initial: BillPasswordBook.empty().withCodes(BillPasswordPlatform.wechat, [
        '123456',
      ], at: t0),
    );
    final useCase = ImportFromMailboxUseCase(
      mailbox: FakeMailbox([wechatCsv()]),
      unpacker: const ZipBillUnpacker(),
      inbox: inbox,
      session: session,
      decode: decodeCsvBytes,
      passwords: passwords,
      archive: archive,
    );

    final report = await useCase.fetchBills(account: account(), rangeDays: 1);
    final bill = report.bills.single;

    expect(bill.state, BillInboxState.parsed);
    expect(
      passwords.book.boundCode(
        '${bill.source.name}:${bill.fileName}:${bill.sizeBytes}',
      ),
      isNull,
    );
    expect(archive.entries.single.password, isNull);
  });

  test('新到的压缩包先用密码桶里的码试解，成功即导入', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = ImportFromMailboxUseCase(
      mailbox: FakeMailbox([wechatZip()]),
      unpacker: const ZipBillUnpacker(),
      inbox: inbox,
      session: session,
      decode: decodeCsvBytes,
      passwords: BillPasswords(
        store: MemoryBillPasswordStore(),
        clock: FixedClock(),
        initial: BillPasswordBook.empty().withCodes(
          BillPasswordPlatform.wechat,
          ['123456'],
          at: t0,
        ),
      ),
    );

    final report = await useCase.fetchBills(account: account(), rangeDays: 1);

    expect(report.fetched, 1);
    expect(report.bills.single.state, BillInboxState.parsed);
    expect(session.view.txnsOf(), hasLength(1));
  });

  test('密码桶里没有能解开的码时，压缩包留在待解析', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = ImportFromMailboxUseCase(
      mailbox: FakeMailbox([wechatZip()]),
      unpacker: const ZipBillUnpacker(),
      inbox: inbox,
      session: session,
      decode: decodeCsvBytes,
      passwords: BillPasswords(
        store: MemoryBillPasswordStore(),
        clock: FixedClock(),
        initial: BillPasswordBook.empty().withCodes(
          BillPasswordPlatform.wechat,
          ['111111'],
          at: t0,
        ),
      ),
    );

    final report = await useCase.fetchBills(account: account(), rangeDays: 1);

    expect(report.bills.single.state, BillInboxState.pending);
    expect(session.view.txnsOf(), isEmpty);
  });

  test('填一份解压码只解析那一份，解析过的文件保留', () async {
    final zip = File('test/fixtures/bill_encrypted.zip').readAsBytesSync();
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = useCaseFor(
      FakeMailbox([
        MailAttachment(
          messageId: 'm2',
          subject: '微信支付账单',
          receivedAt: t0,
          fileName: '微信支付账单(20261001-20261031).zip',
          bytes: zip,
        ),
      ]),
      session,
      inbox,
    );

    final fetched = await useCase.fetchBills(account: account(), rangeDays: 90);
    final bill = fetched.bills.single;
    expect(bill.state, BillInboxState.pending);

    final missing = await useCase.parseBill(bill.id);
    expect(missing.status, BillParseStatus.needsPassword);
    expect(missing.bill?.state, BillInboxState.pending);
    expect(session.view.txnsOf(), isEmpty);

    final wrong = await useCase.parseBill(bill.id, password: '000000');
    expect(wrong.status, BillParseStatus.needsPassword);
    expect(session.view.txnsOf(), isEmpty);

    final ok = await useCase.parseBill(bill.id, password: '123456');
    expect(ok.status, BillParseStatus.parsed);
    expect(ok.newTxns, 1);
    expect(ok.bill?.state, BillInboxState.parsed);
    expect(session.view.txnsOf(), hasLength(1));

    // 已解析的文件保留在收件箱里，重复解析不会重复写入。
    final again = await useCase.parseBill(bill.id, password: '123456');
    expect(again.status, BillParseStatus.parsed);
    expect(session.view.txnsOf(), hasLength(1));

    final refetched = await useCase.fetchBills(
      account: account(),
      rangeDays: 90,
    );
    expect(refetched.fetched, 0);
    expect(refetched.existing, 1);
    expect(refetched.bills.single.state, BillInboxState.parsed);
  });

  test('非账单附件跳过，不影响同批其他账单', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final mailbox = FakeMailbox([
      MailAttachment(
        messageId: 'm3',
        subject: '微信支付账单',
        receivedAt: t0,
        fileName: 'logo.png',
        bytes: const [1, 2, 3],
      ),
      wechatCsv(),
    ]);

    final report = await useCaseFor(
      mailbox,
      session,
      inbox,
    ).fetchBills(account: account(), rangeDays: 90);

    expect(report.skipped, 1);
    expect(report.bills, hasLength(1));
    expect(report.bills.single.sourceLabel, '微信');
    expect(session.view.txnsOf(), isNotEmpty);
  });

  test('登录失败按 MailFailure 返回给界面', () async {
    final session = newSession();
    final mailbox = FakeMailbox(
      const [],
      verifyError: const MailFailure(
        MailFailureKind.authentication,
        '邮箱登录失败：请确认邮箱地址与授权码',
      ),
    );

    await expectLater(
      useCaseFor(mailbox, session, MemoryBillInbox()).verify(account()),
      throwsA(isA<MailFailure>()),
    );
  });
}
