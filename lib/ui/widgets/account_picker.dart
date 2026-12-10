import 'package:flutter/material.dart';

import '../../domain/model/ledger_view.dart';
import '../theme/ledger_theme.dart';
import 'account_visuals.dart';

/// 账户下拉里的一项。普通账户与“只记欠条 / 手动输入”等特殊项共用同一视觉。
final class LedgerAccountOption {
  const LedgerAccountOption({
    required this.value,
    required this.label,
    required this.icon,
    this.subtitle,
  });

  factory LedgerAccountOption.account(Account account) => LedgerAccountOption(
    value: account.id,
    label: account.displayName,
    subtitle: [
      accountTypeLabel(account.type),
      account.claimed ? '已登记' : '未登记',
    ].join(' · '),
    icon: accountIconOf(account.type),
  );

  final String value;
  final String label;
  final String? subtitle;
  final IconData icon;
}

/// 与流水详情一致的富账户选择卡片。
final class LedgerAccountPicker extends StatelessWidget {
  const LedgerAccountPicker({
    super.key,
    required this.controlKey,
    required this.options,
    required this.value,
    required this.onChanged,
    this.leadingKey,
    this.enabled = true,
    this.fieldLabel,
    this.helperText,
    this.unselectedLabel = '请选择账户',
    this.unselectedSubtitle = '点击选择账户',
  });

  final Key controlKey;
  final List<LedgerAccountOption> options;
  final String value;
  final ValueChanged<String> onChanged;
  final Key? leadingKey;
  final bool enabled;
  final String? fieldLabel;
  final String? helperText;
  final String unselectedLabel;
  final String unselectedSubtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = options.where((item) => item.value == value).firstOrNull;
    final card = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        borderRadius: context.ledgerShapes.cardRadius,
        border: Border.all(color: colors.outlineVariant),
      ),
      child: PopupMenuButton<String>(
        key: controlKey,
        enabled: enabled,
        tooltip: fieldLabel ?? '选择账户',
        onSelected: onChanged,
        color: colors.surfaceContainerLowest,
        surfaceTintColor: colors.surface.withValues(alpha: 0),
        elevation: 10,
        shadowColor: colors.shadow.withValues(alpha: 0.22),
        position: PopupMenuPosition.under,
        offset: const Offset(0, 4),
        menuPadding: const EdgeInsets.all(7),
        constraints: BoxConstraints.tightFor(
          width: MediaQuery.sizeOf(context).width - 40,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: context.ledgerShapes.circular(20),
          side: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.75),
          ),
        ),
        itemBuilder: (context) => [
          for (final option in options)
            PopupMenuItem<String>(
              value: option.value,
              height: 60,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                decoration: BoxDecoration(
                  color: option.value == value
                      ? colors.primaryContainer
                      : colors.surface.withValues(alpha: 0),
                  borderRadius: context.ledgerShapes.circular(14),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: context.ledgerShapes.circular(10),
                      ),
                      child: Icon(
                        option.icon,
                        size: 18,
                        color: option.value == value
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            option.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (option.subtitle case final subtitle?)
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (option.value == value)
                      Icon(Icons.check_circle, size: 19, color: colors.primary),
                  ],
                ),
              ),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                key: leadingKey,
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius: context.ledgerShapes.circular(11),
                ),
                child: Icon(
                  selected?.icon ?? Icons.account_balance_outlined,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      selected?.label ?? unselectedLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: context.ledgerType(15),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      selected?.subtitle ?? unselectedSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontSize: context.ledgerType(9.5),
                      ),
                    ),
                  ],
                ),
              ),
              if (enabled)
                Icon(
                  Icons.keyboard_arrow_down,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (fieldLabel case final label?) ...[
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
        ],
        card,
        if (helperText case final helper?) ...[
          const SizedBox(height: 6),
          Text(
            helper,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}
