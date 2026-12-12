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
      itemBuilder: (_) => [
        for (final item in settings.menuItems) _menuItem(item),
      ],
    );
  }

  Widget _buildFlat(BuildContext context) {
    // 常驻项直接显示；手机宽度放不下时，放不下的常驻项并入溢出菜单兜底。
    final width = MediaQuery.sizeOf(context).width;
    final maxDirect = width >= 480
        ? settings.pinned.length
        : width < 200
        ? 1
        : settings.pinned.length.clamp(0, 3);
    final direct = settings.pinned.take(maxDirect);
    final overflow = [
      ...settings.pinned.skip(maxDirect),
      ...settings.collapsed,
    ];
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

/// 设置页里编辑首页右上角工具栏：常驻 / 收起 / 不显示三组动作集合。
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

  List<HomeToolbarItem> _bucket(HomeToolbarSlot slot) => switch (slot) {
    HomeToolbarSlot.pinned => _value.pinned,
    HomeToolbarSlot.collapsed => _value.collapsed,
    HomeToolbarSlot.hidden => _value.hidden,
  };

  /// 把 [item] 移到 [slot] 桶末尾；已经在目标桶里时不重排。
  void _moveTo(HomeToolbarItem item, HomeToolbarSlot slot) {
    if (_slotOf(item) == slot) return;
    final next = HomeToolbarSettings(
      pinned: _without(_value.pinned, item),
      collapsed: _without(_value.collapsed, item),
      hidden: _without(_value.hidden, item),
      layout: _value.layout,
    );
    _save(switch (slot) {
      HomeToolbarSlot.pinned => HomeToolbarSettings(
        pinned: [...next.pinned, item],
        collapsed: next.collapsed,
        hidden: next.hidden,
        layout: _value.layout,
      ),
      HomeToolbarSlot.collapsed => HomeToolbarSettings(
        pinned: next.pinned,
        collapsed: [...next.collapsed, item],
        hidden: next.hidden,
        layout: _value.layout,
      ),
      HomeToolbarSlot.hidden => HomeToolbarSettings(
        pinned: next.pinned,
        collapsed: next.collapsed,
        hidden: [...next.hidden, item],
        layout: _value.layout,
      ),
    });
  }

  void _move(HomeToolbarItem item, int delta) {
    final slot = _slotOf(item);
    final bucket = List<HomeToolbarItem>.of(_bucket(slot));
    final index = bucket.indexOf(item);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= bucket.length) return;
    bucket
      ..removeAt(index)
      ..insert(target, item);
    _save(_withBucket(slot, bucket));
  }

  HomeToolbarSettings _withBucket(
    HomeToolbarSlot slot,
    List<HomeToolbarItem> bucket,
  ) => HomeToolbarSettings(
    pinned: slot == HomeToolbarSlot.pinned
        ? bucket
        : _value.pinned,
    collapsed: slot == HomeToolbarSlot.collapsed
        ? bucket
        : _value.collapsed,
    hidden: slot == HomeToolbarSlot.hidden ? bucket : _value.hidden,
    layout: _value.layout,
  );

  HomeToolbarSlot _slotOf(HomeToolbarItem item) {
    if (_value.pinned.contains(item)) return HomeToolbarSlot.pinned;
    if (_value.collapsed.contains(item)) return HomeToolbarSlot.collapsed;
    return HomeToolbarSlot.hidden;
  }

  static List<HomeToolbarItem> _without(
    List<HomeToolbarItem> items,
    HomeToolbarItem item,
  ) => items.where((candidate) => candidate != item).toList();

  static String _slotLabel(HomeToolbarSlot slot) => switch (slot) {
    HomeToolbarSlot.pinned => '常驻',
    HomeToolbarSlot.collapsed => '收起',
    HomeToolbarSlot.hidden => '不显示',
  };

  Widget _section(
    ThemeData theme,
    String title,
    HomeToolbarSlot slot, {
    String? caption,
  }) {
    final bucket = _bucket(slot);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.settingsItemTitle),
        if (caption != null) ...[
          const SizedBox(height: 2),
          Text(caption, style: theme.settingsCaption),
        ],
        const SizedBox(height: 8),
        if (bucket.isEmpty)
          Text('空', style: theme.settingsCaption)
        else
          for (final item in bucket) ...[
            Row(
              children: [
                Expanded(child: Text(HomeToolbar.labelOf(item),
                    style: theme.settingsItemTitle)),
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
                LedgerPopupMenu<HomeToolbarSlot>(
                  key: ValueKey('home-toolbar-slot-${item.name}'),
                  tooltip: _slotLabel(slot),
                  onSelected: (target) {
                    if (target != slot) _moveTo(item, target);
                  },
                  icon: const Icon(Icons.tune, size: 20),
                  itemBuilder: (_) => [
                    for (final target in HomeToolbarSlot.values)
                      PopupMenuItem<HomeToolbarSlot>(
                        key: ValueKey(
                          'home-toolbar-slot-${item.name}-${target.name}',
                        ),
                        value: target,
                        child: Text(_slotLabel(target)),
                      ),
                  ],
                ),
              ],
            ),
            if (item != bucket.last)
              Divider(height: 1, color: theme.colorScheme.outlineVariant),
          ],
        const SizedBox(height: 12),
      ],
    );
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
            Text('常驻的直接显示，收起的放进溢出菜单，不显示的彻底隐藏',
                style: theme.settingsCaption),
            const SizedBox(height: 12),
            _section(theme, '常驻', HomeToolbarSlot.pinned),
            _section(theme, '收起', HomeToolbarSlot.collapsed),
            _section(theme, '不显示', HomeToolbarSlot.hidden),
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
                  pinned: _value.pinned,
                  collapsed: _value.collapsed,
                  hidden: _value.hidden,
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
