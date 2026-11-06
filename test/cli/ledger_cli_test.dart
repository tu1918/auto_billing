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
}
