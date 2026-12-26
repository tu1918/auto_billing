import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/bill_archive.dart';
import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/application/usecases/bill_import.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/infra/bill/memory_bill_inbox.dart';
import 'package:flowledger/infra/bill/zip_bill_unpacker.dart';
import 'package:flowledger/infra/store/file_bill_archive_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ports/bill_inbox.dart';
import 'package:flowledger/ports/bill_password_store.dart';
import 'package:flowledger/ports/device_bridge.dart';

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

LedgerSession newSession() => LedgerSession(
  store: MemoryStore(),
  clock: FixedClock(),
  idGen: SeqIdGen(),
  deviceId: 'dev',
);

BillImportUseCase useCaseFor(
  LedgerSession session,
  MemoryBillInbox inbox, {
  BillPasswords? passwords,
  BillArchive? archive,
}) => BillImportUseCase(
  unpacker: const ZipBillUnpacker(),
  inbox: inbox,
  session: session,
  decode: decodeCsvBytes,
  passwords: passwords,
  archive: archive,
);

LocalBillFile wechatCsv({String id = 'share-1'}) => LocalBillFile(
  id: id,
  fileName: '微信支付账单(20261001-20261031).csv',
  receivedAt: t0,
  bytes: Uint8List.fromList(
    File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
  ),
);

LocalBillFile wechatZip({String id = 'share-2'}) => LocalBillFile(
  id: id,
  fileName: '微信支付账单(20261001-20261031).zip',
  receivedAt: t0,
  bytes: Uint8List.fromList(
    File('test/fixtures/bill_encrypted.zip').readAsBytesSync(),
  ),
);

BillPasswords passwordsWith(List<String> codes) => BillPasswords(
  store: MemoryBillPasswordStore(),
  clock: FixedClock(),
  initial: BillPasswordBook.empty().withCodes(
    BillPasswordPlatform.wechat,
    codes,
    at: t0,
  ),
);

void main() {
  test('本地分享账单直接进入同一收件箱并解析，重复内容不会重复收取', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = useCaseFor(session, inbox);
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
    final useCase = useCaseFor(session, inbox);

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

  test('普通 CSV 不用密码桶里的码，归档也不带密码', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final passwords = passwordsWith(['123456']);
    final useCase = useCaseFor(
      session,
      inbox,
      passwords: passwords,
      archive: archive,
    );

    await useCase.importLocalFiles([wechatCsv()]);
    final bill = (await inbox.list()).single;

    expect(bill.state, BillInboxState.parsed);
    expect(
      passwords.book.boundCode(
        '${bill.source.name}:${bill.fileName}:${bill.sizeBytes}',
      ),
      isNull,
    );
    expect(archive.entries.single.password, isNull);
  });

  test('本地压缩包先用密码桶里的码试解，成功即导入', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = useCaseFor(
      session,
      inbox,
      passwords: passwordsWith(['123456']),
    );

    final report = await useCase.importLocalFiles([wechatZip()]);

    expect(report.imported, 1);
    expect(report.needsPassword, 0);
    expect((await inbox.list()).single.state, BillInboxState.parsed);
    expect(session.view.txnsOf(), hasLength(1));
  });

  test('密码桶里没有能解开的码时，压缩包留在待解析', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = useCaseFor(
      session,
      inbox,
      passwords: passwordsWith(['111111']),
    );

    final report = await useCase.importLocalFiles([wechatZip()]);

    expect(report.needsPassword, 1);
    expect((await inbox.list()).single.state, BillInboxState.pending);
    expect(session.view.txnsOf(), isEmpty);
  });

  test('填一份解压码只解析那一份，解析过的文件保留', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = useCaseFor(session, inbox);

    final imported = await useCase.importLocalFiles([wechatZip()]);
    expect(imported.needsPassword, 1);
    final bill = (await inbox.list()).single;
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

    final reimported = await useCase.importLocalFiles([
      wechatZip(id: 'share-9'),
    ]);
    expect(reimported.duplicates, 1);
    expect((await inbox.list()).single.state, BillInboxState.parsed);
  });

  test('非账单文件跳过，不影响同批其他账单', () async {
    final session = newSession();
    final inbox = MemoryBillInbox();
    final useCase = useCaseFor(session, inbox);

    final report = await useCase.importLocalFiles([
      LocalBillFile(
        id: 'share-4',
        fileName: 'logo.png',
        receivedAt: t0,
        bytes: Uint8List.fromList(const [1, 2, 3]),
      ),
      wechatCsv(),
    ]);

    expect(report.skipped, 1);
    expect(report.imported, 1);
    expect((await inbox.list()).single.sourceLabel, '微信');
    expect(session.view.txnsOf(), isNotEmpty);
  });
}
