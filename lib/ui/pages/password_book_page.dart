import 'package:flutter/material.dart';

import '../../application/usecases/bill_passwords.dart';
import '../../domain/model/bill_password.dart';

/// 解压码管理：按应用分桶列出读到过的码，显示申请时间与是否用过，
/// 支持手改、删除与手动补充。
final class PasswordBookPage extends StatefulWidget {
  const PasswordBookPage({super.key, required this.passwords});

  final BillPasswords passwords;

  @override
  State<PasswordBookPage> createState() => _PasswordBookPageState();
}

class _PasswordBookPageState extends State<PasswordBookPage> {
  late BillPasswordBook _book = widget.passwords.book;

  List<BillPassword> _itemsFor(BillPasswordPlatform platform) =>
      _book.passwords.where((item) => item.platform == platform).toList()
        ..sort((a, b) => b.shownAt.compareTo(a.shownAt));

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      if (!mounted) return;
      setState(() => _book = widget.passwords.book);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$error')));
    }
  }

  Future<void> _edit(BillPassword item) async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => _CodeDialog(
        title: '修改解压码',
        initial: item.code,
        withPlatform: false,
      ),
    );
    if (code == null || code == item.code) return;
    await _run(
      () => widget.passwords.rename(item.platform, from: item.code, to: code),
    );
  }

  Future<void> _delete(BillPassword item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这个解压码？'),
        content: Text('「${item.code}」将从${_platformLabel(item.platform)}的分组里移除。'),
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
    if (confirmed != true) return;
    await _run(() => widget.passwords.remove(item.platform, item.code));
  }

  Future<void> _add() async {
    final input = await showDialog<_NewCode>(
      context: context,
      builder: (_) => const _CodeDialog(
        title: '添加解压码',
        initial: '',
        withPlatform: true,
      ),
    );
    if (input == null) return;
    await _run(() => widget.passwords.add(input.platform, input.code));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = [
      for (final platform in BillPasswordPlatform.values)
        if (_itemsFor(platform).isNotEmpty)
          (platform: platform, items: _itemsFor(platform)),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('解压码')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('添加'),
      ),
      body: groups.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.key_outlined,
                      size: 40,
                      color: theme.colorScheme.outline,
                    ),
                    const SizedBox(height: 12),
                    Text('还没有记录到解压码', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      '在微信 / 支付宝里点「码」悬浮球识别账单消息，或点右下角手动添加。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
              children: [
                for (final group in groups) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
                    child: Text(
                      _platformLabel(group.platform),
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final item in group.items)
                          _CodeTile(
                            item: item,
                            used: _book.isUsed(item.code),
                            onEdit: () => _edit(item),
                            onDelete: () => _delete(item),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class _CodeTile extends StatelessWidget {
  const _CodeTile({
    required this.item,
    required this.used,
    required this.onEdit,
    required this.onDelete,
  });

  final BillPassword item;
  final bool used;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = item.requestedAt == null ? '记录时间' : '申请时间';
    return ListTile(
      title: Row(
        children: [
          Text(
            item.code,
            style: theme.textTheme.titleMedium?.copyWith(
              letterSpacing: 2,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (used) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '已使用',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSecondaryContainer,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: Text('$label ${_formatTime(item.shownAt)}'),
      trailing: PopupMenuButton<String>(
        tooltip: '更多操作',
        onSelected: (value) {
          if (value == 'edit') onEdit();
          if (value == 'delete') onDelete();
        },
        itemBuilder: (context) => const [
          PopupMenuItem(value: 'edit', child: Text('修改')),
          PopupMenuItem(value: 'delete', child: Text('删除')),
        ],
      ),
    );
  }
}

final class _NewCode {
  const _NewCode({required this.platform, required this.code});

  final BillPasswordPlatform platform;
  final String code;
}

/// 一个输入框搞定改码；添加时多一个平台下拉。
class _CodeDialog extends StatefulWidget {
  const _CodeDialog({
    required this.title,
    required this.initial,
    required this.withPlatform,
  });

  final String title;
  final String initial;
  final bool withPlatform;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  BillPasswordPlatform _platform = BillPasswordPlatform.alipay;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _controller.text.trim();
    if (code.length < 4) return;
    if (widget.withPlatform) {
      Navigator.of(context).pop(_NewCode(platform: _platform, code: code));
    } else {
      Navigator.of(context).pop(code);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.withPlatform)
            DropdownButtonFormField<BillPasswordPlatform>(
              initialValue: _platform,
              decoration: const InputDecoration(labelText: '应用'),
              items: [
                for (final platform in BillPasswordPlatform.values)
                  DropdownMenuItem(
                    value: platform,
                    child: Text(_platformLabel(platform)),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _platform = value);
              },
            ),
          if (widget.withPlatform) const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: '解压码'),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}

String _platformLabel(BillPasswordPlatform platform) => switch (platform) {
  BillPasswordPlatform.alipay => '支付宝',
  BillPasswordPlatform.wechat => '微信',
  BillPasswordPlatform.jd => '京东',
  BillPasswordPlatform.meituan => '美团',
  BillPasswordPlatform.douyin => '抖音',
  BillPasswordPlatform.pouch => '小荷包',
  BillPasswordPlatform.other => '其他',
};

String _formatTime(DateTime at) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)} ${two(at.hour)}:${two(at.minute)}';
}
