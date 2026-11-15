/// 从账单邮件正文里挑出可能的下载链接。
///
/// 邮件正文通常混着 logo、隐私政策、退订等链接，这里按域名、后缀和关键词
/// 过滤，并把最像账单下载的链接排在前面。只做纯字符串处理，不做网络请求。
List<Uri> billLinksFromText(String text, {Uri? base}) {
  final normalized = text.replaceAll('&amp;', '&');
  final raw = <String>{};

  for (final match in RegExp(
    r'''https?://[^\s"'<>\\]+''',
  ).allMatches(normalized)) {
    raw.add(match.group(0)!);
  }

  // 相对链接只在 href/src 里出现时才有意义。
  for (final match in RegExp(
    r'''(?:href|src)\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  ).allMatches(normalized)) {
    final value = match.group(1)!.trim();
    if (value.isEmpty || value.startsWith('#')) continue;
    if (value.startsWith('http://') || value.startsWith('https://')) {
      raw.add(value);
    } else if (base != null &&
        !value.startsWith('mailto:') &&
        !value.startsWith('tel:') &&
        !value.startsWith('javascript:')) {
      raw.add(base.resolve(value).toString());
    }
  }

  final uris = <Uri>[];
  for (final value in raw) {
    final uri = Uri.tryParse(value);
    if (uri == null) continue;
    if (uri.scheme != 'http' && uri.scheme != 'https') continue;

    final lower = value.toLowerCase();
    final host = uri.host.toLowerCase();
    if (_staticHosts.any(host.endsWith)) continue;

    final path = uri.path.toLowerCase();
    if (_imageExtensions.any(path.endsWith)) continue;
    if (_noise.any(lower.contains)) continue;

    if (!uris.contains(uri)) uris.add(uri);
  }

  uris.sort((a, b) => _score(b).compareTo(_score(a)));
  return uris;
}

const _imageExtensions = [
  '.png',
  '.jpg',
  '.jpeg',
  '.gif',
  '.webp',
  '.svg',
  '.bmp',
];

const _staticHosts = [
  'res.wx.qq.com',
  'mmbiz.qpic.cn',
  'wx.qlogo.cn',
  'thirdwx.qlogo.cn',
];

const _noise = [
  'logo',
  'icon',
  'avatar',
  'beacon',
  'track',
  'unsubscribe',
  'privacy',
  'qrcode',
];

const _keywords = [
  'download',
  'bill',
  'zip',
  'csv',
  'record',
  'tenpay',
  'wechat',
  'weixin',
  'pay',
  'file',
];

int _score(Uri uri) {
  final text = uri.toString().toLowerCase();
  var score = 0;
  for (final keyword in _keywords) {
    if (text.contains(keyword)) score += 2;
  }
  if (text.contains('download')) score += 4;
  if (text.contains('bill')) score += 3;
  final path = uri.path.toLowerCase();
  if (path.endsWith('.zip') || path.endsWith('.csv')) score += 5;
  return score;
}
