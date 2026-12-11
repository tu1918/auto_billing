import 'package:flutter/material.dart';

import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/home_toolbar.dart';
import '../theme/ledger_theme.dart';
import 'ledger_controls.dart';
import 'ledger_glass_card.dart';
import 'ledger_dropdown.dart';

/// 首页右上角工具栏：默认下拉，设置里可切换为平铺。
final class HomeToolbar extends StatelessWidget {
  const HomeToolbar({
    super.key,
    required this.settings,
    required this.onAction,
    this.unreadCount = 0,
  });

  final HomeToolbarSettings settings;
  final ValueChanged<HomeToolbarItem> onAction;
  final int unreadCount;

  static const Map<HomeToolbarItem, String> _labels = {
    HomeToolbarItem.notifications: '通知',
    HomeToolbarItem.themeEdit: '主题编辑',
    HomeToolbarItem.recurring: '本月周期性收支',
    HomeToolbarItem.batch: '批量操作',
  };

  static String labelOf(HomeToolbarItem item) => _labels[item]!;

  static const Map<HomeToolbarItem, IconData> _icons = {
    HomeToolbarItem.notifications: Icons.notifications_outlined,
    HomeToolbarItem.themeEdit: Icons.wallpaper_outlined,
    HomeToolbarItem.recurring: Icons.event_repeat_outlined,
    HomeToolbarItem.batch: Icons.checklist_rtl,
  };

  Widget _icon(HomeToolbarItem item) {
    final showBadge = item == HomeToolbarItem.notifications && unreadCount > 0;
    final icon = Icon(_icons[item]!);
    return showBadge
        ? Badge(
            isLabelVisible: unreadCount > 0,
            label: Text(unreadCount > 99 ? '99+' : '$unreadCount'),
            child: icon,
          )
        : icon;
  }

  PopupMenuEntry<HomeToolbarItem> _menuItem(HomeToolbarItem item) =>
      PopupMenuItem<HomeToolbarItem>(
        key: ValueKey('home-toolbar-item-${item.name}'),
        value: item,
        child: Row(
          children: [
            Icon(_icons[item]!, size: 20),
            const SizedBox(width: 12),
            Expanded(child: Text(_labels[item]!)),
          ],
        ),
      );

  Widget _buildDropdown() {
    return LedgerPopupMenu<HomeToolbarItem>(
      key: const ValueKey('home-toolbar-trigger'),
      tooltip: '工具栏',
      onSelected: (item) => onAction(item),
      icon: Badge(
        isLabelVisible: unreadCount > 0,
        label: Text(unreadCount > 99 ? '99+' : '$unreadCount'),
        child: const Icon(Icons.keyboard_arrow_down_rounded),
      ),
      itemBuilder: (_) => [for (final item in settings.items) _menuItem(item)],
    );
  }

  Widget _buildFlat(BuildContext context) {
    // 手机宽度下一行最多保留三个直达图标，其余进入溢出菜单；
    // 桌面/横屏宽度和项目数不超过三个时全部平铺。
    final width = MediaQuery.sizeOf(context).width;
    final maxDirect = width >= 480
        ? settings.items.length
        : width < 200
        ? 1
        : settings.items.length.clamp(0, 3);
    final direct = settings.items.take(maxDirect);
    final overflow = settings.items.skip(maxDirect);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in direct)
          IconButton(
            key: ValueKey('home-toolbar-flat-${item.name}'),
            tooltip: _labels[item]!,
            onPressed: () => onAction(item),
            icon: _icon(item),
          ),
        if (overflow.isNotEmpty)
          LedgerPopupMenu<HomeToolbarItem>(
            key: const ValueKey('home-toolbar-flat-overflow'),
            tooltip: '更多工具',
            onSelected: (item) => onAction(item),
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
            itemBuilder: (_) => [for (final item in overflow) _menuItem(item)],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return switch (settings.layout) {
      HomeToolbarLayout.dropdown => _buildDropdown(),
      HomeToolbarLayout.flat => _buildFlat(context),
    };
  }
}

/// 设置页里编辑首页右上角工具栏：显隐、顺序与布局。
final class HomeToolbarSettingsCard extends StatefulWidget {
  const HomeToolbarSettingsCard({
    super.key,
    required this.prefs,
    this.onChanged,
  });

  final UiPrefsUseCase prefs;
  final VoidCallback? onChanged;

  @override
  State<HomeToolbarSettingsCard> createState() =>
      _HomeToolbarSettingsCardState();
}

class _HomeToolbarSettingsCardState extends State<HomeToolbarSettingsCard> {
  late HomeToolbarSettings _value = widget.prefs.homeToolbar;
  bool _saving = false;

  List<HomeToolbarItem> get _editorItems {
    final visible = List<HomeToolbarItem>.of(_value.items);
    return [
      ...visible,
      ...HomeToolbarItem.values.where((item) => !visible.contains(item)),
    ];
  }

  Future<void> _save(HomeToolbarSettings value) async {
    if (_saving) return;
    final previous = _value;
    setState(() {
      _saving = true;
      _value = value;
    });
    try {
      await widget.prefs.setHomeToolbar(value);
      widget.onChanged?.call();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('保存工具栏设置失败：$error')));
        setState(() => _value = previous);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toggle(HomeToolbarItem item) {
    final visible = List<HomeToolbarItem>.of(_value.items);
    if (visible.contains(item)) {
      visible.remove(item);
    } else {
      final editor = _editorItems;
      editor.add(item);
      visible
        ..clear()
        ..addAll(
          editor.where(
            (candidate) => candidate == item || visible.contains(candidate),
          ),
        );
    }
    _save(HomeToolbarSettings(items: visible, layout: _value.layout));
  }

  void _move(HomeToolbarItem item, int delta) {
    final editor = _editorItems;
    final index = editor.indexOf(item);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= editor.length) return;
    editor
      ..removeAt(index)
      ..insert(target, item);
    final visible = editor.where(_value.items.contains).toList();
    _save(HomeToolbarSettings(items: visible, layout: _value.layout));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerGlassCard(
      key: const ValueKey('settings-home-toolbar'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('右上角工具栏', style: theme.settingsCardTitle),
            const SizedBox(height: 4),
            Text('控制首页右上角显示哪些工具、顺序与布局', style: theme.settingsCaption),
            const SizedBox(height: 12),
            for (final item in _editorItems) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      HomeToolbar.labelOf(item),
                      style: theme.settingsItemTitle,
                    ),
                  ),
                  IconButton(
                    key: ValueKey('home-toolbar-move-${item.name}-up'),
                    tooltip: '上移',
                    visualDensity: VisualDensity.compact,
                    onPressed: _saving ? null : () => _move(item, -1),
                    icon: const Icon(Icons.keyboard_arrow_up_rounded),
                  ),
                  IconButton(
                    key: ValueKey('home-toolbar-move-${item.name}-down'),
                    tooltip: '下移',
                    visualDensity: VisualDensity.compact,
                    onPressed: _saving ? null : () => _move(item, 1),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
                  Switch(
                    key: ValueKey('home-toolbar-toggle-${item.name}'),
                    value: _value.items.contains(item),
                    onChanged: _saving ? null : (_) => _toggle(item),
                  ),
                ],
              ),
              if (item != _editorItems.last)
                Divider(height: 1, color: theme.colorScheme.outlineVariant),
            ],
            const SizedBox(height: 12),
            Text('显示方式', style: theme.settingsItemTitle),
            const SizedBox(height: 8),
            LedgerSegmentedButton<HomeToolbarLayout>(
              controlKey: const ValueKey('settings-home-toolbar-layout'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: HomeToolbarLayout.dropdown,
                  label: Text(
                    '下拉',
                    key: ValueKey('settings-home-toolbar-layout-dropdown'),
                  ),
                ),
                ButtonSegment(
                  value: HomeToolbarLayout.flat,
                  label: Text(
                    '平铺',
                    key: ValueKey('settings-home-toolbar-layout-flat'),
                  ),
                ),
              ],
              selected: {_value.layout},
              onSelectionChanged: (selection) => _save(
                HomeToolbarSettings(
                  items: _value.items,
                  layout: selection.first,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
