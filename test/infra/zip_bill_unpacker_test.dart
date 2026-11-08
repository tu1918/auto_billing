import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/mail/zip_bill_unpacker.dart';
import 'package:flowledger/ports/bill_unpacker.dart';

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
}
