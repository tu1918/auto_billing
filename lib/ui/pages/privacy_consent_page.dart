import 'package:flutter/material.dart';

import '../../application/usecases/ui_prefs.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import 'privacy_policy_page.dart';

/// 首次启动的隐私同意页。
///
/// 必须在任何采集、权限申请之前出现；两个勾选分别对应一般同意与敏感个人
/// 信息单独同意，缺一不能继续自动记账。拒绝后进入仅手动记账模式。
final class PrivacyConsentPage extends StatefulWidget {
  const PrivacyConsentPage({
    super.key,
    required this.prefs,
    required this.onAccepted,
    required this.onDeclined,
  });

  final UiPrefsUseCase prefs;
  final Future<void> Function() onAccepted;
  final Future<void> Function() onDeclined;

  @override
  State<PrivacyConsentPage> createState() => _PrivacyConsentPageState();
}

class _PrivacyConsentPageState extends State<PrivacyConsentPage> {
  bool _read = false;
  bool _sensitive = false;
  bool _busy = false;

  bool get _canAccept => _read && _sensitive && !_busy;

  Future<void> _accept() async {
    if (!_canAccept) return;
    setState(() => _busy = true);
    try {
      await widget.prefs.acceptPrivacy();
      await widget.onAccepted();
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存同意状态失败：$error')),
      );
    }
  }

  Future<void> _decline() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.prefs.declinePrivacy();
      await widget.onDeclined();
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存选择失败：$error')),
      );
    }
  }

  void _openPolicy() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const PrivacyPolicyPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          children: [
            Icon(Icons.lock_outline, size: 40, color: colors.primary),
            const SizedBox(height: 16),
            Text('先说明数据怎么用', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(
              '流水账本在你同意之前不会读取通知、短信或屏幕内容，也不会申请相关权限。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            LedgerGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('核心事实', style: theme.settingsCardTitle),
                    const SizedBox(height: 10),
                    const _Fact(text: '账本与采集内容只存本机，没有账号、没有我们的服务器。'),
                    const _Fact(text: '通知、短信、支付页面三类采集都可逐项关闭；拒绝不影响手动记账与账单导入。'),
                    const _Fact(text: '截图识别默认关闭，只对已登记的空树页触发，图片不落盘。'),
                    const _Fact(text: '邮箱导入只直连你配置的 IMAP 服务器；授权码存系统加密存储。'),
                    const _Fact(text: '你可以随时撤回同意、导出账本或清除本机全部数据。'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text('敏感个人信息单独同意', style: theme.settingsCardTitle),
            const SizedBox(height: 6),
            Text(
              '自动记账需要处理支付与交易记录、金融账户信息和银行短信。这些信息能反映你的'
              '消费习惯与账户余额，属于敏感个人信息；处理目的是在本机还原流水，'
              '不用于画像、营销或对外提供。',
              style: theme.settingsCaption,
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const ValueKey('privacy-read-checkbox'),
              value: _read,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _read = value ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('我已阅读并同意'),
                  TextButton(
                    onPressed: _openPolicy,
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('《隐私政策》'),
                  ),
                ],
              ),
            ),
            CheckboxListTile(
              key: const ValueKey('privacy-sensitive-checkbox'),
              value: _sensitive,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _sensitive = value ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('我单独同意处理上述敏感个人信息'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('privacy-accept-button'),
              onPressed: _canAccept ? _accept : null,
              child: Text(_busy ? '正在保存…' : '同意并继续'),
            ),
            const SizedBox(height: 8),
            TextButton(
              key: const ValueKey('privacy-decline-button'),
              onPressed: _busy ? null : _decline,
              child: const Text('暂不同意，仅使用手动记账'),
            ),
            const SizedBox(height: 8),
            Text(
              '不同意自动记账时，账本、手动记一笔、账单导入与报表仍然可用；'
              '之后可在设置中重新开启。',
              textAlign: TextAlign.center,
              style: theme.settingsCaption,
            ),
          ],
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.check_circle_outline,
            size: 16,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: theme.settingsCaption),
          ),
        ],
      ),
    );
  }
}
