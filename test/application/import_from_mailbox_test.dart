import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/infra/mail/zip_bill_unpacker.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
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
) =>
    ImportFromMailboxUseCase(
      mailbox: mailbox,
      unpacker: const ZipBillUnpacker(),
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

void main() {
  test('导入邮箱里的微信账单，重复收取保持幂等', () async {
    final session = newSession();
    final mailbox = FakeMailbox([wechatCsv()]);
    final useCase = useCaseFor(mailbox, session);

    final first = await useCase(account: account(), rangeDays: 90);
    expect(first.items.single.status, MailImportStatus.imported);
    expect(first.newTxns, 4);
    expect(session.view.txns, hasLength(4));

    final second = await useCase(account: account(), rangeDays: 90);
    expect(second.newTxns, 0);
    expect(second.merged, 4);
    expect(session.view.txns, hasLength(4));
  });

  test('加密压缩包：缺密码、错密码都提示重试，正确密码才导入', () async {
    final zip = File('test/fixtures/bill_encrypted.zip').readAsBytesSync();
    final session = newSession();
    final mailbox = FakeMailbox([
      MailAttachment(
        messageId: 'm2',
        subject: '微信支付账单',
        receivedAt: t0,
        fileName: '微信支付账单(20261001-20261031).zip',
        bytes: zip,
      ),
    ]);
    final useCase = useCaseFor(mailbox, session);

    final missing = await useCase(account: account(), rangeDays: 90);
    expect(missing.items.single.status, MailImportStatus.needsPassword);
    expect(session.view.txns, isEmpty);

    final wrong = await useCase(
      account: account(),
      rangeDays: 90,
      wechatZipPassword: '000000',
    );
    expect(wrong.items.single.status, MailImportStatus.needsPassword);
    expect(session.view.txns, isEmpty);

    final ok = await useCase(
      account: account(),
      rangeDays: 90,
      wechatZipPassword: '123456',
    );
    expect(ok.items.single.status, MailImportStatus.imported);
    expect(ok.newTxns, 1);
    expect(session.view.txns, hasLength(1));
  });

  test('非账单附件跳过，不影响同批其他账单', () async {
    final session = newSession();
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

    final report =
        await useCaseFor(mailbox, session)(account: account(), rangeDays: 90);

    expect(report.items, hasLength(2));
    expect(
      report.items.where((item) => item.status == MailImportStatus.unsupported),
      hasLength(1),
    );
    expect(report.newTxns, 4);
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
      useCaseFor(mailbox, session).verify(account()),
      throwsA(isA<MailFailure>()),
    );
  });
}
