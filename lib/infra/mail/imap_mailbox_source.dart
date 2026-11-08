import 'dart:async';
import 'dart:io';

import 'package:enough_mail/enough_mail.dart';

import '../../core/mail_account.dart';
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
  Future<List<MailAttachment>> fetchBillAttachments({
    required MailboxAccount account,
    required DateTime since,
  }) async {
    final client = await _open(account);
    try {
      await client.selectInbox().timeout(timeout);

      final ids = <int>{};
      var successfulSearches = 0;
      Object? lastError;
      for (final criteria in _searchCriteria(since)) {
        try {
          final result =
              await client.searchMessages(searchCriteria: criteria).timeout(
                    timeout,
                  );
          final sequence = result.matchingSequence;
          if (sequence != null) ids.addAll(sequence.toList());
          successfulSearches++;
        } catch (error) {
          lastError = error;
        }
      }
      if (successfulSearches == 0 && lastError != null) {
        throw _map(lastError, '搜索邮件');
      }
      if (ids.isEmpty) return const [];

      final sorted = ids.toList()..sort();
      final headers = await client
          .fetchMessages(
            MessageSequence.fromIds(sorted),
            'BODY.PEEK[HEADER]',
          )
          .timeout(timeout);
      final candidates = headers.messages
          .where((message) => _looksLikeBillSubject(message.decodeSubject()))
          .toList();
      if (candidates.isEmpty) return const [];

      var candidateIds = [
        for (final message in candidates)
          if (message.sequenceId != null) message.sequenceId!,
      ];
      if (candidateIds.length != candidates.length) {
        candidateIds = sorted;
      }

      final full = await client
          .fetchMessages(
            MessageSequence.fromIds(candidateIds),
            'BODY.PEEK[]',
          )
          .timeout(timeout);

      return [
        for (final message in full.messages) ...billAttachmentsOf(message),
      ];
    } on MailFailure {
      rethrow;
    } catch (error) {
      throw _map(error, '收取邮件');
    } finally {
      await _close(client);
    }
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

  List<String> _searchCriteria(DateTime since) {
    final date = _imapDate(since);
    return [
      'SINCE $date FROM "wechatpay"',
      'SINCE $date FROM "alipay"',
      'SINCE $date SUBJECT "账单"',
    ];
  }

  bool _looksLikeBillSubject(String? subject) {
    if (subject == null) return false;
    return subject.contains('微信支付') ||
        subject.contains('账单') ||
        subject.contains('交易明细');
  }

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
    final fileName = part.decodeFileName();
    if (fileName == null || fileName.isEmpty) continue;
    final lower = fileName.toLowerCase();
    if (!lower.endsWith('.zip') && !lower.endsWith('.csv')) continue;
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
