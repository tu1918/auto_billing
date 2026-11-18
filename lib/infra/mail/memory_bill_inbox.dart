import 'package:crypto/crypto.dart';

import '../../domain/parser/registry.dart';
import '../../ports/bill_inbox.dart';
import '../../ports/mailbox.dart';

/// 测试与降级场景用的内存收件箱，语义与 FileBillInbox 一致。
final class MemoryBillInbox implements BillInbox {
  final Map<String, InboxBill> _bills = {};
  final Map<String, List<int>> _bytes = {};

  String _idOf(String messageId, String fileName) =>
      '$messageId\u0000$fileName';

  @override
  Future<List<InboxBill>> list() async => _bills.values.toList()
    ..sort((a, b) {
      final byFetched = b.fetchedAt.compareTo(a.fetchedAt);
      return byFetched != 0 ? byFetched : a.fileName.compareTo(b.fileName);
    });

  @override
  Future<InboxBill?> find(String id) async => _bills[id];

  @override
  Future<List<int>?> read(String id) async => _bytes[id];

  @override
  Future<bool> contains({
    required String messageId,
    required String fileName,
  }) async => _bills.containsKey(_idOf(messageId, fileName));

  @override
  Future<InboxBill> save({
    required MailAttachment attachment,
    required BillSource source,
    required DateTime fetchedAt,
  }) async {
    final id = _idOf(attachment.messageId, attachment.fileName);
    final existing = _bills[id];
    if (existing != null) return existing;

    final bill = InboxBill(
      id: id,
      messageId: attachment.messageId,
      subject: attachment.subject,
      receivedAt: attachment.receivedAt,
      fetchedAt: fetchedAt,
      fileName: attachment.fileName,
      source: source,
      sizeBytes: attachment.bytes.length,
      contentHash: sha256.convert(attachment.bytes).toString(),
    );
    _bytes[id] = attachment.bytes;
    _bills[id] = bill;
    return bill;
  }

  @override
  Future<void> update(InboxBill bill) async {
    _bills[bill.id] = bill;
  }

  @override
  Future<int> purgeParsedAttachments({required DateTime before}) async {
    var purged = 0;
    for (final bill in _bills.values.toList()) {
      if (!bill.isParsed || bill.attachmentPurged) continue;
      final parsedAt = bill.parsedAt ?? bill.fetchedAt;
      if (!parsedAt.isBefore(before)) continue;
      _bytes.remove(bill.id);
      _bills[bill.id] = bill.copyWith(
        attachmentPurged: true,
        message: '原始附件已按保留期清理',
      );
      purged++;
    }
    return purged;
  }
}
