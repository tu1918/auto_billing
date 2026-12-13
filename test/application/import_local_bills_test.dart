import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/application/usecases/import_local_bills.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/infra/mail/memory_bill_inbox.dart';
import 'package:flowledger/infra/mail/zip_bill_unpacker.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ports/device_bridge.dart';
import 'package:flowledger/ports/mailbox.dart';

import '../ui/fake_device_bridge.dart';

final _now = DateTime(2026, 11, 5, 12);

final class _Clock implements Clock {
  @override
  DateTime now() => _now;
}

final class _Ids implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class _NoMailbox implements MailboxSource {
  @override
  Future<void> verify(MailboxAccount account) async {}

  @override
  Future<MailboxScan> fetchBillAttachments({
    required MailboxAccount account,
    required DateTime since,
  }) async => MailboxScan.empty;
}

void main() {
  test('分享队列导入成功后回执，原生副本不会重复出现在下一页', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _Clock(),
      idGen: _Ids(),
      deviceId: 'test',
    );
    final inbox = MemoryBillInbox();
    final importer = ImportFromMailboxUseCase(
      mailbox: _NoMailbox(),
      unpacker: const ZipBillUnpacker(),
      inbox: inbox,
      session: session,
      decode: decodeCsvBytes,
    );
    final device = FakeDeviceBridge()
      ..sharedBillFiles = [
        LocalBillFile(
          id: 'shared-1',
          fileName: '微信支付账单(20261001-20261031).csv',
          receivedAt: _now,
          bytes: Uint8List.fromList(
            File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
          ),
        ),
      ];
    final local = ImportLocalBillsUseCase(device: device, importer: importer);

    final report = await local.syncShared();

    expect(report.imported, 1);
    expect(report.newTxns, greaterThan(0));
    expect(await inbox.list(), hasLength(1));
    expect(device.ackedSharedBillIds, {'shared-1'});
    expect(device.sharedBillFiles, isEmpty);

    final again = await local.syncShared();
    expect(again.received, 0);
  });

  test('文件选择器取消时返回取消态且不碰收件箱', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _Clock(),
      idGen: _Ids(),
      deviceId: 'test',
    );
    final inbox = MemoryBillInbox();
    final importer = ImportFromMailboxUseCase(
      mailbox: _NoMailbox(),
      unpacker: const ZipBillUnpacker(),
      inbox: inbox,
      session: session,
      decode: decodeCsvBytes,
    );
    final device = FakeDeviceBridge();
    final local = ImportLocalBillsUseCase(device: device, importer: importer);

    final report = await local.pickAndImport();

    expect(report.cancelled, isTrue);
    expect(await inbox.list(), isEmpty);
  });
}
