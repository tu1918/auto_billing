// lib/domain/model/party.dart

/// 往来对象的方向：待收（对方欠我）与待还（我欠对方）。
///
/// 方向决定这个对象出现在哪一页、哪个选择器里。同一家公司可以两边都有：
/// 京东既是我要收的退款方，也是我要付的货款方。名字在同一个方向内唯一，
/// 两个方向各存各的，互不影响。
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

  /// 这个对象用在哪个方向。旧数据没有这个字段，一律按待收读。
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

  /// 按名称找对象。[kind] 为空时不限方向，命中哪个算哪个。
  Party? byName(String name, {PartyKind? kind}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    for (final party in parties) {
      if (party.name != trimmed) continue;
      if (kind != null && party.kind != kind) continue;
      return party;
    }
    return null;
  }

  /// 某个方向里可以选的对象，不含已停用的。
  List<Party> selectableOf(PartyKind kind) => [
    for (final party in parties)
      if (!party.archived && party.kind == kind) party,
  ];

  /// 全部可以选的对象，不分方向。
  List<Party> get selectable => [
    for (final party in parties)
      if (!party.archived) party,
  ];
}
