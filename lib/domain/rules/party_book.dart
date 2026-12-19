import '../model/op.dart';
import '../model/party.dart';

/// 用户 op 合成的往来对象列表；没有 op 时为空，选择器仍可临时新建。
PartyBook partyBookOf(Iterable<Op> decisions) {
  final byId = <String, Party>{};
  for (final op in decisions) {
    switch (op) {
      case PartyAdded():
        byId.putIfAbsent(
          op.partyId,
          () => Party(
            id: op.partyId,
            name: op.name,
            kind: op.partyKind,
            note: op.note,
          ),
        );
      case PartyRenamed():
        final current = byId[op.partyId];
        if (current != null) {
          byId[op.partyId] = current.copyWith(name: op.name, note: op.note);
        }
      case PartyArchived():
        final current = byId[op.partyId];
        if (current != null) {
          byId[op.partyId] = current.copyWith(archived: op.archived);
        }
      default:
        break;
    }
  }
  return PartyBook(parties: byId.values.toList());
}
