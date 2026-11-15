import '../parser/registry.dart';

/// 一份解析成功后留档的账单：文件名、来源、当时用的解压码与解析结果。
/// 只存元数据；原始附件仍由账单收件箱保存。
final class BillArchiveEntry {
  const BillArchiveEntry({
    required this.id,
    required this.fileName,
    required this.source,
    required this.parsedAt,
    this.password,
    this.newTxns = 0,
    this.merged = 0,
  });

  /// 与收件箱账单同 id；同一份账单重复解析时按它覆盖。
  final String id;
  final String fileName;
  final BillSource source;

  /// 成功打开压缩包用的码；未加密或无码的账单为空。
  final String? password;
  final DateTime parsedAt;
  final int newTxns;
  final int merged;

  String get sourceLabel => billSourceLabel(source);

  BillArchiveEntry copyWith({String? password}) => BillArchiveEntry(
    id: id,
    fileName: fileName,
    source: source,
    password: password ?? this.password,
    parsedAt: parsedAt,
    newTxns: newTxns,
    merged: merged,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'fileName': fileName,
    'source': source.name,
    if (password != null) 'password': password,
    'parsedAt': parsedAt.toIso8601String(),
    'newTxns': newTxns,
    'merged': merged,
  };

  static BillArchiveEntry? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final fileName = json['fileName'];
    final source = json['source'];
    final parsedAt = json['parsedAt'];
    if (id is! String || id.isEmpty) return null;
    if (fileName is! String || fileName.isEmpty) return null;
    if (source is! String) return null;
    final kind = BillSource.values.asNameMap()[source];
    if (kind == null) return null;
    final at = parsedAt is String ? DateTime.tryParse(parsedAt) : null;
    if (at == null) return null;
    final password = json['password'];
    return BillArchiveEntry(
      id: id,
      fileName: fileName,
      source: kind,
      password: password is String && password.isNotEmpty ? password : null,
      parsedAt: at,
      newTxns: (json['newTxns'] as num?)?.toInt() ?? 0,
      merged: (json['merged'] as num?)?.toInt() ?? 0,
    );
  }
}
