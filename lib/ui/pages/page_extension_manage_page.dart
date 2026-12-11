import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../application/usecases/page_extensions.dart';
import '../../application/usecases/ui_prefs.dart';
import '../../application/views/page_recognition.dart';
import '../../domain/parser/page_extension.dart';
import '../../ports/device_bridge.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_controls.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_dropdown.dart';
import '../theme/page_themes.dart';

/// 无障碍识别管理：按页面文字 / 截图识别两个区块，按应用聚合页面，
/// 可以停用整个应用、单页或整种识别方式。改动只落盘，重启后生效。
final class PageExtensionManagePage extends StatefulWidget {
  const PageExtensionManagePage({
    super.key,
    required this.service,
    required this.device,
    this.prefs,
  });

  final PageExtensionService service;
  final DeviceBridge device;
  final UiPrefsUseCase? prefs;

  @override
  State<PageExtensionManagePage> createState() =>
      _PageExtensionManagePageState();
}

class _PageExtensionManagePageState extends State<PageExtensionManagePage> {
  bool _busy = false;

  List<PageExtensionEntry> get _errorEntries => [
    for (final entry in widget.service.entries)
      if (entry.error != null) entry,
  ];

  Future<void> _setPages(
    PageMethod method,
    Iterable<String> keys,
    bool enabled,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.service.setPagesEnabled(
        method: method,
        keys: keys,
        enabled: enabled,
      );
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) _message('保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setRead(bool value) async {
    final prefs = widget.prefs;
    if (prefs == null) return;
    await prefs.setPageReadEnabled(value);
    if (mounted) setState(() {});
  }

  Future<void> _setOcr(bool value) async {
    final prefs = widget.prefs;
    if (prefs == null) return;
    await prefs.setPageOcrEnabled(value);
    if (mounted) setState(() {});
  }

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
    return showLedgerDialog<bool>(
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

  Future<void> _edit(PageExtensionEntry entry) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            _PageExtensionEditorPage(service: widget.service, entry: entry),
      ),
    );
    if (!mounted || saved != true) return;
    setState(() {});
  }

  Future<void> _delete(PageExtensionEntry entry) async {
    final confirmed = await showLedgerDialog<bool>(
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
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重启应用？'),
        content: const Text('重启后会重新加载识别规则，当前页面会关闭。'),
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

  void _showHelp() {
    showLedgerDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('说明'),
        content: const SingleChildScrollView(
          child: Text(
            '页面文字识别：读取支付结果页的无障碍节点文字。\n'
            '截图识别：无障碍树为空时截当前窗口并在本机识别，图片不保存。\n\n'
            '两个总开关关闭后，本应用不读取任何页面；按应用或按页面关闭'
            '只影响对应范围。\n'
            '应用与页面来自内置规则和导入的适配文件；导入文件用 appName '
            '显示所属应用。\n'
            '改动保存后，重启应用生效；关闭不会改动已记入的流水。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recognition = widget.service.recognition;
    final errors = _errorEntries;

    return Scaffold(
      appBar: LedgerAppBar(
        title: const Text('无障碍识别管理'),
        actions: [
          IconButton(
            tooltip: '说明',
            onPressed: _showHelp,
            icon: const Icon(Icons.help_outline),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          _section(PageMethod.tree, recognition.tree),
          const SizedBox(height: 12),
          _section(PageMethod.ocr, recognition.ocr),
          if (errors.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              '无法读取的文件',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            LedgerGlassCard(
              child: Column(
                children: [
                  for (final entry in errors)
                    LedgerListTile(
                      dense: true,
                      title: Text(entry.label),
                      subtitle: Text(
                        entry.error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                      trailing: entry.editable
                          ? IconButton(
                              tooltip: '删除',
                              onPressed: _busy ? null : () => _delete(entry),
                              icon: const Icon(Icons.delete_outline),
                            )
                          : null,
                    ),
                ],
              ),
            ),
          ],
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

  Widget _section(PageMethod method, PageRecognitionSection section) {
    final theme = Theme.of(context);
    final prefs = widget.prefs;
    final isTree = method == PageMethod.tree;
    final showSwitch =
        prefs != null && defaultTargetPlatform == TargetPlatform.android;
    final enabled = isTree
        ? (prefs?.pageReadEnabled ?? true)
        : (prefs?.pageOcrEnabled ?? true);
    final subtitle = isTree
        ? '读取无障碍节点文字'
        : prefs != null && !prefs.pageReadEnabled
        ? '先开启页面文字识别'
        : '空树页截图，本机识别，图片不保存';

    return LedgerGlassCard(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: ValueKey('page-section-${method.name}'),
        initiallyExpanded: false,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: EdgeInsets.zero,
        title: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isTree ? '页面文字识别' : '截图识别',
                    style: theme.settingsCardTitle,
                  ),
                  Text(subtitle, style: theme.settingsCaption),
                ],
              ),
            ),
            if (showSwitch)
              LedgerSwitch(
                controlKey: ValueKey(
                  isTree ? 'page-read-switch' : 'page-ocr-switch',
                ),
                value: enabled,
                onChanged: isTree
                    ? _setRead
                    : (prefs.pageReadEnabled ? _setOcr : null),
              ),
          ],
        ),
        children: [
          if (section.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('还没有可识别的应用', style: theme.settingsCaption),
              ),
            )
          else
            for (final app in section.apps) _appTile(method, app),
        ],
      ),
    );
  }

  Widget _appTile(PageMethod method, PageRecognitionApp app) {
    final theme = Theme.of(context);
    return ExpansionTile(
      key: ValueKey('page-app-tile-${method.name}-${app.packageName}'),
      tilePadding: const EdgeInsets.only(left: 16, right: 8),
      childrenPadding: const EdgeInsets.only(left: 8, right: 8, bottom: 4),
      title: Row(
        children: [
          Expanded(child: Text(app.label, style: theme.settingsItemTitle)),
          Text(
            '${app.enabledCount}/${app.pages.length} 页',
            style: theme.settingsCaption,
          ),
          LedgerSwitch(
            controlKey: ValueKey('page-app-${method.name}-${app.packageName}'),
            value: app.enabledCount > 0,
            onChanged: _busy
                ? null
                : (value) => _setPages(
                    method,
                    app.pages.map((page) => page.key),
                    value,
                  ),
          ),
        ],
      ),
      children: [for (final page in app.pages) _pageTile(method, page)],
    );
  }

  Widget _pageTile(PageMethod method, PageRecognitionPage page) {
    final theme = Theme.of(context);
    final entry = page.entry;
    return LedgerListTile(
      key: ValueKey('page-row-${method.name}-${page.key}'),
      contentPadding: const EdgeInsets.only(left: 16, right: 8),
      dense: true,
      title: Text(page.label, style: theme.settingsItemTitle),
      subtitle: page.status.isEmpty
          ? null
          : Text(page.status, style: theme.settingsCaption),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entry != null && entry.editable)
            LedgerPopupMenu<String>(
              tooltip: '更多',
              enabled: !_busy,
              onSelected: (value) {
                if (value == 'edit') {
                  _edit(entry);
                } else {
                  _delete(entry);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('编辑')),
                PopupMenuItem(value: 'delete', child: Text('删除')),
              ],
            ),
          LedgerSwitch(
            controlKey: ValueKey('page-switch-${method.name}-${page.key}'),
            value: page.enabled,
            onChanged: _busy
                ? null
                : (value) => _setPages(method, [page.key], value),
          ),
        ],
      ),
    );
  }
}

final class _PageExtensionEditorPage extends StatefulWidget {
  const _PageExtensionEditorPage({required this.service, required this.entry});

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
      appBar: LedgerAppBar(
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
            Text('保存前会校验 JSON；通过后重启应用生效。', style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
