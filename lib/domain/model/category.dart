/// 收支类目：大类下挂小类，小类可以继续挂，但 UI 只展示两层。
/// 类目只回答「钱花在哪」，与账单类型（普通收支 / 资金流转 / 垫付）
/// 和统计口径互不替代。
enum CategoryKind { expense, income }

/// 自动归类的来源，用来在详情里解释「这个类目是怎么来的」。
enum CategorySource { none, bill, keyword, merchant, user }

final class Category {
  const Category({
    required this.id,
    required this.name,
    required this.kind,
    this.parentId,
    this.builtIn = false,
    this.archived = false,
    this.iconKey,
  });

  final String id;
  final String name;
  final CategoryKind kind;
  final String? parentId;

  /// 内置类目来自代码；用户新增的类目由 `CategoryAdded` op 落库。
  final bool builtIn;

  /// 停用是软删除：历史流水继续显示原名，选择器不再提供。
  final bool archived;

  /// 用户自选图标 key（见 `lib/ui/category_visuals.dart`）。
  /// 为空表示按类目名 / 收支方向取默认图标。
  final String? iconKey;

  Category copyWith({String? name, bool? archived, Object? iconKey = _keep}) =>
      Category(
        id: id,
        name: name ?? this.name,
        kind: kind,
        parentId: parentId,
        builtIn: builtIn,
        archived: archived ?? this.archived,
        iconKey: identical(iconKey, _keep) ? this.iconKey : iconKey as String?,
      );
}

/// copyWith 的缺省哨兵：区分「不改 iconKey」与「把 iconKey 清回 null」。
const Object _keep = Object();

/// 内置类目 + 用户 op 合成后的只读类目树。
final class CategoryTree {
  const CategoryTree({this.nodes = const []});

  static const empty = CategoryTree();

  final List<Category> nodes;

  Category? byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final node in nodes) {
      if (node.id == id) return node;
    }
    return null;
  }

  /// 自己或任一祖先被停用，都视为不可选。
  bool isArchived(String? id) {
    var current = byId(id);
    final seen = <String>{};
    while (current != null) {
      if (current.archived) return true;
      final parentId = current.parentId;
      if (parentId == null || !seen.add(current.id)) return false;
      current = byId(parentId);
    }
    return false;
  }

  bool isSelectable(String? id) => byId(id) != null && !isArchived(id);

  List<Category> rootsOf(CategoryKind kind, {bool includeArchived = false}) => [
    for (final node in nodes)
      if (node.kind == kind &&
          node.parentId == null &&
          (includeArchived || !isArchived(node.id)))
        node,
  ];

  List<Category> childrenOf(String parentId, {bool includeArchived = false}) =>
      [
        for (final node in nodes)
          if (node.parentId == parentId &&
              (includeArchived || !isArchived(node.id)))
            node,
      ];

  List<Category> selectableOf(CategoryKind kind) => [
    for (final node in nodes)
      if (node.kind == kind && !isArchived(node.id)) node,
  ];

  /// 自身带停用标记的节点；父级停用的子节点不重复列出，恢复父级即可。
  List<Category> archivedOf(CategoryKind kind) => [
    for (final node in nodes)
      if (node.kind == kind && node.archived) node,
  ];

  /// `餐饮 / 午餐`。未知 id 返回 null，由调用方显示「未分类」。
  String? pathOf(String? id) {
    final leaf = byId(id);
    if (leaf == null) return null;
    final parts = <String>[];
    var current = leaf;
    final seen = <String>{};
    while (true) {
      parts.add(current.name);
      final parentId = current.parentId;
      if (parentId == null) break;
      if (!seen.add(current.id)) break;
      final parent = byId(parentId);
      if (parent == null) break;
      current = parent;
    }
    return parts.reversed.join(' / ');
  }
}
