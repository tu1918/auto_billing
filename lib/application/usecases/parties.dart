import '../../domain/model/op.dart';
import '../../domain/model/party.dart';
import '../session/ledger_session.dart';

/// 往来对象维护：新增、改名、停用与恢复。
/// 对象只用于选择与展示；垫付仍把名称写进 `Borrowed.externalParty`，
/// 因此改名不会回溯已有垫付。
///
/// 对象分方向：待收对象与待还对象各存各的，同名可以各有一个。
final class PartyUseCase {
  const PartyUseCase({required this.session});

  final LedgerSession session;

  PartyBook get book => session.view.parties;

  String _name(String value) {
    final name = value.trim();
    if (name.isEmpty) throw ArgumentError('对象名称不能为空');
    if (name.length > 20) throw ArgumentError('对象名称最多 20 个字');
    return name;
  }

  /// 同一个方向里名字唯一；另一个方向可以有同名对象。
  void _assertUnique(String name, {required PartyKind kind, String? exceptId}) {
    for (final party in book.parties) {
      if (party.id == exceptId) continue;
      if (party.kind != kind) continue;
      if (party.name == name) throw ArgumentError(_duplicateMessage(kind));
    }
  }

  String _duplicateMessage(PartyKind kind) => switch (kind) {
    PartyKind.receivable => '已经有同名待收对象',
    PartyKind.payable => '已经有同名待还对象',
  };

  Future<String> add(
    String name, {
    PartyKind kind = PartyKind.receivable,
    String note = '',
  }) async {
    final trimmed = _name(name);
    _assertUnique(trimmed, kind: kind);
    var created = '';
    await session.run((tx) async {
      tx.append((opId, now) {
        created = opId;
        return PartyAdded(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          partyId: opId,
          name: trimmed,
          partyKind: kind,
          note: note.trim(),
        );
      });
    });
    return created;
  }

  Future<void> rename({
    required String partyId,
    required String name,
    String? note,
  }) async {
    final party = book.byId(partyId);
    if (party == null) throw ArgumentError('对象不存在');
    final trimmed = _name(name);
    _assertUnique(trimmed, kind: party.kind, exceptId: partyId);
    await session.run((tx) async {
      tx.append(
        (opId, now) => PartyRenamed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          partyId: partyId,
          name: trimmed,
          note: note?.trim(),
        ),
      );
    });
  }

  Future<void> setArchived({
    required String partyId,
    required bool archived,
  }) async {
    final party = book.byId(partyId);
    if (party == null) throw ArgumentError('对象不存在');
    await session.run((tx) async {
      tx.append(
        (opId, now) => PartyArchived(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          partyId: partyId,
          archived: archived,
        ),
      );
    });
  }
}
