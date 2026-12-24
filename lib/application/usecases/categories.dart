import '../../domain/model/category.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 类目维护：新增大类 / 小类、改名、停用与恢复。
/// 内置类目也在 op 层覆盖，派生层合成后统一读 `session.view.categories`。
final class CategoryUseCase {
  const CategoryUseCase({required this.session});

  final LedgerSession session;

  CategoryTree get tree => session.view.categories;

  String _name(String value) {
    final name = value.trim();
    if (name.isEmpty) throw ArgumentError('类目名称不能为空');
    if (name.length > 12) throw ArgumentError('类目名称最多 12 个字');
    return name;
  }

  void _assertSiblingUnique({
    required String? parentId,
    required CategoryKind kind,
    required String name,
    String? exceptId,
  }) {
    for (final node in tree.nodes) {
      if (node.id == exceptId) continue;
      if (node.parentId != parentId || node.kind != kind) continue;
      if (node.name == name) throw ArgumentError('同级已经有同名类目');
    }
  }

  Future<String> addRoot({
    required CategoryKind kind,
    required String name,
    String? iconKey,
  }) async {
    final trimmed = _name(name);
    final icon = _iconKey(iconKey);
    _assertSiblingUnique(parentId: null, kind: kind, name: trimmed);
    var created = '';
    await session.run((tx) async {
      tx.append((opId, now) {
        created = opId;
        return CategoryAdded(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          categoryId: opId,
          name: trimmed,
          parentId: null,
          categoryKind: kind,
          iconKey: icon,
        );
      });
    });
    return created;
  }

  Future<String> addChild({
    required String parentId,
    required String name,
    String? iconKey,
  }) async {
    final parent = tree.byId(parentId);
    if (parent == null) throw ArgumentError('上级类目不存在');
    if (tree.isArchived(parentId)) throw ArgumentError('上级类目已停用');
    if (parent.parentId != null) throw ArgumentError('最多两级类目');
    final trimmed = _name(name);
    final icon = _iconKey(iconKey);
    _assertSiblingUnique(parentId: parentId, kind: parent.kind, name: trimmed);
    var created = '';
    await session.run((tx) async {
      tx.append((opId, now) {
        created = opId;
        return CategoryAdded(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          categoryId: opId,
          name: trimmed,
          parentId: parentId,
          categoryKind: parent.kind,
          iconKey: icon,
        );
      });
    });
    return created;
  }

  Future<void> rename({
    required String categoryId,
    required String name,
  }) async {
    final category = tree.byId(categoryId);
    if (category == null) throw ArgumentError('类目不存在');
    final trimmed = _name(name);
    _assertSiblingUnique(
      parentId: category.parentId,
      kind: category.kind,
      name: trimmed,
      exceptId: categoryId,
    );
    await session.run((tx) async {
      tx.append(
        (opId, now) => CategoryRenamed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          categoryId: categoryId,
          name: trimmed,
        ),
      );
    });
  }

  Future<void> setArchived({
    required String categoryId,
    required bool archived,
  }) async {
    final category = tree.byId(categoryId);
    if (category == null) throw ArgumentError('类目不存在');
    if (!archived) {
      final parentId = category.parentId;
      if (parentId != null && tree.isArchived(parentId)) {
        throw ArgumentError('先恢复上级类目');
      }
    }
    await session.run((tx) async {
      tx.append(
        (opId, now) => CategoryArchived(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          categoryId: categoryId,
          archived: archived,
        ),
      );
    });

  }
  /// 换图标；传 null 恢复按类目名取默认图标。
  Future<void> setIcon({
    required String categoryId,
    required String? iconKey,
  }) async {
    final category = tree.byId(categoryId);
    if (category == null) throw ArgumentError('类目不存在');
    final icon = _iconKey(iconKey);
    if (icon == category.iconKey) return;
    await session.run((tx) async {
      tx.append(
        (opId, now) => CategoryIconChanged(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          categoryId: categoryId,
          iconKey: icon,
        ),
      );
    });
  }
}

String? _iconKey(String? value) {
  final key = value?.trim();
  if (key == null || key.isEmpty) return null;
  if (key.length > 40) throw ArgumentError('图标标识过长');
  return key;
}
