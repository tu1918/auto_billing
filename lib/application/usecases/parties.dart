import '../../domain/model/op.dart';
import '../../domain/model/party.dart';
import '../session/ledger_session.dart';

/// 往来对象维护：新增、改名、停用与恢复。
/// 对象只用于选择与展示；垫付仍把名称写进 `Borrowed.externalParty`，
/// 因此改名不会回溯已有垫付。
///
/// 对象不分方向：待收还是待还由名下欠条的净金额正负动态决定
/// （见 `derive_party_positions.dart`），名称全局唯一。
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

  /// 名字全局唯一：一个对象只有一个名字，待收待还都在同一条上。
  void _assertUnique(String name, {String? exceptId}) {
    for (final party in book.parties) {
      if (party.id == exceptId) continue;
      if (party.name == name) throw ArgumentError('已经有同名往来对象');
    }
  }

  Future<String> add(String name, {String note = ''}) async {
    final trimmed = _name(name);
    _assertUnique(trimmed);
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
          // 方向字段只为兼容旧 op 格式保留；新数据一律写 receivable，
          // 读取时不参与任何分组。
          partyKind: PartyKind.receivable,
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
    _assertUnique(trimmed, exceptId: partyId);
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
