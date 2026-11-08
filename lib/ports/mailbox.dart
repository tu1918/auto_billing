import '../core/mail_account.dart';

/// 一封邮件里的一个附件。账单附件很小，直接放在内存里，不落临时文件。
final class MailAttachment {
  const MailAttachment({
    required this.messageId,
    required this.subject,
    required this.receivedAt,
    required this.fileName,
    required this.bytes,
  });

  final String messageId;
  final String subject;
  final DateTime receivedAt;
  final String fileName;
  final List<int> bytes;
}

enum MailFailureKind { authentication, connection, protocol, unknown }

final class MailFailure implements Exception {
  const MailFailure(this.kind, this.message);

  final MailFailureKind kind;
  final String message;

  @override
  String toString() => message;
}

/// 只读的邮箱端口：测试连接、拉取账单附件。
abstract interface class MailboxSource {
  Future<void> verify(MailboxAccount account);

  /// 返回 [since] 之后收到的、看起来像账单的附件。分类不在这里做。
  Future<List<MailAttachment>> fetchBillAttachments({
    required MailboxAccount account,
    required DateTime since,
  });
}
