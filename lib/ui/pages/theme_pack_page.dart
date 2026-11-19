import 'package:flutter/material.dart';

import '../../application/usecases/theme_extensions.dart';
import '../../domain/theme/theme_tokens.dart';
import '../../ports/device_bridge.dart';
import '../../ports/theme_extensions.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_backdrop.dart';
import '../widgets/ledger_glass_card.dart';
import 'theme_editor_page.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_app_bar.dart';

/// 主题包管理：默认外观、内置与导入主题、预览、导入、分享与删除。
/// 应用成功的主题由外部持久化，页面只维护当前显示状态。
final class ThemePackPage extends StatefulWidget {
  const ThemePackPage({
    super.key,
    required this.service,
    required this.device,
    required this.onSelected,
    this.currentId,
    this.dataDirectory,
    this.resolveFont,
  });

  final ThemeExtensionService service;
  final DeviceBridge device;
  final Future<bool> Function(String? id) onSelected;
  final String? currentId;
  final ThemeFontResolver? resolveFont;

  /// 导出主题时落盘的位置；为空时隐藏分享。
  final String? dataDirectory;

  @override
  State<ThemePackPage> createState() => _ThemePackPageState();
}

class _ThemePackPageState extends State<ThemePackPage> {
  late String? _currentId = widget.currentId;
  bool _busy = false;

  @override
  void didUpdateWidget(covariant ThemePackPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentId != oldWidget.currentId) _currentId = widget.currentId;
  }

  bool get _canShare =>
      widget.dataDirectory != null && widget.dataDirectory!.isNotEmpty;

  Future<void> _openPreview(ThemeEntry? entry) async {
    if (_busy || entry?.error != null) return;
    final apply = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) =>
          _ThemePreviewSheet(entry: entry, resolveFont: widget.resolveFont),
    );
    if (apply != true || !mounted) return;
    await _apply(entry?.id);
  }

  Future<void> _apply(String? id) async {
    if (_busy) return;
    setState(() => _busy = true);
    final applied = await widget.onSelected(id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (applied) _currentId = id;
    });
    if (!applied) _message('应用主题失败');
  }

  Future<void> _openEditor() async {
    if (_busy) return;
    final applied = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ThemeEditorPage(
          service: widget.service,
          device: widget.device,
          currentId: _currentId,
          onSelected: (id) async {
            final ok = await widget.onSelected(id);
            if (ok) _currentId = id;
            return ok;
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (applied == true) _message('已应用自定义主题');
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await widget.device.pickThemePack();
      if (bytes == null || !mounted) return;
      final result = await widget.service.importPack(bytes);
      if (!mounted) return;
      if (result.error != null) {
        _message('导入失败：${result.error}');
      } else {
        final name = widget.service.tokensOf(result.id)?.name ?? result.id;
        setState(() {});
        _message('已导入「$name」');
      }
    } catch (error) {
      if (mounted) _message('导入失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share(ThemeEntry entry) async {
    final id = entry.id;
    final directory = widget.dataDirectory;
    if (_busy || id == null || directory == null || directory.isEmpty) return;
    setState(() => _busy = true);
    try {
      final path = await widget.service.exportFile(id, directory);
      if (!mounted) return;
      if (path == null) {
        _message('导出失败');
        return;
      }
      final shared = await widget.device.shareFile(path);
      if (mounted && !shared) _message('已保存到 $path');
    } catch (error) {
      if (mounted) _message('分享失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(ThemeEntry entry) async {
    final id = entry.id;
    if (_busy || id == null || entry.builtin) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这份主题包？'),
        content: Text('删除「${entry.label}」后，文件会从本机移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.service.delete(id);
      if (!mounted) return;
      if (_currentId == id) {
        final applied = await widget.onSelected(null);
        if (!mounted) return;
        if (applied) _currentId = null;
      }
      setState(() {});
      _message('已删除「${entry.label}」');
    } catch (error) {
      if (mounted) _message('删除失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    final entries = widget.service.entries;
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: const LedgerAppBar(title: Text('主题包')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          spacing.pagePadding,
          8,
          spacing.pagePadding,
          32,
        ),
        children: [
          LedgerGlassCard(
            child: Column(
              children: [
                _DefaultThemeTile(
                  selected: _currentId == null,
                  onTap: _busy ? null : () => _openPreview(null),
                ),
                for (final entry in entries)
                  _ThemeEntryTile(
                    entry: entry,
                    selected: _currentId != null && entry.id == _currentId,
                    canShare: _canShare && !entry.builtin,
                    onTap: _busy ? null : () => _openPreview(entry),
                    onShare: _busy ? null : () => _share(entry),
                    onDelete: _busy ? null : () => _delete(entry),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          LedgerGlassCard(
            child: LedgerListTile(
              key: const ValueKey('theme-pack-custom'),
              leading: Icon(Icons.tune, color: theme.colorScheme.primary),
              title: Text('自定义主题', style: theme.settingsCardTitle),
              subtitle: Text(
                '逐项调整配色、背景、圆角、间距、字体与效果',
                style: theme.settingsCaption,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _busy ? null : _openEditor,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('theme-pack-import'),
            onPressed: _busy ? null : _import,
            icon: const Icon(Icons.file_open_outlined),
            label: const Text('导入主题'),
          ),
          const SizedBox(height: 16),
          Text(
            '主题包可以自由分享；导入的文件与字体只存在本机，字体版权由作者负责。',
            style: theme.settingsCaption,
          ),
          if (widget.service.catalog.errors.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final error in widget.service.catalog.errors)
              Text(
                error,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
          ],
        ],
      ),
    );
  }
}

final class _DefaultThemeTile extends StatelessWidget {
  const _DefaultThemeTile({required this.selected, this.onTap});

  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LedgerListTile(
      key: const ValueKey('theme-pack-default'),
      leading: Icon(Icons.palette_outlined, color: theme.colorScheme.primary),
      title: Text('默认外观', style: theme.settingsCardTitle),
      subtitle: Text('应用内置配色', style: theme.settingsCaption),
      trailing: selected
          ? Icon(Icons.check_circle, color: theme.colorScheme.primary)
          : null,
      onTap: onTap,
    );
  }
}

final class _ThemeEntryTile extends StatelessWidget {
  const _ThemeEntryTile({
    required this.entry,
    required this.selected,
    required this.canShare,
    this.onTap,
    this.onShare,
    this.onDelete,
  });

  final ThemeEntry entry;
  final bool selected;
  final bool canShare;
  final VoidCallback? onTap;
  final VoidCallback? onShare;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final id = entry.id;
    final error = entry.error;
    final imported = !entry.builtin && id != null;
    return LedgerListTile(
      leading: Icon(
        error == null ? Icons.style_outlined : Icons.error_outline,
        color: error == null
            ? theme.colorScheme.primary
            : theme.colorScheme.error,
      ),
      title: Text(entry.label, style: theme.settingsCardTitle),
      subtitle: error != null
          ? Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            )
          : Text(
              entry.builtin
                  ? '内置主题'
                  : entry.fontPath == null
                  ? '导入的主题'
                  : '导入的主题 · 自带字体',
              style: theme.settingsCaption,
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selected)
            Icon(Icons.check_circle, color: theme.colorScheme.primary),
          if (imported && canShare)
            IconButton(
              key: ValueKey('theme-pack-share-$id'),
              tooltip: '分享',
              onPressed: onShare,
              icon: const Icon(Icons.ios_share),
            ),
          if (imported)
            IconButton(
              key: ValueKey('theme-pack-delete-$id'),
              tooltip: '删除',
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      onTap: error == null ? onTap : null,
    );
  }
}

final class _ThemePreviewSheet extends StatefulWidget {
  const _ThemePreviewSheet({this.entry, this.resolveFont});

  final ThemeEntry? entry;
  final ThemeFontResolver? resolveFont;

  @override
  State<_ThemePreviewSheet> createState() => _ThemePreviewSheetState();
}

class _ThemePreviewSheetState extends State<_ThemePreviewSheet> {
  String? _fontFamily;

  @override
  void initState() {
    super.initState();
    _loadFont();
  }

  Future<void> _loadFont() async {
    final resolver = widget.resolveFont;
    if (resolver == null) return;
    final family = await resolver(widget.entry);
    if (mounted) setState(() => _fontFamily = family);
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final outer = Theme.of(context);
    final tokens = entry?.tokens;
    final name = entry?.label ?? '默认外观';
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('预览 · $name', style: outer.textTheme.titleLarge),
            const SizedBox(height: 16),
            for (final brightness in Brightness.values) ...[
              _PreviewPane(
                brightness: brightness,
                tokens: tokens,
                fontFamily: _fontFamily,
                backgroundPath: entry?.backgroundPath,
                componentImagePaths: entry?.componentImagePaths ?? const {},
              ),
              const SizedBox(height: 12),
            ],
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('theme-preview-apply'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('应用'),
            ),
          ],
        ),
      ),
    );
  }
}

final class _PreviewPane extends StatelessWidget {
  const _PreviewPane({
    required this.brightness,
    this.tokens,
    this.fontFamily,
    this.backgroundPath,
    this.componentImagePaths = const {},
  });

  final Brightness brightness;
  final ThemeTokens? tokens;
  final String? fontFamily;
  final String? backgroundPath;
  final Map<ThemeComponentKind, String> componentImagePaths;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: buildLedgerThemeWithBackground(
        brightness,
        tokens,
        fontFamily,
        backgroundImagePath: backgroundPath,
        componentImagePaths: componentImagePaths,
      ),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final shapes = context.ledgerShapes;
          return ClipRRect(
            borderRadius: shapes.panelRadius,
            child: LedgerBackdrop(
              child: Container(
                key: const ValueKey('theme-preview-backdrop'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color:
                      context.ledgerMotif.isDeepWhale ||
                          context.ledgerMotif.hasImage
                      ? Colors.transparent
                      : theme.colorScheme.surface,
                  borderRadius: shapes.panelRadius,
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      brightness == Brightness.dark ? '暗夜预览' : '白昼预览',
                      style: theme.settingsSection,
                    ),
                    const SizedBox(height: 10),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('今日支出', style: theme.textTheme.bodySmall),
                            const SizedBox(height: 4),
                            Text(
                              '¥ 128.00',
                              key: const ValueKey('theme-preview-money'),
                              style: ledgerMoneyStyle(context),
                            ),
                            const SizedBox(height: 6),
                            Text('微信 · 午餐', style: theme.settingsCaption),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        FilledButton(
                          onPressed: () {},
                          child: const Text('记一笔'),
                        ),
                        const SizedBox(width: 10),
                        const Chip(label: Text('餐饮')),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
