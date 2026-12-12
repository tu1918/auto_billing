import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/home_strips.dart';
import '../../domain/derive_window_dues.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import 'ledger_controls.dart';

/// 首页提示条：只承担「提醒数字 + 跳转」，不承担操作。
///
/// 两套口径两套词：待收 / 待还是实际债务的时间窗切片；
/// 预计转移来自计划层，永远带「预计」二字，避免被当成债。
class HomeStripsSection extends StatelessWidget {
  const HomeStripsSection({
    super.key,
    required this.month,
    required this.upcoming,
    required this.settings,
    required this.upcomingLabel,
    this.obscured = false,
    this.onEdit,
    this.onOpenReceivables,
    this.onOpenPayables,
    this.onOpenPlannedTransfers,
  });

  /// 本月窗口（月初到月末，左闭右开）的到期与计划数字。
  final WindowDues month;

  /// 未来 N 天窗口的到期数字。
  final WindowDues upcoming;

  final HomeStripsSettings settings;

  /// 与首页其它卡片共用的金额遮挡开关。
  final bool obscured;

  /// 「未来 7 天」这类窗口标签，由调用方按 now 生成。
  final String upcomingLabel;

  /// 打开编辑弹层；为空时不显示编辑入口。
  final VoidCallback? onEdit;
  final VoidCallback? onOpenReceivables;
  final VoidCallback? onOpenPayables;
  final VoidCallback? onOpenPlannedTransfers;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 零值条目不显示：提示条只提醒「有钱要动」。
    final rows = <_StripRow>[
      if (settings.monthReceivable && month.receivableCents > 0)
        _StripRow(
          key: const ValueKey('strip-month-receivable'),
          icon: Icons.south_west_rounded,
          label: '本月待收',
          amountCents: month.receivableCents,
          count: month.receivableCount,
          amountColor: theme.colorScheme.primary,
          obscured: obscured,
          onTap: onOpenReceivables,
        ),
      if (settings.monthPayable && month.payableCents > 0)
        _StripRow(
          key: const ValueKey('strip-month-payable'),
          icon: Icons.north_east_rounded,
          label: '本月待还',
          amountCents: month.payableCents,
          count: month.payableCount,
          amountColor: theme.colorScheme.error,
          obscured: obscured,
          onTap: onOpenPayables,
        ),
      if (settings.monthPlannedTransfer && month.plannedTransferCents > 0)
        _StripRow(
          key: const ValueKey('strip-month-transfer'),
          icon: Icons.swap_horiz_rounded,
          label: '本月预计转移',
          amountCents: month.plannedTransferCents,
          count: month.plannedTransferCount,
          amountColor: theme.colorScheme.onSurfaceVariant,
          obscured: obscured,
          onTap: onOpenPlannedTransfers,
        ),
      if (settings.upcomingDues &&
          upcoming.receivableCents + upcoming.payableCents > 0)
        _StripRow(
          key: const ValueKey('strip-upcoming-dues'),
          icon: Icons.event_outlined,
          label: '$upcomingLabel待收待还',
          amountCents: upcoming.receivableCents + upcoming.payableCents,
          count: upcoming.receivableCount + upcoming.payableCount,
          amountColor: theme.colorScheme.onSurface,
          obscured: obscured,
          onTap: onOpenReceivables,
        ),
    ];
    // 全部关掉时也要留下编辑入口，否则没有地方再打开。
    if (rows.isEmpty && onEdit == null) return const SizedBox.shrink();

    return Material(
      key: const ValueKey('home-strips'),
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: context.ledgerShapes.tileRadius,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Column(
          children: [
            if (onEdit != null)
              Row(
                children: [
                  Text(
                    '提醒',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    key: const ValueKey('strip-edit'),
                    tooltip: '编辑提示条',
                    visualDensity: VisualDensity.compact,
                    onPressed: onEdit,
                    icon: const Icon(Icons.tune, size: 18),
                  ),
                ],
              ),
            for (final (index, row) in rows.indexed) ...[
              if (index > 0 || onEdit != null)
                Divider(
                  height: 1,
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.5,
                  ),
                ),
              row,
            ],
          ],
        ),
      ),
    );
  }
}

class _StripRow extends StatelessWidget {
  const _StripRow({
    super.key,
    required this.icon,
    required this.label,
    required this.amountCents,
    required this.count,
    required this.amountColor,
    this.obscured = false,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final int amountCents;
  final int count;
  final Color amountColor;
  final bool obscured;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caption = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return InkWell(
      onTap: onTap,
      borderRadius: context.ledgerShapes.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 10),
            Text(label, style: theme.textTheme.bodyMedium),
            const Spacer(),
            Text(
              obscured ? '¥ ••••••' : '¥ ${Money(amountCents)}',
              style: theme.textTheme.titleSmall?.copyWith(
                color: amountColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 8),
            Text('· $count 笔', style: caption),
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

/// 提示条编辑弹层：逐条开关 + 自定义窗口天数。
/// 返回 null 表示取消；否则返回新配置，由调用方持久化。
Future<HomeStripsSettings?> showHomeStripsEditSheet(
  BuildContext context, {
  required HomeStripsSettings settings,
}) {
  return showLedgerModalBottomSheet<HomeStripsSettings>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => _HomeStripsEditSheet(initial: settings),
  );
}

class _HomeStripsEditSheet extends StatefulWidget {
  const _HomeStripsEditSheet({required this.initial});

  final HomeStripsSettings initial;

  @override
  State<_HomeStripsEditSheet> createState() => _HomeStripsEditSheetState();
}

class _HomeStripsEditSheetState extends State<_HomeStripsEditSheet> {
  late HomeStripsSettings _value = widget.initial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('首页提示条', style: theme.textTheme.titleMedium),
          ),
          LedgerSwitchListTile(
            key: const ValueKey('strip-toggle-month-receivable'),
            title: const Text('本月待收'),
            value: _value.monthReceivable,
            onChanged: (value) => setState(
              () => _value = _value.copyWith(monthReceivable: value),
            ),
          ),
          LedgerSwitchListTile(
            key: const ValueKey('strip-toggle-month-payable'),
            title: const Text('本月待还'),
            value: _value.monthPayable,
            onChanged: (value) =>
                setState(() => _value = _value.copyWith(monthPayable: value)),
          ),
          LedgerSwitchListTile(
            key: const ValueKey('strip-toggle-month-transfer'),
            title: const Text('本月预计转移'),
            subtitle: const Text('计划层的资金转移，不是债'),
            value: _value.monthPlannedTransfer,
            onChanged: (value) => setState(
              () => _value = _value.copyWith(monthPlannedTransfer: value),
            ),
          ),
          LedgerSwitchListTile(
            key: const ValueKey('strip-toggle-upcoming'),
            title: const Text('未来几天待收待还'),
            value: _value.upcomingDues,
            onChanged: (value) =>
                setState(() => _value = _value.copyWith(upcomingDues: value)),
          ),
          if (_value.upcomingDues)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final days in const [7, 14, 30])
                    ChoiceChip(
                      label: Text('$days 天'),
                      selected: _value.upcomingDays == days,
                      onSelected: (_) => setState(
                        () => _value = _value.copyWith(upcomingDays: days),
                      ),
                    ),
                ],
              ),
            ),
          FilledButton(
            key: const ValueKey('strip-edit-done'),
            onPressed: () => Navigator.of(context).pop(_value),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }
}
