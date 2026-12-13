import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// 设置选择页的单个选项。
final class SettingsSelectOption<T extends Object> {
  const SettingsSelectOption({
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

/// 设置页的独立选择页（规范 §7 / §15.4）。
///
/// 结构固定为 `GlassScaffold` + `GlassAppBar.pinned` +
/// `GlassGroupedSection(surfaceStyle: solid)`：内容列表是不透明普通卡片，
/// 只在标题栏保留页面级玻璃外壳。
///
/// 单选行为（规范 §7.4）：
/// 1. 点击选项后等待 [onSelected] 返回是否保存成功；
/// 2. 成功则立即返回上一页，由设置行刷新当前值；
/// 3. 失败则停留在选择页，由调用方提示错误。
/// [confirm] 用于敏感或高风险选择（如开启液态玻璃），
/// 返回 false 时中止选择。
final class SettingsSelectionPage<T extends Object> extends StatelessWidget {
  const SettingsSelectionPage({
    super.key,
    required this.title,
    required this.options,
    required this.onSelected,
    this.currentValue,
    this.confirm,
  });

  /// 标题表达「正在设置什么」，如「主题」「排序方式」。
  final String title;
  final List<SettingsSelectOption<T>> options;
  final T? currentValue;

  /// 保存选择；返回 true 表示已生效，页面自动返回。
  final Future<bool> Function(T value) onSelected;

  /// 选择前的确认钩子；返回 false 则放弃本次选择。
  final Future<bool> Function(T value)? confirm;

  Future<void> _pick(BuildContext context, T value) async {
    if (confirm != null) {
      final go = await confirm!(value);
      if (!go || !context.mounted) return;
    }
    final saved = await onSelected(value);
    if (saved && context.mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      appBar: GlassAppBar.pinned(title: Text(title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(top: 8, bottom: 24),
          children: [
            GlassGroupedSection(
              surfaceStyle: GlassSurfaceStyle.solid,
              children: [
                for (final option in options)
                  GlassListTile(
                    key: ValueKey('select-option-${option.value}'),
                    leading: null,
                    title: Text(
                      option.label,
                      style: TextStyle(
                        color: option.enabled
                            ? null
                            : Theme.of(context).disabledColor,
                      ),
                    ),
                    subtitle: option.description == null
                        ? null
                        : Text(option.description!),
                    trailing: option.value == currentValue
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
    );
  }
}
