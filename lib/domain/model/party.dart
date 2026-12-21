// lib/domain/model/party.dart

/// 往来对象的历史方向字段。
///
/// 对象创建时不再区分待收 / 待还：方向由名下欠条的净金额正负动态决定
/// （见 `derive_party_positions.dart`）。这个枚举只保留在 op 存储里兼容
/// 旧数据；新写入一律是 [receivable]，读取时不参与任何分组。
enum PartyKind { receivable, payable }

/// 往来对象（公司、保险、个人）。这里只维护可复用的名称；
/// 垫付记录仍以字符串保存对象名，旧数据无需迁移。
final class Party {
  const Party({
    required this.id,
    required this.name,
    this.kind = PartyKind.receivable,
    this.note = '',
    this.archived = false,
  });

  final String id;
  final String name;

  /// 历史方向字段，只为兼容旧 op 数据保留；展示与分组一律按净额推导。
  final PartyKind kind;

  /// 别称 / 备注，只在选择器里帮助搜索。
  final String note;

  /// 停用只从选择器隐藏，已有未结清垫付照常显示。
  final bool archived;

  Party copyWith({String? name, String? note, bool? archived}) => Party(
    id: id,
    name: name ?? this.name,
    kind: kind,
    note: note ?? this.note,
    archived: archived ?? this.archived,
  );
}

/// 内置为空 + 用户 op 合成后的往来对象列表。
final class PartyBook {
  const PartyBook({this.parties = const []});

  static const empty = PartyBook();

  final List<Party> parties;

  Party? byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final party in parties) {
      if (party.id == id) return party;
    }
    return null;
  }

  /// 按名称找对象。名称全局唯一，不再按方向区分。
  Party? byName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    for (final party in parties) {
      if (party.name != trimmed) continue;
      return party;
    }
    return null;
  }

  /// 全部可以选的对象，不分方向。
  List<Party> get selectable => [
    for (final party in parties)
      if (!party.archived) party,
  ];
}
