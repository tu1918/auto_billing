import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/infra/mail/file_bill_inbox.dart';
import 'package:flowledger/ports/bill_inbox.dart';
import 'package:flowledger/ports/mailbox.dart';

final t0 = DateTime(2026, 11, 8, 12);

MailAttachment attachment({String fileName = '京东交易流水.zip'}) => MailAttachment(
  messageId: 'INBOX/42',
  subject: '京东交易流水',
  receivedAt: t0,
  fileName: fileName,
  bytes: const [1, 2, 3, 4],
);

void main() {
  test('账单收件箱落盘后可重开，同名附件不重复保存', () async {
    final root = Directory.systemTemp.createTempSync('bill_inbox');
    addTearDown(() => root.deleteSync(recursive: true));
    final directory = Directory('${root.path}/bills');

    final inbox = FileBillInbox(directory: directory);
    final saved = await inbox.save(
      attachment: attachment(),
      source: BillSource.jdCsv,
      fetchedAt: t0,
    );
    expect(saved.state, BillInboxState.pending);
    expect(
      await inbox.contains(messageId: 'INBOX/42', fileName: '京东交易流水.zip'),
      isTrue,
    );
    expect(await inbox.read(saved.id), [1, 2, 3, 4]);

    await inbox.update(
      saved.copyWith(state: BillInboxState.parsed, newTxns: 7),
    );

    final reopened = FileBillInbox(directory: directory);
    final bills = await reopened.list();
    expect(bills, hasLength(1));
    expect(bills.single.state, BillInboxState.parsed);
    expect(bills.single.newTxns, 7);
    expect(bills.single.source, BillSource.jdCsv);

    final again = await reopened.save(
      attachment: attachment(),
      source: BillSource.jdCsv,
      fetchedAt: t0.add(const Duration(minutes: 1)),
    );
    expect(again.id, saved.id);
    expect(await reopened.list(), hasLength(1));
  });
}
