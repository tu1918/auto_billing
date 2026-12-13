import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/ledger_theme.dart';

/// 选择页的单个选项。
final class LedgerSelectionOption<T extends Object> {
  const LedgerSelectionOption({
    required this.value,
    required this.label,
    this.description,
    this.enabled = true,
  });

  final T value;
  final String label;

  /// 选项下方的说明文字；禁用项用它解释原因。
  final String? description;
  final bool enabled;
}

/// 独立选择页（规范 §7 / §15.4），设置页与主体页面的取值交互统一入口。
///
/// 结构固定为 `GlassScaffold` + `GlassAppBar.pinned` +
/// `GlassGroupedSection(surfaceStyle: solid)`：内容列表是不透明普通卡片，
/// 只在标题栏保留页面级玻璃外壳。选项超过 20 个时顶部出现普通搜索框
/// （规范 §7.6），不用大面积液态玻璃。
///
/// 单选行为（规范 §7.4）：
/// 1. 点击选项后等待 [onSelected] 返回是否保存成功；
/// 2. 成功则立即返回上一页，由调用方刷新当前值；
/// 3. 失败则停留在选择页，由调用方提示错误。
/// [confirm] 用于敏感或高风险选择，返回 false 时中止本次选择。
final class LedgerSelectionPage<T extends Object> extends StatefulWidget {
  const LedgerSelectionPage({
    super.key,
    required this.title,
    required this.options,
    required this.onSelected,
    this.currentValue,
    this.confirm,
  });

  /// 标题表达「正在设置什么」，如「主题」「排序方式」。
  final String title;
  final List<LedgerSelectionOption<T>> options;
  final T? currentValue;

  /// 保存选择；返回 true 表示已生效，页面自动返回。
  final Future<bool> Function(T value) onSelected;

  /// 选择前的确认钩子；返回 false 则放弃本次选择。
  final Future<bool> Function(T value)? confirm;

  @override
  State<LedgerSelectionPage<T>> createState() =>
      _LedgerSelectionPageState<T>();
}

class _LedgerSelectionPageState<T extends Object>
    extends State<LedgerSelectionPage<T>> {
  /// 超过该数量时展示顶部搜索框（规范 §7.6）。
  static const _searchThreshold = 20;

  String _query = '';

  bool _matches(LedgerSelectionOption<T> option, String query) {
    if (option.label.toLowerCase().contains(query)) return true;
    final description = option.description?.toLowerCase();
    return description != null && description.contains(query);
  }

  Future<void> _pick(BuildContext context, T value) async {
    final confirm = widget.confirm;
    if (confirm != null) {
      final go = await confirm(value);
      if (!go || !context.mounted) return;
    }
    final saved = await widget.onSelected(value);
    if (saved && context.mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _query.trim().toLowerCase();
    final searchable = widget.options.length > _searchThreshold;
    final visible = query.isEmpty
        ? widget.options
        : widget.options
              .where((option) => _matches(option, query))
              .toList(growable: false);
    return GlassScaffold(
      appBar: GlassAppBar.pinned(title: Text(widget.title)),
      body: SafeArea(
        child: Column(
          children: [
            if (searchable)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Material(
                  type: MaterialType.transparency,
                  child: TextField(
                    key: const ValueKey('ledger-selection-search'),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: '搜索',
                    ),
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
              ),
            Expanded(
              child: visible.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        '没有匹配的选项',
                        style: theme.settingsCaption,
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.only(top: 8, bottom: 24),
                      children: [
                        GlassGroupedSection(
                          surfaceStyle: GlassSurfaceStyle.solid,
                          children: [
                            for (final option in visible)
                              GlassListTile(
                                key: ValueKey(
                                  'ledger-selection-${option.value}',
                                ),
                                title: Text(
                                  option.label,
                                  style: TextStyle(
                                    color: option.enabled
                                        ? null
                                        : theme.disabledColor,
                                  ),
                                ),
                                subtitle: option.description == null
                                    ? null
                                    : Text(option.description!),
                                trailing: option.value == widget.currentValue
                                    ? const Icon(CupertinoIcons.checkmark)
                                    : null,
                                onTap: option.enabled
                                    ? () => _pick(context, option.value)
                                    : null,
                              ),
                          ],
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
