import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../domain/parser/registry.dart';
import '../../ports/bill_inbox.dart';
import '../../ports/mailbox.dart';

/// 把已获取的账单附件落在应用私有目录：
/// `bills/<sha256>.bin` 保存原始压缩包，`bills/index.json` 保存状态。
final class FileBillInbox implements BillInbox {
  FileBillInbox({required Directory directory})
    : _directory = directory,
      _indexFile = File('${directory.path}${Platform.pathSeparator}index.json');

  final Directory _directory;
  final File _indexFile;
  final Map<String, InboxBill> _bills = {};
  Future<void>? _loading;

  Future<void> _ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    await _directory.create(recursive: true);
    if (!await _indexFile.exists()) return;
    try {
      final raw = jsonDecode(await _indexFile.readAsString());
      if (raw is! List) return;
      for (final entry in raw) {
        if (entry is! Map) continue;
        final bill = InboxBill.tryFromJson(
          entry.map((key, value) => MapEntry(key! as String, value)),
        );
        if (bill != null) _bills[bill.id] = bill;
      }
    } catch (_) {
      // 索引损坏时按空收件箱处理；已落盘的附件仍留在目录里。
    }
  }

  String _idOf(String messageId, String fileName) =>
      sha256.convert(utf8.encode('$messageId\u0000$fileName')).toString();

  File _fileOf(String id) =>
      File('${_directory.path}${Platform.pathSeparator}$id.bin');

  @override
  Future<List<InboxBill>> list() async {
    await _ensureLoaded();
    final bills = _bills.values.toList()
      ..sort((a, b) {
        final byFetched = b.fetchedAt.compareTo(a.fetchedAt);
        return byFetched != 0 ? byFetched : a.fileName.compareTo(b.fileName);
      });
    return bills;
  }

  @override
  Future<InboxBill?> find(String id) async {
    await _ensureLoaded();
    return _bills[id];
  }

  @override
  Future<List<int>?> read(String id) async {
    await _ensureLoaded();
    final file = _fileOf(id);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<bool> contains({
    required String messageId,
    required String fileName,
  }) async {
    await _ensureLoaded();
    return _bills.containsKey(_idOf(messageId, fileName));
  }

  @override
  Future<InboxBill> save({
    required MailAttachment attachment,
    required BillSource source,
    required DateTime fetchedAt,
  }) async {
    await _ensureLoaded();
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
    await _fileOf(id).writeAsBytes(attachment.bytes, flush: true);
    _bills[id] = bill;
    await _writeIndex();
    return bill;
  }

  @override
  Future<void> update(InboxBill bill) async {
    await _ensureLoaded();
    _bills[bill.id] = bill;
    await _writeIndex();
  }

  @override
  Future<int> purgeParsedAttachments({required DateTime before}) async {
    await _ensureLoaded();
    var purged = 0;
    for (final bill in _bills.values.toList()) {
      if (!bill.isParsed || bill.attachmentPurged) continue;
      final parsedAt = bill.parsedAt ?? bill.fetchedAt;
      if (!parsedAt.isBefore(before)) continue;
      final file = _fileOf(bill.id);
      if (await file.exists()) await file.delete();
      _bills[bill.id] = bill.copyWith(
        attachmentPurged: true,
        message: '原始附件已按保留期清理',
      );
      purged++;
    }
    if (purged > 0) await _writeIndex();
    return purged;
  }

  Future<void> _writeIndex() async {
    await _directory.create(recursive: true);
    final payload = jsonEncode([
      for (final bill in _bills.values) bill.toJson(),
    ]);
    final tmp = File('${_indexFile.path}.tmp');
    await tmp.writeAsString(payload, flush: true);
    try {
      await tmp.rename(_indexFile.path);
    } on FileSystemException {
      if (await _indexFile.exists()) await _indexFile.delete();
      await tmp.rename(_indexFile.path);
    }
  }
}
