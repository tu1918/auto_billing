import '../domain/parser/registry.dart';
import 'mailbox.dart';

/// 已收取、等待用户填解压码的账单文件。解析状态单独保存，
/// 这样关掉页面再回来还能继续处理，不会被重新下载覆盖。
enum BillInboxState { pending, parsed, failed }

final class InboxBill {
  const InboxBill({
    required this.id,
    required this.messageId,
    required this.subject,
    required this.receivedAt,
    required this.fetchedAt,
    required this.fileName,
    required this.source,
    required this.sizeBytes,
    this.state = BillInboxState.pending,
    this.newTxns = 0,
    this.merged = 0,
    this.message,
  });

  final String id;
  final String messageId;
  final String subject;
  final DateTime receivedAt;
  final DateTime fetchedAt;
  final String fileName;
  final BillSource source;
  final int sizeBytes;
  final BillInboxState state;
  final int newTxns;
  final int merged;
  final String? message;

  String get sourceLabel => billSourceLabel(source);

  bool get isPending => state == BillInboxState.pending;

  bool get isParsed => state == BillInboxState.parsed;

  InboxBill copyWith({
    BillInboxState? state,
    int? newTxns,
    int? merged,
    String? message,
    bool clearMessage = false,
  }) => InboxBill(
    id: id,
    messageId: messageId,
    subject: subject,
    receivedAt: receivedAt,
    fetchedAt: fetchedAt,
    fileName: fileName,
    source: source,
    sizeBytes: sizeBytes,
    state: state ?? this.state,
    newTxns: newTxns ?? this.newTxns,
    merged: merged ?? this.merged,
    message: clearMessage ? null : (message ?? this.message),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'messageId': messageId,
    'subject': subject,
    'receivedAt': receivedAt.toIso8601String(),
    'fetchedAt': fetchedAt.toIso8601String(),
    'fileName': fileName,
    'source': source.name,
    'sizeBytes': sizeBytes,
    'state': state.name,
    'newTxns': newTxns,
    'merged': merged,
    'message': message,
  };

  static InboxBill? tryFromJson(Map<String, Object?> json) {
    try {
      return InboxBill(
        id: json['id']! as String,
        messageId: json['messageId']! as String,
        subject: json['subject'] as String? ?? '',
        receivedAt: DateTime.parse(json['receivedAt']! as String),
        fetchedAt: DateTime.parse(json['fetchedAt']! as String),
        fileName: json['fileName']! as String,
        source: BillSource.values.byName(json['source']! as String),
        sizeBytes: json['sizeBytes'] as int? ?? 0,
        state: BillInboxState.values.byName(
          json['state'] as String? ?? BillInboxState.pending.name,
        ),
        newTxns: json['newTxns'] as int? ?? 0,
        merged: json['merged'] as int? ?? 0,
        message: json['message'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 账单收件箱：保存原始附件与解析状态。
abstract interface class BillInbox {
  Future<List<InboxBill>> list();

  Future<InboxBill?> find(String id);

  Future<List<int>?> read(String id);

  Future<bool> contains({required String messageId, required String fileName});

  /// 已存在同一封邮件里的同名附件时直接返回旧记录，不覆盖。
  Future<InboxBill> save({
    required MailAttachment attachment,
    required BillSource source,
    required DateTime fetchedAt,
  });

  Future<void> update(InboxBill bill);
}
