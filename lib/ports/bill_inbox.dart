import '../domain/parser/registry.dart';

/// 一份待收进账单收件箱的账单文件。账单文件很小，直接放在内存里，不落临时文件。
final class BillAttachment {
  const BillAttachment({
    required this.messageId,
    required this.subject,
    required this.receivedAt,
    required this.fileName,
    required this.bytes,
  });

  /// 账单文件的去重标识：本地文件用内容哈希，例如 `local:<sha256>`。
  final String messageId;
  final String subject;
  final DateTime receivedAt;
  final String fileName;
  final List<int> bytes;
}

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
    this.pending = 0,
    this.message,
    this.parsedAt,
    this.contentHash,
    this.attachmentPurged = false,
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

  /// 无法明确合并、也无法明确新增，留给待对账的行数。
  final int pending;
  final String? message;

  /// 解析成功的时刻。账单附件从这一刻起保留 7 天。
  final DateTime? parsedAt;

  /// 附件内容的 SHA-256；附件到期清理后仍保留，用来证明导入的是哪一份。
  final String? contentHash;

  /// 原始附件已按保留期清理，只剩元数据与解析结果。
  final bool attachmentPurged;

  String get sourceLabel => billSourceLabel(source);

  bool get isPending => state == BillInboxState.pending;

  bool get isParsed => state == BillInboxState.parsed;

  InboxBill copyWith({
    BillInboxState? state,
    int? newTxns,
    int? merged,
    int? pending,
    String? message,
    bool clearMessage = false,
    DateTime? parsedAt,
    String? contentHash,
    bool? attachmentPurged,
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
    pending: pending ?? this.pending,
    message: clearMessage ? null : (message ?? this.message),
    parsedAt: parsedAt ?? this.parsedAt,
    contentHash: contentHash ?? this.contentHash,
    attachmentPurged: attachmentPurged ?? this.attachmentPurged,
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
    'pending': pending,
    'message': message,
    if (parsedAt != null) 'parsedAt': parsedAt!.toIso8601String(),
    if (contentHash != null) 'contentHash': contentHash,
    if (attachmentPurged) 'attachmentPurged': true,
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
        pending: json['pending'] as int? ?? 0,
        message: json['message'] as String?,
        parsedAt: json['parsedAt'] == null
            ? null
            : DateTime.parse(json['parsedAt']! as String),
        contentHash: json['contentHash'] as String?,
        attachmentPurged: json['attachmentPurged'] as bool? ?? false,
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
    required BillAttachment attachment,
    required BillSource source,
    required DateTime fetchedAt,
  });

  Future<void> update(InboxBill bill);

  /// 删除解析成功且早于 [before] 的原始附件，保留索引与解析结果。
  /// 返回这次清掉的文件数。
  Future<int> purgeParsedAttachments({required DateTime before});
}
