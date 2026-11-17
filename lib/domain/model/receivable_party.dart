/// 待收对象（公司、保险、个人）。这里只维护可复用的名称；
/// 垫付记录仍以字符串保存对象名，旧数据无需迁移。
final class ReceivableParty {
  const ReceivableParty({
    required this.id,
    required this.name,
    this.note = '',
    this.archived = false,
  });

  final String id;
  final String name;

  /// 别称 / 备注，只在选择器里帮助搜索。
  final String note;

  /// 停用只从选择器隐藏，已有未结清垫付照常显示。
  final bool archived;

  ReceivableParty copyWith({String? name, String? note, bool? archived}) =>
      ReceivableParty(
        id: id,
        name: name ?? this.name,
        note: note ?? this.note,
        archived: archived ?? this.archived,
      );
}

/// 内置为空 + 用户 op 合成后的待收对象列表。
final class PartyBook {
  const PartyBook({this.parties = const []});

  static const empty = PartyBook();

  final List<ReceivableParty> parties;

  ReceivableParty? byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final party in parties) {
      if (party.id == id) return party;
    }
    return null;
  }

  ReceivableParty? byName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    for (final party in parties) {
      if (party.name == trimmed) return party;
    }
    return null;
  }

  List<ReceivableParty> get selectable => [
    for (final party in parties)
      if (!party.archived) party,
  ];
}
