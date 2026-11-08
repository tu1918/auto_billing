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

/// 单个文件夹的扫描结果，用来解释「为什么这封邮件没被找到」。
final class MailboxFolderScan {
  const MailboxFolderScan({
    required this.path,
    required this.messageCount,
    required this.candidateCount,
    this.candidateSubjects = const [],
    this.error,
  });

  final String path;
  final int messageCount;
  final int candidateCount;
  final List<String> candidateSubjects;
  final String? error;
}

/// 一次邮箱扫描的结果。计数用于界面解释「为什么没找到」。
final class MailboxScan {
  const MailboxScan({
    required this.attachments,
    required this.mailboxCount,
    required this.messageCount,
    this.folders = const [],
  });

  final List<MailAttachment> attachments;
  final int mailboxCount;
  final int messageCount;
  final List<MailboxFolderScan> folders;

  static const empty = MailboxScan(
    attachments: [],
    mailboxCount: 0,
    messageCount: 0,
  );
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

  /// 扫描 [since] 之后的邮件，返回看起来像账单的附件。分类不在这里做。
  Future<MailboxScan> fetchBillAttachments({
    required MailboxAccount account,
    required DateTime since,
  });
}
