import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/infra/mail/memory_bill_inbox.dart';
import 'package:flowledger/infra/mail/zip_bill_unpacker.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ports/bill_inbox.dart';
import 'package:flowledger/ports/bill_password_store.dart';
import 'package:flowledger/ports/bill_unpacker.dart';
import 'package:flowledger/ports/mailbox.dart';

final t0 = DateTime(2026, 11, 15, 9);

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

LedgerSession newSession() => LedgerSession(
  store: MemoryStore(),
  clock: FixedClock(),
  idGen: SeqIdGen(),
  deviceId: 'dev',
);

/// fixtures 里的加密包，解压码是 123456，里面有一笔流水。
List<int> encryptedBill() =>
    File('test/fixtures/bill_encrypted.zip').readAsBytesSync();

Future<InboxBill> inboxWithEncryptedBill(MemoryBillInbox inbox) => inbox.save(
  attachment: MailAttachment(
    messageId: 'm1',
    subject: '微信支付账单',
    receivedAt: t0,
    fileName: '微信支付账单(20261001-20261031).zip',
    bytes: encryptedBill(),
  ),
  source: BillSource.wechatCsv,
  fetchedAt: t0,
);

/// 记录每次尝试的密码，并按真实压缩包判定对错。
final class RecordingUnpacker implements BillUnpacker {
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

/// parseBill 不碰邮箱；给个空实现，避免为了让测试构造依赖而引入更多假对象。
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

ImportFromMailboxUseCase useCaseFor(
  LedgerSession session,
  MemoryBillInbox inbox,
  BillPasswords? passwords, {
  RecordingUnpacker? unpacker,
}) => ImportFromMailboxUseCase(
  mailbox: StubMailbox(),
  unpacker: unpacker ?? RecordingUnpacker(),
  inbox: inbox,
  session: session,
  decode: decodeCsvBytes,
  passwords: passwords,
);

void main() {
  test('桶里有正确的码时不填密码也能解析，并记下绑定', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final store = MemoryBillPasswordStore();
    final passwords = BillPasswords(
      store: store,
      clock: FixedClock(),
      initial: BillPasswordBook.empty().withCodes(BillPasswordPlatform.wechat, [
        '000000',
        '123456',
      ], at: t0),
    );

    final bill = await inboxWithEncryptedBill(inbox);
    final result = await useCaseFor(
      session,
      inbox,
      passwords,
    ).parseBill(bill.id);

    expect(result.status, BillParseStatus.parsed);
    expect(session.view.txnsOf(), hasLength(1));
    expect(
      passwords.book.boundCode(
        'wechatCsv:微信支付账单(20261001-20261031).zip:${bill.sizeBytes}',
      ),
      '123456',
    );
  });

  test('不区分平台：所有桶里的码都试，按记录时间从新到旧', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final bill = await inboxWithEncryptedBill(inbox);
    final unpacker = RecordingUnpacker();
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
      initial: BillPasswordBook.empty()
          .withCodes(BillPasswordPlatform.wechat, ['123456'], at: t0)
          .withCodes(BillPasswordPlatform.alipay, [
            '999999',
          ], at: t0.add(const Duration(minutes: 1))),
    );

    final result = await useCaseFor(
      session,
      inbox,
      passwords,
      unpacker: unpacker,
    ).parseBill(bill.id);

    expect(result.status, BillParseStatus.parsed);
    // 先不给密码试一次，再按记录时间从新到旧。
    expect(unpacker.attempts, [null, '999999', '123456']);
  });

  test('绑定过的码排在桶前面先试', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final bill = await inboxWithEncryptedBill(inbox);
    final unpacker = RecordingUnpacker();
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
      initial: BillPasswordBook.empty()
          .withCodes(BillPasswordPlatform.wechat, ['000000', '123456'], at: t0)
          .withBinding(
            'wechatCsv:微信支付账单(20261001-20261031).zip:${bill.sizeBytes}',
            '123456',
          ),
    );

    await useCaseFor(
      session,
      inbox,
      passwords,
      unpacker: unpacker,
    ).parseBill(bill.id);

    expect(unpacker.attempts, [null, '123456']);
  });

  test('桶里的码都不对时提示需要密码，且把所有候选都试过', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final bill = await inboxWithEncryptedBill(inbox);
    final unpacker = RecordingUnpacker();
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
      initial: BillPasswordBook.empty().withCodes(BillPasswordPlatform.wechat, [
        '111111',
      ], at: t0),
    );

    final result = await useCaseFor(
      session,
      inbox,
      passwords,
      unpacker: unpacker,
    ).parseBill(bill.id);

    expect(result.status, BillParseStatus.needsPassword);
    expect(unpacker.attempts, [null, '111111']);
    expect(session.view.txnsOf(), isEmpty);
  });

  test('手填的码解析成功后也进桶并绑定', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final bill = await inboxWithEncryptedBill(inbox);
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );

    final result = await useCaseFor(
      session,
      inbox,
      passwords,
    ).parseBill(bill.id, password: '123456');

    expect(result.status, BillParseStatus.parsed);
    expect(passwords.book.codesFor(BillPasswordPlatform.wechat), ['123456']);
  });

  test('没有密码本时行为不变：仍然要求手填', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final bill = await inboxWithEncryptedBill(inbox);

    final result = await useCaseFor(session, inbox, null).parseBill(bill.id);

    expect(result.status, BillParseStatus.needsPassword);
    expect(session.view.txnsOf(), isEmpty);
  });
}
