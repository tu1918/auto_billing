import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/app/cli.dart';

void main() {
  test('CLI-01 导入微信账单后报告新增笔数', () async {
    final out = await runCli([
      'import',
      'test/fixtures/wechat_sample.csv',
      '--source',
      'wechat',
      '--start',
      '2026-10-01',
      '--end',
      '2026-11-30',
    ]);
    expect(out, contains('新增 4'));
  });

  test('CLI-02 摘要输出当月支出', () async {
    final out = await runCli(['summary']);
    expect(out, contains('支出 100.50'));
  });

  test('CLI-03 未指定诊断包时给出提示', () async {
    final out = await runCli([
      'import',
      'test/fixtures/wechat_bad_row.csv',
      '--source',
      'wechat',
      '--start',
      '2026-10-01',
      '--end',
      '2026-11-30',
    ]);
    expect(out, contains('诊断包已生成'));
  });

  test('CLI-04 --diagnostics - 输出脱敏预览', () async {
    final out = await runCli([
      'import',
      'test/fixtures/wechat_bad_row.csv',
      '--source',
      'wechat',
      '--start',
      '2026-10-01',
      '--end',
      '2026-11-30',
      '--diagnostics',
      '-',
    ]);
    expect(out, contains('"format": "diag-1"'));
    expect(out, contains('"badRows": 1'));
    expect(out, isNot(contains('6222021234567890123')));
  });

  test('CLI-05 --diagnostics 写文件', () async {
    final dir = Directory.systemTemp.createTempSync('diag');
    final path = '${dir.path}/bundle.json';
    final out = await runCli([
      'import',
      'test/fixtures/wechat_bad_row.csv',
      '--source',
      'wechat',
      '--start',
      '2026-10-01',
      '--end',
      '2026-11-30',
      '--diagnostics',
      path,
    ]);
    expect(out, contains('诊断包已写入'));
    expect(File(path).existsSync(), isTrue);
    expect(File(path).readAsStringSync(), contains('diag-1'));
    dir.deleteSync(recursive: true);
  });
}
