import '../parser/registry.dart';
import 'draft.dart';
import 'ledger_view.dart';

/// 导入时留下的流水快照：导入历史要能说清新增 / 合并了哪几笔，
/// 不能依赖这些流水之后是否被改过或删掉。
final class BillArchiveTxn {
  const BillArchiveTxn({
    required this.occurredAt,
    required this.amountCents,
    required this.direction,
    required this.counterparty,
    required this.description,
    this.txnId,
    this.keptSources = const {},
    this.keptTitle = '',
  });

  final DateTime occurredAt;
  final int amountCents;
  final Direction direction;
  final String counterparty;
  final String description;

  /// 新增行：账本里对应的流水 id；合并行：账本里保留的那条流水 id。
  /// 旧记录没有这个字段，只能看明细，不能回跳到流水页。
  final String? txnId;

  /// 合并行：保留那条的来源；新增行与旧记录为空。
  final Set<TxnSource> keptSources;

  /// 合并行：保留那条的标题；新增行与旧记录为空。
  final String keptTitle;

  /// 列表里优先显示对方；没有对方信息时退回说明，避免出现空标题。
  String get title {
    final party = counterparty.trim();
    if (party.isNotEmpty) return party;
    final note = description.trim();
    return note.isEmpty ? '无对方信息' : note;
  }

  Map<String, Object?> toJson() => {
    'occurredAt': occurredAt.toIso8601String(),
    'amountCents': amountCents,
    'direction': direction.name,
    'counterparty': counterparty,
    'description': description,
    if (txnId != null) 'txnId': txnId,
    if (keptSources.isNotEmpty)
      'keptSources': [for (final source in keptSources) source.name],
    if (keptTitle.isNotEmpty) 'keptTitle': keptTitle,
  };

  static BillArchiveTxn? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final rawAt = json['occurredAt'];
    final at = rawAt is String ? DateTime.tryParse(rawAt) : null;
    final cents = json['amountCents'];
    final rawDirection = json['direction'];
    final direction = rawDirection is String
        ? Direction.values.asNameMap()[rawDirection]
        : null;
    if (at == null || cents is! num || direction == null) return null;
    final txnId = json['txnId'];
    final rawKeptSources = json['keptSources'];
    return BillArchiveTxn(
      occurredAt: at,
      amountCents: cents.toInt(),
      direction: direction,
      counterparty: json['counterparty'] as String? ?? '',
      description: json['description'] as String? ?? '',
      txnId: txnId is String && txnId.isNotEmpty ? txnId : null,
      keptSources: rawKeptSources is List
          ? {
              for (final name in rawKeptSources)
                if (name is String) ?TxnSource.values.asNameMap()[name],
            }
          : const {},
      keptTitle: json['keptTitle'] as String? ?? '',
    );
  }
}

/// 一份解析成功后留档的账单：文件名、来源、当时用的解压码与解析结果。
/// 只存元数据与流水快照；原始附件仍由账单收件箱保存。
final class BillArchiveEntry {
  const BillArchiveEntry({
    required this.id,
    required this.fileName,
    required this.source,
    required this.parsedAt,
    this.password,
    this.newTxns = 0,
    this.merged = 0,
    this.newItems = const [],
    this.mergedItems = const [],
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

  /// 这次导入新增 / 合并的流水明细；旧记录只有笔数，明细为空。
  final List<BillArchiveTxn> newItems;
  final List<BillArchiveTxn> mergedItems;

  String get sourceLabel => billSourceLabel(source);

  BillArchiveEntry copyWith({String? password}) => BillArchiveEntry(
    id: id,
    fileName: fileName,
    source: source,
    password: password ?? this.password,
    parsedAt: parsedAt,
    newTxns: newTxns,
    merged: merged,
    newItems: newItems,
    mergedItems: mergedItems,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'fileName': fileName,
    'source': source.name,
    if (password != null) 'password': password,
    'parsedAt': parsedAt.toIso8601String(),
    'newTxns': newTxns,
    'merged': merged,
    if (newItems.isNotEmpty)
      'newItems': [for (final item in newItems) item.toJson()],
    if (mergedItems.isNotEmpty)
      'mergedItems': [for (final item in mergedItems) item.toJson()],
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
      newItems: _items(json['newItems']),
      mergedItems: _items(json['mergedItems']),
    );
  }

  static List<BillArchiveTxn> _items(Object? raw) => raw is List
      ? [for (final item in raw) ?BillArchiveTxn.tryFromJson(item)]
      : const [];
}
