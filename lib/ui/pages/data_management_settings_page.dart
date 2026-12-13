import 'package:flutter/material.dart';

import '../../ports/device_bridge.dart';
import '../../ports/local_data.dart';
import '../../application/capture/capture_runner.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_glass_button.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';

/// 数据管理独立设置页：导出与清除属用户权利入口。
final class DataManagementSettingsPage extends StatefulWidget {
  const DataManagementSettingsPage({
    super.key,
    required this.localData,
    required this.device,
    this.capture,
  });

  final LocalData localData;
  final DeviceBridge device;
  final CaptureRunner? capture;

  @override
  State<DataManagementSettingsPage> createState() =>
      _DataManagementSettingsPageState();
}

class _DataManagementSettingsPageState
    extends State<DataManagementSettingsPage> {
  bool _busy = false;

  Future<void> _export() async {
    if (_busy) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => LedgerFormDialog(
        title: const Text('导出账本数据？'),
        confirmLabel: '导出',
        onConfirm: () => Navigator.of(context).pop(true),
        child: const Text(
          '导出的是完整 op_log，包含采集原文（通知、短信与页面文字）与流水。'
          '只保存到你信任的位置；导出文件不会自动上传。',
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final path = await widget.localData.exportLedger();
      final saved = await widget.device.saveFile(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(saved ? '账本已导出' : '已生成，但未保存到所选位置')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _erase() async {
    if (_busy) return;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除本机全部数据？'),
        content: const Text(
          '会删除账本、采集队列、账单附件、诊断、页面适配、偏好与邮箱凭据，且无法恢复。'
          '应用会重启并重新进入首次同意页。',
        ),
        actions: [
          LedgerGlassButton(
            onPressed: () => Navigator.of(context).pop(false),
            height: 40,
            variant: LedgerGlassButtonVariant.transparent,
            foregroundColor: Theme.of(context).colorScheme.primary,
            child: const Text('取消'),
          ),
          LedgerGlassButton(
            onPressed: () => Navigator.of(context).pop(true),
            height: 40,
            variant: LedgerGlassButtonVariant.prominent,
            tintColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
            child: const Text('清除全部'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      widget.capture?.stop();
      await widget.localData.eraseAll();
      await widget.device.restartApp();
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('清除失败：$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    return Scaffold(
      appBar: const LedgerAppBar(title: Text('数据管理')),
      body: ListView(
        key: const ValueKey('data-management-settings-list'),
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
                LedgerListTile(
                  key: const ValueKey('settings-export-ledger'),
                  leading: Icon(
                    Icons.download_outlined,
                    color: theme.colorScheme.primary,
                  ),
                  title: Text('导出账本数据', style: theme.settingsCardTitle),
                  onTap: _busy ? null : _export,
                ),
                const Divider(height: 1),
                LedgerListTile(
                  key: const ValueKey('settings-erase-data'),
                  leading: Icon(
                    Icons.delete_forever_outlined,
                    color: theme.colorScheme.error,
                  ),
                  title: Text('清除本机全部数据', style: theme.settingsCardTitle),
                  onTap: _busy ? null : _erase,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
