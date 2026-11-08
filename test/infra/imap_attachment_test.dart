import 'dart:io';

import 'package:enough_mail/enough_mail.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/mail/imap_mailbox_source.dart';

void main() {
  test('从 MIME 邮件里取出账单 zip，忽略图片附件', () {
    final raw = File('test/fixtures/wechat_bill.eml').readAsStringSync();
    final message = MimeMessage.parseFromText(raw);

    final attachments = billAttachmentsOf(message);

    expect(attachments, hasLength(1));
    expect(attachments.single.fileName, contains('微信支付账单'));
    expect(attachments.single.fileName, endsWith('.zip'));
    expect(attachments.single.bytes.sublist(0, 2), [0x50, 0x4B]);
    expect(attachments.single.receivedAt.year, 2026);
  });
}
