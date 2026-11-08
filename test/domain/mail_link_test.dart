import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/rules/mail_link.dart';

void main() {
  test('优先选出账单下载链接，过滤 logo、隐私和追踪像素', () {
    const html = '''
<html><body>
<img src="https://res.wx.qq.com/logo.png">
<a href="https://pay.weixin.qq.com/download?bill=abc&amp;token=123">下载账单</a>
<a href="https://weixin.qq.com/privacy">隐私政策</a>
<img src="https://example.com/beacon.gif">
</body></html>
''';

    final links = billLinksFromText(html);

    expect(links, isNotEmpty);
    expect(links.first.toString(), contains('pay.weixin.qq.com/download'));
    expect(links.any((uri) => uri.toString().contains('logo.png')), isFalse);
    expect(links.any((uri) => uri.toString().contains('privacy')), isFalse);
    expect(links.any((uri) => uri.toString().contains('beacon.gif')), isFalse);
  });

  test('相对链接按邮件正文的 base 解析', () {
    final links = billLinksFromText(
      '<a href="/bill/download?id=1">下载</a>',
      base: Uri.parse('https://pay.weixin.qq.com/page/index'),
    );

    expect(
      links.single.toString(),
      'https://pay.weixin.qq.com/bill/download?id=1',
    );
  });

  test('没有关键词的短链接也会保留，供后续尝试', () {
    final links = billLinksFromText('请点击 https://url.cn/abc 下载账单');
    expect(links.single.toString(), 'https://url.cn/abc');
  });

  test('非 http(s) 与图片链接被丢弃', () {
    final links = billLinksFromText(
      'mailto:a@b.com tel:123 javascript:void(0) '
      'https://example.com/a.png https://example.com/b.zip',
    );
    expect(links.map((uri) => uri.toString()), ['https://example.com/b.zip']);
  });
}
