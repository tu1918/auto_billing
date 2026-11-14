import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart';

import '../../core/mail_account.dart';
import '../../domain/rules/mail_bill.dart';
import '../../domain/rules/mail_link.dart';
import '../../ports/mailbox.dart';

/// 直连用户自己的 IMAP 服务器，不经过任何中转。
final class ImapMailboxSource implements MailboxSource {
  const ImapMailboxSource({this.timeout = const Duration(seconds: 20)});

  final Duration timeout;

  @override
  Future<void> verify(MailboxAccount account) async {
    final client = await _open(account);
    await _close(client);
  }

  @override
  Future<MailboxScan> fetchBillAttachments({
    required MailboxAccount account,
    required DateTime since,
  }) async {
    final client = await _open(account);
    try {
      final paths = await _mailboxPaths(client);
      final attachments = <MailAttachment>[];
      final folders = <MailboxFolderScan>[];
      var mailboxCount = 0;
      var messageCount = 0;

      for (final path in paths) {
        final result = await _scanMailbox(client, path, since);
        folders.add(
          MailboxFolderScan(
            path: result.path,
            messageCount: result.messageCount,
            candidateCount: result.candidateSubjects.length,
            candidateSubjects: result.candidateSubjects,
            error: result.error,
          ),
        );
        if (!result.ok) continue;
        mailboxCount++;
        messageCount += result.messageCount;
        attachments.addAll(result.attachments);
      }

      if (mailboxCount == 0) {
        final reason =
            folders.isEmpty ? '没有可选文件夹' : (folders.first.error ?? '未知原因');
        throw MailFailure(
          MailFailureKind.protocol,
          '无法打开任何邮件文件夹：$reason',
        );
      }

      return MailboxScan(
        attachments: attachments,
        mailboxCount: mailboxCount,
        messageCount: messageCount,
        folders: folders,
      );
    } on MailFailure {
      rethrow;
    } catch (error) {
      throw _map(error, '收取邮件');
    } finally {
      await _close(client);
    }
  }

  /// 账单邮件经常被邮箱客户端分流到「订阅邮件 / 广告邮件 / 垃圾邮件」，
  /// 所以除了 INBOX 还要扫描其他可选文件夹。
  Future<List<String>> _mailboxPaths(ImapClient client) async {
    final paths = <String>['INBOX'];
    try {
      final boxes = await client
          .listMailboxes(recursive: true)
          .timeout(timeout);
      for (final box in boxes) {
        if (box.flags.contains(MailboxFlag.noSelect)) continue;
        if (box.path.isEmpty) continue;
        if (!paths.contains(box.path)) paths.add(box.path);
      }
    } catch (_) {
      // 列出文件夹失败时至少还有 INBOX。
    }
    return paths;
  }

  Future<_MailboxScanResult> _scanMailbox(
    ImapClient client,
    String path,
    DateTime since,
  ) async {
    try {
      await client.selectMailboxByPath(path).timeout(timeout);
    } catch (error) {
      return _MailboxScanResult(
        path: path,
        attachments: const [],
        messageCount: 0,
        error: '无法打开：$error',
      );
    }

    try {
      final ids = await _searchIds(client, since);
      if (ids.isEmpty) {
        return _MailboxScanResult(
          path: path,
          attachments: const [],
          messageCount: 0,
        );
      }

      final sorted = ids.toList()..sort();
      final recent = sorted.length > 300
          ? sorted.sublist(sorted.length - 300)
          : sorted;

      final headers = await client
          .fetchMessages(
            MessageSequence.fromIds(recent),
            'BODY.PEEK[HEADER]',
          )
          .timeout(timeout);
      final messageCount = headers.messages.length;
      final candidates = headers.messages
          .where(
            (message) => looksLikeBillMail(
              subject: message.decodeSubject(),
              from: senderAddressOf(message),
            ),
          )
          .toList();
      final candidateSubjects = [
        for (final message in candidates) _candidateLabel(message),
      ];
      if (candidates.isEmpty) {
        return _MailboxScanResult(
          path: path,
          attachments: const [],
          messageCount: messageCount,
        );
      }

      var candidateIds = [
        for (final message in candidates)
          if (message.sequenceId != null) message.sequenceId!,
      ];
      if (candidateIds.length != candidates.length) {
        candidateIds = recent;
      }

      final full = await client
          .fetchMessages(
            MessageSequence.fromIds(candidateIds),
            'BODY.PEEK[]',
          )
          .timeout(timeout);

      final attachments = <MailAttachment>[];
      for (final message in full.messages) {
        var found = billAttachmentsOf(message);
        if (found.isEmpty) {
          final linked = await _downloadBillFromLinks(message, path);
          if (linked != null) found = [linked];
        }
        for (final attachment in found) {
          attachments.add(
            MailAttachment(
              messageId: '$path/${attachment.messageId}',
              subject: attachment.subject,
              receivedAt: attachment.receivedAt,
              fileName: attachment.fileName,
              bytes: attachment.bytes,
            ),
          );
        }
      }
      return _MailboxScanResult(
        path: path,
        attachments: attachments,
        messageCount: messageCount,
        candidateSubjects: candidateSubjects,
      );
    } on MailFailure catch (error) {
      return _MailboxScanResult(
        path: path,
        attachments: const [],
        messageCount: 0,
        error: error.message,
      );
    } catch (error) {
      return _MailboxScanResult(
        path: path,
        attachments: const [],
        messageCount: 0,
        error: '$error',
      );
    }
  }

  /// 微信账单邮件只给下载链接，不给附件。这里把链接抓下来，拿到 ZIP/CSV。
  Future<MailAttachment?> _downloadBillFromLinks(
    MimeMessage message,
    String path,
  ) async {
    final body = '${message.decodeTextPlainPart() ?? ''}\n'
        '${message.decodeTextHtmlPart() ?? ''}';
    final links = billLinksFromText(body);
    if (links.isEmpty) return null;

    final subject = message.decodeSubject() ?? '';
    final receivedAt = message.decodeDate() ?? DateTime.now();
    for (final link in links.take(3)) {
      final file = await _downloadLink(link, depth: 0);
      if (file == null) continue;
      return MailAttachment(
        messageId: '$path/link/$link',
        subject: subject,
        receivedAt: receivedAt,
        fileName: _nameForDownload(file, subject),
        bytes: file.bytes,
      );
    }
    return null;
  }

  String _nameForDownload(_LinkFile file, String subject) {
    final extension = _isZip(file.bytes) ? 'zip' : 'csv';
    var name = file.name.trim();
    name = name.split('/').last.split('\\').last;
    if (name.isEmpty) {
      name = subject.contains('微信')
          ? '微信支付账单'
          : subject.contains('京东')
          ? '京东交易流水'
          : subject.contains('美团')
          ? '美团账单'
          : '支付宝账单';
    }
    if (!name.toLowerCase().endsWith('.$extension')) {
      name = '${name.replaceAll(RegExp(r'\.[^.]*$'), '')}.$extension';
    }
    return name;
  }

  Future<_LinkFile?> _downloadLink(Uri uri, {required int depth}) async {
    if (depth > 1) return null;
    final http = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await http.getUrl(uri).timeout(timeout);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 12; Mobile) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
      );
      request.headers.set(HttpHeaders.acceptHeader, '*/*');
      request.headers.set(HttpHeaders.acceptLanguageHeader, 'zh-CN,zh;q=0.9');
      request.followRedirects = true;
      request.maxRedirects = 5;
      final response = await request.close().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) return null;

      final bytes = await _readLimited(response, 20 * 1024 * 1024);
      if (bytes == null || bytes.isEmpty) return null;

      final contentType =
          response.headers.contentType?.mimeType.toLowerCase() ?? '';
      final headerName = _fileNameFromContentDisposition(
        response.headers.value('content-disposition'),
      );
      final uriName = uri.pathSegments.isEmpty
          ? null
          : Uri.decodeComponent(uri.pathSegments.last);

      if (_isZip(bytes)) {
        return _LinkFile(name: headerName ?? uriName ?? '', bytes: bytes);
      }

      if (contentType.contains('html') || _looksLikeHtml(bytes)) {
        final html = utf8.decode(bytes, allowMalformed: true);
        for (final next in billLinksFromText(html, base: uri).take(2)) {
          if (next == uri) continue;
          final nested = await _downloadLink(next, depth: depth + 1);
          if (nested != null) return nested;
        }
        return null;
      }

      if (_isCsv(bytes, contentType, headerName)) {
        return _LinkFile(name: headerName ?? uriName ?? '', bytes: bytes);
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      http.close(force: true);
    }
  }

  Future<List<int>?> _readLimited(
    HttpClientResponse response,
    int maxBytes,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length > maxBytes) return null;
    }
    return builder.takeBytes();
  }

  bool _isZip(List<int> bytes) =>
      bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;

  bool _isCsv(List<int> bytes, String contentType, String? fileName) {
    if (contentType.contains('csv') || contentType.contains('text/plain')) {
      return true;
    }
    if (fileName != null && fileName.toLowerCase().endsWith('.csv')) {
      return true;
    }
    try {
      final text = utf8.decode(
        bytes.take(512).toList(),
        allowMalformed: true,
      );
      return text.contains('交易时间') ||
          text.contains('微信支付账单') ||
          text.contains('支付宝') ||
          text.contains('京东交易流水') ||
          text.contains('美团交易账单');
    } catch (_) {
      return false;
    }
  }

  bool _looksLikeHtml(List<int> bytes) {
    try {
      final text = utf8.decode(
        bytes.take(512).toList(),
        allowMalformed: true,
      ).toLowerCase();
      return text.contains('<html') ||
          text.contains('<!doctype html') ||
          text.contains('<body');
    } catch (_) {
      return false;
    }
  }

  String? _fileNameFromContentDisposition(String? header) {
    if (header == null || header.isEmpty) return null;
    final encoded = RegExp(
      r"filename\*\s*=\s*([^;]+)",
      caseSensitive: false,
    ).firstMatch(header);
    if (encoded != null) {
      var value = encoded.group(1)!.trim().replaceAll('"', '');
      final marker = value.indexOf("''");
      if (marker != -1) value = value.substring(marker + 2);
      try {
        return Uri.decodeComponent(value);
      } catch (_) {
        return value;
      }
    }
    final plain = RegExp(
      r'filename\s*=\s*"?([^";]+)"?',
      caseSensitive: false,
    ).firstMatch(header);
    return plain?.group(1)?.trim();
  }

  String _candidateLabel(MimeMessage message) {
    final subject = message.decodeSubject() ?? '(无主题)';
    if (billAttachmentsOf(message).isNotEmpty) return subject;
    final text = '${message.decodeTextPlainPart() ?? ''} '
        '${message.decodeTextHtmlPart() ?? ''}';
    final match = RegExp(r'https?://[^\s"<>]+').firstMatch(text);
    if (match == null) return subject;
    var link = match.group(0)!;
    if (link.length > 100) link = '${link.substring(0, 100)}…';
    return '$subject（正文链接：$link）';
  }

  Future<Set<int>> _searchIds(ImapClient client, DateTime since) async {
    final date = _imapDate(since);
    final criteria = [
      'SINCE $date FROM "wechatpay"',
      'SINCE $date FROM "alipay"',
      'SINCE $date FROM "wechat"',
      if (douyinBillImportEnabled) 'SINCE $date FROM "douyin"',
      'SINCE $date SUBJECT "账单"',
      'SINCE $date SUBJECT "交易明细"',
      'SINCE $date SUBJECT "微信支付"',
      'SINCE $date SUBJECT "支付宝"',
      'SINCE $date SUBJECT "小荷包"',
      'SINCE $date SUBJECT "京东"',
      'SINCE $date SUBJECT "美团"',
      if (douyinBillImportEnabled) 'SINCE $date SUBJECT "抖音"',
    ];

    final ids = <int>{};
    var successes = 0;
    for (final criterion in criteria) {
      try {
        final result = await client
            .searchMessages(searchCriteria: criterion)
            .timeout(timeout);
        final sequence = result.matchingSequence;
        if (sequence != null) ids.addAll(sequence.toList());
        successes++;
      } catch (_) {
        // 部分服务器不支持中文 SUBJECT 搜索，单条失败不影响其他条件。
      }
    }

    if (ids.isEmpty) {
      // 发件人和主题都对不上时，退化成最近 N 天全量搜索，再本地按主题过滤。
      try {
        final result = await client
            .searchMessages(searchCriteria: 'SINCE $date')
            .timeout(timeout);
        final sequence = result.matchingSequence;
        if (sequence != null) ids.addAll(sequence.toList());
      } catch (error) {
        if (successes == 0) throw _map(error, '搜索邮件');
      }
    }
    return ids;
  }

  Future<ImapClient> _open(MailboxAccount account) async {
    final client = ImapClient(isLogEnabled: false);
    try {
      await client.connectToServer(
        account.host,
        account.port,
        isSecure: true,
      );
      await client.login(account.username, account.password).timeout(timeout);
      // 163/126 要求客户端上报 IMAP ID，否则可能被判定为不安全登录。
      if (client.serverInfo.supportsId) {
        try {
          await client
              .id(clientId: const Id(name: 'flowledger', version: '1.0.0'))
              .timeout(timeout);
        } catch (_) {
          // ID 只是兼容性增强，失败不阻断登录。
        }
      }
      return client;
    } catch (error) {
      await _close(client);
      throw _map(error, '连接');
    }
  }

  Future<void> _close(ImapClient client) async {
    try {
      await client.logout().timeout(const Duration(seconds: 3));
    } catch (_) {
      // 已断开时 logout 失败不影响结果。
    }
    try {
      await client.disconnect();
    } catch (_) {
      // 连接可能从未建立。
    }
  }

  MailFailure _map(Object error, String stage) {
    if (error is MailFailure) return error;
    if (error is TimeoutException) {
      return const MailFailure(
        MailFailureKind.connection,
        '连接邮箱超时，请检查网络后重试',
      );
    }
    if (error is HandshakeException) {
      return const MailFailure(
        MailFailureKind.connection,
        '邮箱服务器的 TLS 证书校验失败，未建立安全连接',
      );
    }
    if (error is SocketException) {
      return const MailFailure(
        MailFailureKind.connection,
        '无法连接邮箱服务器，请检查网络和服务器地址',
      );
    }
    if (error is ImapException) {
      final text =
          '${error.message ?? ''} ${error.details ?? ''}'.toLowerCase();
      if (text.contains('auth') ||
          text.contains('login') ||
          text.contains('credential') ||
          text.contains('password')) {
        return const MailFailure(
          MailFailureKind.authentication,
          '邮箱登录失败：请确认邮箱地址与授权码，并确认邮箱已开启 IMAP',
        );
      }
      return MailFailure(
        MailFailureKind.protocol,
        '邮箱服务器拒绝了${_stageName(stage)}请求：${error.message ?? '未知错误'}',
      );
    }
    return MailFailure(
      MailFailureKind.unknown,
      '${_stageName(stage)}失败：$error',
    );
  }

  String _stageName(String stage) => switch (stage) {
        '连接' => '登录',
        '搜索邮件' => '搜索',
        '收取邮件' => '收取',
        _ => stage,
      };

  String _imapDate(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final day = date.day.toString().padLeft(2, '0');
    return '$day-${months[date.month - 1]}-${date.year}';
  }
}

final class _LinkFile {
  const _LinkFile({required this.name, required this.bytes});

  final String name;
  final List<int> bytes;
}

final class _MailboxScanResult {
  const _MailboxScanResult({
    required this.path,
    required this.attachments,
    required this.messageCount,
    this.candidateSubjects = const [],
    this.error,
  });

  final String path;
  final List<MailAttachment> attachments;
  final int messageCount;
  final List<String> candidateSubjects;
  final String? error;

  bool get ok => error == null;
}

/// 从已下载的 MIME 邮件里取账单附件。独立成函数，方便用本地 .eml 做测试。
List<MailAttachment> billAttachmentsOf(MimeMessage message) {
  final subject = message.decodeSubject() ?? '';
  final receivedAt = message.decodeDate() ?? DateTime.now();
  final messageId = message.uid?.toString() ??
      message.sequenceId?.toString() ??
      message.getHeaderValue('message-id') ??
      '$receivedAt/$subject';

  final attachments = <MailAttachment>[];
  for (final part in _namedParts(message)) {
    // 图片多半是邮件模板里的 logo/二维码，不作为账单候选。
    if (part.mediaType.top == MediaToptype.image) continue;
    final fileName = part.decodeFileName();
    if (fileName == null || fileName.isEmpty) continue;
    final bytes = part.decodeContentBinary();
    if (bytes == null || bytes.isEmpty) continue;
    attachments.add(
      MailAttachment(
        messageId: messageId,
        subject: subject,
        receivedAt: receivedAt,
        fileName: fileName,
        bytes: bytes,
      ),
    );
  }
  return attachments;
}

Iterable<MimePart> _namedParts(MimePart part) sync* {
  final name = part.decodeFileName();
  if (name != null && name.isNotEmpty) yield part;
  for (final child in part.parts ?? const <MimePart>[]) {
    yield* _namedParts(child);
  }
}

/// 发件人地址，用于判断这封邮件是不是账单。只看主题会漏掉抖音这类
/// 主题里不写「账单」的邮件。独立成函数，方便用本地 .eml 做测试。
String senderAddressOf(MimeMessage message) {
  final from = message.from;
  if (from == null || from.isEmpty) return '';
  return from.map((address) => address.email).join(',');
}
