/// 首页右上角工具栏的项。
enum HomeToolbarItem { notifications, themeEdit, recurring, batch }

/// 首页右上角工具栏的显示方式。
enum HomeToolbarLayout { dropdown, flat }

/// 单个工具项的位置：常驻直接显示，收起进溢出菜单，不显示则彻底隐藏。
enum HomeToolbarSlot { pinned, collapsed, hidden }

/// 工具栏动作集合：按常驻 / 收起 / 不显示三组分桶，桶内各自保序。
///
/// 配置只保存用户当前选择；这里不补齐缺失项，避免设置页与首页出现两份顺序。
final class HomeToolbarSettings {
  const HomeToolbarSettings({
    this.pinned = const [],
    this.collapsed = const [],
    this.hidden = const [],
    this.layout = HomeToolbarLayout.dropdown,
  });

  static const HomeToolbarSettings defaultSettings = HomeToolbarSettings(
    collapsed: HomeToolbarItem.values,
  );

  /// 常驻：平铺布局下直接显示的动作，顺序即显示顺序。
  final List<HomeToolbarItem> pinned;

  /// 收起：溢出菜单里的动作，顺序即菜单顺序。
  final List<HomeToolbarItem> collapsed;

  /// 不显示：完全不渲染的动作。
  final List<HomeToolbarItem> hidden;

  final HomeToolbarLayout layout;

  /// 下拉布局 / 溢出菜单的合并顺序：常驻在前，收起在后，隐藏不出现。
  List<HomeToolbarItem> get menuItems => [...pinned, ...collapsed];

  Map<String, Object?> toJson() => {
    'pinned': [for (final item in pinned) item.name],
    'collapsed': [for (final item in collapsed) item.name],
    'hidden': [for (final item in hidden) item.name],
    'layout': layout.name,
  };

  factory HomeToolbarSettings.fromJson(Map<String, Object?> json) {
    final itemByName = HomeToolbarItem.values.asNameMap();
    List<HomeToolbarItem> read(Object? names) {
      final items = <HomeToolbarItem>[];
      if (names is List) {
        for (final name in names) {
          final item = name is String ? itemByName[name] : null;
          if (item != null && !items.contains(item)) items.add(item);
        }
      }
      return items;
    }

    var pinned = read(json['pinned']);
    var collapsed = read(json['collapsed']);
    var hidden = read(json['hidden']);
    if (pinned.isEmpty && collapsed.isEmpty && hidden.isEmpty) {
      // 旧版只存一份可见 items：当作常驻迁移，平铺布局行为不变。
      pinned = read(json['items']);
    }
    // 同一项只能落在一个桶里，后读到的桶丢弃重复。
    collapsed = collapsed.where((item) => !pinned.contains(item)).toList();
    hidden = hidden
        .where((item) => !pinned.contains(item) && !collapsed.contains(item))
        .toList();
    final layoutName = json['layout'];
    final layout = layoutName is String
        ? HomeToolbarLayout.values.asNameMap()[layoutName] ??
              HomeToolbarLayout.dropdown
        : HomeToolbarLayout.dropdown;
    if (pinned.isEmpty && collapsed.isEmpty && hidden.isEmpty) {
      return defaultSettings;
    }
    return HomeToolbarSettings(
      pinned: List.unmodifiable(pinned),
      collapsed: List.unmodifiable(collapsed),
      hidden: List.unmodifiable(hidden),
      layout: layout,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HomeToolbarSettings &&
      other.layout == layout &&
      _sameOrder(other.pinned, pinned) &&
      _sameOrder(other.collapsed, collapsed) &&
      _sameOrder(other.hidden, hidden);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(pinned),
    Object.hashAll(collapsed),
    Object.hashAll(hidden),
    layout,
  );

  static bool _sameOrder(List<HomeToolbarItem> a, List<HomeToolbarItem> b) =>
      a.length == b.length &&
      [
        for (var index = 0; index < a.length; index++)
          a[index] == b[index],
      ].every((matched) => matched);
}
