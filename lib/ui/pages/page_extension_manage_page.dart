import 'dart:convert';

import 'package:flutter/material.dart';

import '../../application/usecases/page_extensions.dart';
import '../../domain/parser/page_extension.dart';
import '../../ports/device_bridge.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';

/// 页面适配管理：内置规则只能启停，导入文件可以编辑、删除。
/// 所有改动只落盘，重启应用后才会替换当前生效的规则。
final class PageExtensionManagePage extends StatefulWidget {
  const PageExtensionManagePage({
    super.key,
    required this.service,
    required this.device,
  });

  final PageExtensionService service;
  final DeviceBridge device;

  @override
  State<PageExtensionManagePage> createState() =>
      _PageExtensionManagePageState();
}

class _PageExtensionManagePageState extends State<PageExtensionManagePage> {
  bool _busy = false;

  List<PageExtensionEntry> get _entries => widget.service.entries;

  Future<void> _import() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final text = await widget.device.pickJsonFile();
      if (text == null) return;
      var result = await widget.service.import(text);
      if (!mounted) return;
      if (result.needsConfirmation) {
        final confirmed = await _confirmDuplicate(result);
        if (!mounted || confirmed != true) return;
        result = await widget.service.import(text, confirmDuplicate: true);
        if (!mounted) return;
      }
      if (result.error != null) {
        _message('导入失败：${result.error}');
      } else {
        _message(result.warning ?? '已导入，重启应用后生效');
      }
    } catch (error) {
      if (mounted) _message('导入失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirmDuplicate(PageExtensionImport result) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('适配规则重复'),
        content: Text(
          '已有规则处理同一页面：\n${result.duplicates.join('\n')}\n\n'
          '仍要导入这份文件吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('仍然导入'),
          ),
        ],
      ),
    );
  }

  Future<void> _toggle(PageExtensionEntry entry, bool enabled) async {
    final id = entry.id;
    if (id == null || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.service.setBuiltinEnabled(id, enabled);
    } catch (error) {
      if (mounted) _message('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit(PageExtensionEntry entry) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _PageExtensionEditorPage(
          service: widget.service,
          entry: entry,
        ),
      ),
    );
    if (!mounted || saved != true) return;
    setState(() {});
  }

  Future<void> _delete(PageExtensionEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这份适配规则？'),
        content: Text('删除「${entry.label}」后，重启应用生效。'),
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
      await widget.service.deleteImported(entry.source);
      if (mounted) _message('已删除，重启应用后生效');
    } catch (error) {
      if (mounted) _message('删除失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restart() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重启应用？'),
        content: const Text('重启后会重新加载页面适配文件，当前页面会关闭。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('重启'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.device.restartApp();
    } catch (error) {
      if (mounted) _message('重启失败：$error');
    }
  }

  String _statusOf(PageExtensionEntry entry) {
    final status =
        entry.error ??
        entry.note ??
        (entry.enabled ? (entry.active ? '已启用' : '未生效') : '已停用');
    return widget.service.needsRestart ? '$status · 重启后生效' : status;
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final builtins = _entries
        .where((entry) => entry.origin == PageExtensionOrigin.builtin)
        .toList();
    final imported = _entries
        .where((entry) => entry.origin == PageExtensionOrigin.imported)
        .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('页面适配管理')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Text(
            '内置页面只能启用或停用；导入的文件可以编辑和删除。'
            '所有改动保存后，重启应用才会生效。',
            style: theme.textTheme.bodySmall,
          ),
          const _SectionHeader('内置页面'),
          for (final entry in builtins)
            LedgerGlassCard(
              child: SwitchListTile(
                value: entry.enabled,
                onChanged: _busy || entry.id == null
                    ? null
                    : (value) => _toggle(entry, value),
                title: Text(entry.label),
                subtitle: Text(_statusOf(entry)),
              ),
            ),
          const _SectionHeader('导入的页面'),
          if (imported.isEmpty)
            LedgerGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '还没有导入的页面适配文件。',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            )
          else
            for (final entry in imported)
              LedgerGlassCard(
                child: ListTile(
                  title: Text(entry.label),
                  subtitle: Text(_statusOf(entry)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '编辑',
                        onPressed: _busy ? null : () => _edit(entry),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        tooltip: '删除',
                        onPressed: _busy ? null : () => _delete(entry),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                ),
              ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _busy ? null : _import,
            icon: const Icon(Icons.file_open_outlined),
            label: const Text('导入适配文件'),
          ),
        ],
      ),
      bottomNavigationBar: widget.service.needsRestart
          ? SafeArea(
              minimum: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '更改已保存，重启应用后生效。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _busy ? null : _restart,
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('重启应用'),
                  ),
                ],
              ),
            )
          : null,
    );
  }
}

final class _PageExtensionEditorPage extends StatefulWidget {
  const _PageExtensionEditorPage({
    required this.service,
    required this.entry,
  });

  final PageExtensionService service;
  final PageExtensionEntry entry;

  @override
  State<_PageExtensionEditorPage> createState() =>
      _PageExtensionEditorPageState();
}

class _PageExtensionEditorPageState extends State<_PageExtensionEditorPage> {
  late final TextEditingController _controller = TextEditingController(
    text: _initialText(),
  );
  String? _error;
  bool _saving = false;

  String _initialText() {
    final extension = widget.entry.extension;
    if (extension == null) return widget.entry.text;
    return const JsonEncoder.withIndent('  ').convert(extension.toJson());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final text = _controller.text;
    try {
      PageExtension.fromJsonString(text);
    } on PageExtensionError catch (error) {
      setState(() => _error = error.message);
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.service.updateImported(
        widget.entry.source,
        text,
      );
      if (!mounted) return;
      if (result.error != null) {
        setState(() {
          _saving = false;
          _error = result.error;
        });
        return;
      }
      final message = result.warning ?? '已保存，重启应用后生效';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败：$error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('编辑「${widget.entry.label}」'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '保存中…' : '保存'),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_error != null) ...[
              LedgerGlassCard(
                color: theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.onErrorContainer),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Expanded(
              child: TextField(
                controller: _controller,
                expands: true,
                maxLines: null,
                minLines: null,
                keyboardType: TextInputType.multiline,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: context.ledgerType(12),
                ),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  alignLabelWithHint: true,
                  hintText: '页面适配 JSON',
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '保存前会校验 JSON；通过后重启应用生效。',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

final class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
