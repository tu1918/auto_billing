import 'dart:io';

import 'package:enough_mail/enough_mail.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/rules/mail_bill.dart';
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

  test('抖音账单停用：备注类邮件不当候选，dy_ 附件也不识别', () {
    final raw = [
      'From: 抖音支付 <douyinpay@douyin.com>',
      'To: me@qq.com',
      'Subject: Your file is ready',
      'Date: Tue, 10 Nov 2026 10:00:00 +0800',
      'Message-ID: <dy-1@douyin.com>',
      'MIME-Version: 1.0',
      'Content-Type: multipart/mixed; boundary="b1"',
      '',
      '--b1',
      'Content-Type: text/plain; charset=utf-8',
      '',
      '请查收交易记录。',
      '--b1',
      'Content-Type: application/zip; '
          'name="dy_202611081930340510073666374128477.zip"',
      'Content-Transfer-Encoding: base64',
      'Content-Disposition: attachment; '
          'filename="dy_202611081930340510073666374128477.zip"',
      '',
      'UEsDBAoAAAAAAA==',
      '--b1--',
      '',
    ].join('\r\n');
    final message = MimeMessage.parseFromText(raw);
    final subject = message.decodeSubject() ?? '';

    expect(
      looksLikeBillMail(subject: subject, from: senderAddressOf(message)),
      isFalse,
    );

    final attachments = billAttachmentsOf(message);
    expect(attachments, hasLength(1));
    expect(
      billSourceOfAttachment(attachments.single.fileName, subject: subject),
      isNull,
    );
  });
}
