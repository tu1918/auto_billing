import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/mail/zip_bill_unpacker.dart';
import 'package:flowledger/ports/bill_unpacker.dart';

import '../fixtures/synthetic_pdf.dart';

void main() {
  const unpacker = ZipBillUnpacker();
  final zip = File('test/fixtures/bill_encrypted.zip').readAsBytesSync();

  test('正确密码解出 CSV', () async {
    final files = await unpacker.unpack(zip, password: '123456');
    expect(files, hasLength(1));
    expect(files.single.fileName.toLowerCase(), endsWith('.csv'));
    expect(utf8.decode(files.single.bytes), contains('交易时间'));
  });

  test('没有密码时要求输入密码', () async {
    await expectLater(
      unpacker.unpack(zip),
      throwsA(
        isA<UnpackFailure>().having(
          (failure) => failure.kind,
          'kind',
          UnpackFailureKind.passwordRequired,
        ),
      ),
    );
  });

  test('错误密码单独报出来', () async {
    await expectLater(
      unpacker.unpack(zip, password: '000000'),
      throwsA(
        isA<UnpackFailure>().having(
          (failure) => failure.kind,
          'kind',
          UnpackFailureKind.wrongPassword,
        ),
      ),
    );
  });

  test('非压缩包原样返回', () async {
    final bytes = utf8.encode('交易时间,交易类型');
    final files = await unpacker.unpack(bytes, fileName: '账单.csv');
    expect(files.single.fileName, '账单.csv');
    expect(files.single.bytes, bytes);
  });

  test('压缩包里只有一个无扩展名文件时也当账单解析', () async {
    final content = utf8.encode('交易时间,交易类型');
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('微信支付账单流水文件', content));
    final zipBytes = ZipEncoder().encode(archive);

    final files = await unpacker.unpack(zipBytes);

    expect(files, hasLength(1));
    expect(files.single.bytes, content);
  });

  test('压缩包里的 PDF 账单转成表格文字', () async {
    final pdf = buildPdf([douyinTablePage()]);
    final archive = Archive()
      ..addFile(ArchiveFile('dy_2026.pdf', pdf.length, pdf));
    final bytes = ZipEncoder().encode(archive);

    final files = await unpacker.unpack(bytes);

    expect(files, hasLength(1));
    final text = utf8.decode(files.single.bytes);
    expect(text, contains('交易时间'));
    expect(text, contains('2026-11-07 09:51:06'));
    expect(text, contains('工商银行借记卡（5'));
  });

  test('直接传入的 PDF 也转成表格文字', () async {
    final pdf = buildPdf([douyinTablePage()]);

    final files = await unpacker.unpack(pdf);

    expect(files, hasLength(1));
    expect(utf8.decode(files.single.bytes), contains('交易时间'));
  });
}
