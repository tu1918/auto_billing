/// 首页右上角工具栏的项。
enum HomeToolbarItem { notifications, themeEdit, recurring, batch }

/// 首页右上角工具栏的显示方式。
enum HomeToolbarLayout { dropdown, flat }

/// 工具栏可见项、顺序与布局。
///
/// 配置只保存用户当前选择；这里不补齐隐藏项，避免设置页与首页出现两份顺序。
final class HomeToolbarSettings {
  const HomeToolbarSettings({
    required this.items,
    this.layout = HomeToolbarLayout.dropdown,
  });

  static const HomeToolbarSettings defaultSettings = HomeToolbarSettings(
    items: HomeToolbarItem.values,
    layout: HomeToolbarLayout.dropdown,
  );

  final List<HomeToolbarItem> items;
  final HomeToolbarLayout layout;

  Map<String, Object?> toJson() => {
    'items': [for (final item in items) item.name],
    'layout': layout.name,
  };

  factory HomeToolbarSettings.fromJson(Map<String, Object?> json) {
    final names = json['items'];
    final itemByName = HomeToolbarItem.values.asNameMap();
    final layoutName = json['layout'];
    final items = <HomeToolbarItem>[];
    if (names is List) {
      for (final name in names) {
        final item = name is String ? itemByName[name] : null;
        if (item != null && !items.contains(item)) items.add(item);
      }
    }
    if (items.isEmpty) return defaultSettings;
    final layout = layoutName is String
        ? HomeToolbarLayout.values.asNameMap()[layoutName] ??
              HomeToolbarLayout.dropdown
        : HomeToolbarLayout.dropdown;
    return HomeToolbarSettings(items: List.unmodifiable(items), layout: layout);
  }

  @override
  bool operator ==(Object other) =>
      other is HomeToolbarSettings &&
      other.items.length == items.length &&
      other.layout == layout &&
      [
        for (var index = 0; index < items.length; index++)
          items[index] == other.items[index],
      ].every((matched) => matched);

  @override
  int get hashCode => Object.hash(Object.hashAll(items), layout);
}
