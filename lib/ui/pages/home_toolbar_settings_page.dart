import 'package:flutter/material.dart';

import '../../application/usecases/ui_prefs.dart';
import '../../domain/model/home_toolbar.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/home_toolbar.dart';

/// 右上角工具栏编辑页：展示全部动作，可拖拽修改显示状态与顺序。
///
/// 修改立即生效；旧配置缺漏的动作按不显示处理。
final class HomeToolbarSettingsPage extends StatefulWidget {
  const HomeToolbarSettingsPage({super.key, required this.prefs, this.onSaved});

  final UiPrefsUseCase prefs;

  /// 每次修改落盘后回调，通知使用方刷新。
  final VoidCallback? onSaved;

  @override
  State<HomeToolbarSettingsPage> createState() =>
      _HomeToolbarSettingsPageState();
}

class _HomeToolbarSettingsPageState extends State<HomeToolbarSettingsPage> {
  static const int _maxPinned = HomeToolbar.maxPinned;
  static const int _maxCollapsed = HomeToolbar.maxCollapsed;
  late HomeToolbarSettings _value = widget.prefs.homeToolbar;
  static const double _itemHeight = 58;
  final Map<HomeToolbarSlot, GlobalKey> _bucketKeys = {
    for (final slot in HomeToolbarSlot.values) slot: GlobalKey(),
  };
  HomeToolbarItem? _draggingItem;
  HomeToolbarSlot? _dropSlot;
  int? _dropIndex;

  /// 串行落盘：拖拽可能连续触发，保证最后一次写入不会被旧值覆盖。
  Future<void> _queue = Future<void>.value();

  void _save(HomeToolbarSettings value) {
    final previous = _value;
    setState(() => _value = value);
    final prefs = widget.prefs;
    final onSaved = widget.onSaved;
    _queue = _queue
        .then((_) async {
          await prefs.setHomeToolbar(value);
          onSaved?.call();
        })
        .catchError((Object error) {
          if (mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(content: Text('保存工具栏设置失败：$error')));
            setState(() => _value = previous);
          }
        });
  }

  List<HomeToolbarItem> _bucket(HomeToolbarSlot slot) {
    final bucket = switch (slot) {
      HomeToolbarSlot.pinned => _value.pinned,
      HomeToolbarSlot.collapsed => _value.collapsed,
      HomeToolbarSlot.hidden => _value.hidden,
    };
    if (slot != HomeToolbarSlot.hidden) return bucket;
    // 旧配置可能少存项；编辑页必须列出全部动作，缺省的按不显示展示。
    final assigned = {..._value.pinned, ..._value.collapsed, ..._value.hidden};
    return [
      ...bucket,
      for (final item in HomeToolbarItem.values)
        if (!assigned.contains(item)) item,
    ];
  }

  HomeToolbarSettings _withBucket(
    HomeToolbarSlot slot,
    List<HomeToolbarItem> bucket,
  ) => HomeToolbarSettings(
    pinned: slot == HomeToolbarSlot.pinned ? bucket : _value.pinned,
    collapsed: slot == HomeToolbarSlot.collapsed ? bucket : _value.collapsed,
    hidden: slot == HomeToolbarSlot.hidden ? bucket : _value.hidden,
  );

  int? _capacityFor(HomeToolbarSlot slot) => switch (slot) {
    HomeToolbarSlot.pinned => _maxPinned,
    HomeToolbarSlot.collapsed => _maxCollapsed,
    HomeToolbarSlot.hidden => null,
  };

  bool _canAccept(HomeToolbarItem item, HomeToolbarSlot slot) {
    final capacity = _capacityFor(slot);
    if (capacity == null) return true;
    final currentCount = _bucket(slot)
        .where((candidate) => candidate != item)
        .length;
    return currentCount < capacity;
  }

  String _capacityMessage(HomeToolbarSlot slot) => switch (slot) {
    HomeToolbarSlot.pinned => '常驻最多放 $_maxPinned 个',
    HomeToolbarSlot.collapsed => '收起最多放 $_maxCollapsed 个',
    HomeToolbarSlot.hidden => '不显示数量不限',
  };

  HomeToolbarSlot _slotOf(HomeToolbarItem item) {
    if (_value.pinned.contains(item)) return HomeToolbarSlot.pinned;
    if (_value.collapsed.contains(item)) return HomeToolbarSlot.collapsed;
    return HomeToolbarSlot.hidden;
  }

  void _dragStarted(HomeToolbarItem item) {
    final slot = _slotOf(item);
    final index = _bucket(slot).indexOf(item);
    final visibleCount = _bucket(slot)
        .where((candidate) => candidate != item)
        .length;
    setState(() {
      _draggingItem = item;
      _dropSlot = slot;
      _dropIndex = index.clamp(0, visibleCount);
    });
  }

  void _dropTargetChanged(
    HomeToolbarSlot slot,
    Offset globalOffset,
    int maxIndex,
  ) {
    if (_draggingItem == null) return;
    final renderObject = _bucketKeys[slot]?.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final local = renderObject.globalToLocal(globalOffset);
    final index = (local.dy / _itemHeight + 0.5).floor().clamp(0, maxIndex);
    if (_dropSlot == slot && _dropIndex == index) return;
    setState(() {
      _dropSlot = slot;
      _dropIndex = index;
    });
  }

  void _dragEnded() {
    setState(() {
      _draggingItem = null;
      _dropSlot = null;
      _dropIndex = null;
    });
  }

  /// 拖到目标位置。落在工具项上时插到它前面；落在桶空白处时插到末尾。
  void _moveTo(HomeToolbarItem item, HomeToolbarSlot slot, int targetIndex) {
    if (!_canAccept(item, slot)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(_capacityMessage(slot))));
      _dragEnded();
      return;
    }
    _dragEnded();
    if (_slotOf(item) == slot) {
      final bucket = List<HomeToolbarItem>.of(_bucket(slot));
      bucket.remove(item);
      targetIndex = targetIndex.clamp(0, bucket.length);
      bucket.insert(targetIndex, item);
      _save(_withBucket(slot, bucket));
      return;
    }

    final cleaned = HomeToolbarSettings(
      pinned: _without(_value.pinned, item),
      collapsed: _without(_value.collapsed, item),
      hidden: _without(_value.hidden, item),
    );
    final targetBucket = switch (slot) {
      HomeToolbarSlot.pinned => _inserted(cleaned.pinned, item, targetIndex),
      HomeToolbarSlot.collapsed => _inserted(
        cleaned.collapsed,
        item,
        targetIndex,
      ),
      HomeToolbarSlot.hidden => _inserted(cleaned.hidden, item, targetIndex),
    };
    final next = switch (slot) {
      HomeToolbarSlot.pinned => HomeToolbarSettings(
        pinned: targetBucket,
        collapsed: cleaned.collapsed,
        hidden: cleaned.hidden,
      ),
      HomeToolbarSlot.collapsed => HomeToolbarSettings(
        pinned: cleaned.pinned,
        collapsed: targetBucket,
        hidden: cleaned.hidden,
      ),
      HomeToolbarSlot.hidden => HomeToolbarSettings(
        pinned: cleaned.pinned,
        collapsed: cleaned.collapsed,
        hidden: targetBucket,
      ),
    };
    _save(next);
  }

  List<HomeToolbarItem> _inserted(
    List<HomeToolbarItem> bucket,
    HomeToolbarItem item,
    int targetIndex,
  ) {
    final next = List<HomeToolbarItem>.of(bucket);
    targetIndex = targetIndex.clamp(0, next.length);
    return next..insert(targetIndex, item);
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

  Widget _itemTile(HomeToolbarItem item) {
    return LongPressDraggable<HomeToolbarItem>(
      key: ValueKey('home-toolbar-drag-${item.name}'),
      data: item,
      onDragStarted: () => _dragStarted(item),
      onDragEnd: (_) => _dragEnded(),
      feedback: IgnorePointer(
        child: Material(
          color: Colors.transparent,
          child: _DragTile(
            label: HomeToolbar.labelOf(item),
            icon: HomeToolbar.iconOf(item),
          ),
        ),
      ),
      childWhenDragging: const SizedBox.shrink(),
      child: _ItemTileContent(item: item),
    );
  }

  Widget _dropPlaceholder(ThemeData theme) {
    final item = _draggingItem;
    if (item == null) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('home-toolbar-drop-placeholder'),
      height: _itemHeight,
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.05),
        borderRadius: context.ledgerShapes.chipRadius,
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.22),
          strokeAlign: BorderSide.strokeAlignInside,
        ),
      ),
      child: Row(
        children: [
          const SizedBox(width: 10),
          Icon(
            HomeToolbar.iconOf(item),
            size: 20,
            color: theme.colorScheme.primary.withValues(alpha: 0.28),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              HomeToolbar.labelOf(item),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.settingsItemTitle?.copyWith(
                color: theme.colorScheme.primary.withValues(alpha: 0.28),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionCard(ThemeData theme, HomeToolbarSlot slot) {
    final items = _bucket(slot);
    final visibleItems = items
        .where((item) => item != _draggingItem)
        .toList(growable: false);
    final placeholderIndex = _draggingItem == null || _dropSlot != slot
        ? null
        : _dropIndex?.clamp(0, visibleItems.length);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LedgerGlassCard(
        child: DragTarget<HomeToolbarItem>(
          key: ValueKey('home-toolbar-bucket-${slot.name}'),
          onWillAcceptWithDetails: (_) => true,
          onMove: (details) =>
              _dropTargetChanged(slot, details.offset, visibleItems.length),
          onAcceptWithDetails: (details) {
            _moveTo(details.data, slot, _dropIndex ?? 0);
          },
          builder: (context, candidates, _) {
            return Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _slotLabel(slot),
                            style: theme.settingsCardTitle,
                          ),
                        ),
                        if (_capacityFor(slot) case final capacity?)
                          Text(
                            '${items.length} / $capacity',
                            style: theme.settingsCaption,
                          ),
                      ],
                    ),
                  ),
                  if (visibleItems.isEmpty)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      key: _bucketKeys[slot],
                      width: double.infinity,
                      height: _itemHeight,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: context.ledgerShapes.chipRadius,
                        border: Border.all(
                          color: placeholderIndex != null
                              ? Colors.transparent
                              : theme.colorScheme.outlineVariant.withValues(
                                  alpha: 0.5,
                                ),
                        ),
                      ),
                      child: placeholderIndex == null
                          ? Text('空', style: theme.settingsCaption)
                          : _dropPlaceholder(theme),
                    )
                  else
                    Stack(
                      key: _bucketKeys[slot],
                      children: [
                        Column(
                          children: [
                            for (
                              var index = 0;
                              index < visibleItems.length;
                              index++
                            ) ...[
                              if (placeholderIndex == index)
                                _dropPlaceholder(theme),
                              _itemTile(visibleItems[index]),
                              if (placeholderIndex == visibleItems.length &&
                                  index == visibleItems.length - 1)
                                _dropPlaceholder(theme),
                            ],
                          ],
                        ),
                      ],
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    return Scaffold(
      appBar: const LedgerAppBar(title: Text('右上角工具栏')),
      body: ListView(
        key: const ValueKey('home-toolbar-settings-list'),
        padding: EdgeInsets.fromLTRB(
          spacing.pagePadding,
          8,
          spacing.pagePadding,
          32,
        ),
        children: [
          _sectionCard(theme, HomeToolbarSlot.pinned),
          _sectionCard(theme, HomeToolbarSlot.collapsed),
          _sectionCard(theme, HomeToolbarSlot.hidden),
        ],
      ),
    );
  }
}

final class _ItemTileContent extends StatelessWidget {
  const _ItemTileContent({required this.item});

  final HomeToolbarItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        borderRadius: context.ledgerShapes.chipRadius,
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
              borderRadius: context.ledgerShapes.chipRadius,
            ),
            child: Icon(
              HomeToolbar.iconOf(item),
              size: 20,
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              HomeToolbar.labelOf(item),
              style: theme.settingsItemTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

final class _DragTile extends StatelessWidget {
  const _DragTile({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: context.ledgerShapes.chipRadius,
        boxShadow: [
          BoxShadow(
            color: theme.colorScheme.shadow.withValues(alpha: 0.18),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Text(label, style: theme.settingsItemTitle),
        ],
      ),
    );
  }
}
