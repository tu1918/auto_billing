import 'package:flutter/material.dart';

import '../../application/usecases/ui_prefs.dart';
import '../theme/ledger_theme.dart';
import 'privacy_policy_page.dart';

/// 首次启动的数据用途与存储说明。
///
/// 必须在任何采集、权限申请之前出现；两个勾选分别对应一般同意与敏感个人
/// 信息单独同意。隐私政策需要打开并读到底后才能勾选，拒绝后进入仅手动记账。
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
  bool _policyRead = false;
  bool _read = false;
  bool _sensitive = false;
  bool _busy = false;

  bool get _canAccept => _policyRead && _read && _sensitive && !_busy;

  Future<void> _openPolicy() async {
    final read = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PrivacyPolicyPage(requireReadToEnd: true),
      ),
    );
    if (read == true && mounted) {
      setState(() => _policyRead = true);
    }
  }

  Future<void> _accept() async {
    if (!_canAccept) return;
    setState(() => _busy = true);
    try {
      await widget.prefs.acceptPrivacy();
      await widget.onAccepted();
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存同意状态失败：$error')));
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存选择失败：$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final body = theme.textTheme.bodyMedium?.copyWith(
      fontSize: context.ledgerType(13),
      height: 1.45,
      color: colors.onSurfaceVariant,
    );
    final consent = theme.textTheme.bodyMedium?.copyWith(
      fontSize: context.ledgerType(15),
      fontWeight: FontWeight.w500,
      color: colors.onSurface,
    );

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '数据用途及存储说明',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontSize: context.ledgerType(22),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '流水账本，下称此产品，以尊重隐私、全程无广、免费自动记账为初衷，'
                      '并承诺在用户同意隐私政策前，不会读取本机任何通知、短信、屏幕内容等'
                      '受限用户隐私内容或主动申请开启相关权限。',
                      style: body,
                    ),
                    const SizedBox(height: 8),
                    _Bullet(
                      text: '账本与采集内容只存本机，任何信息都不做自动上传、登录等数据转发上云的相关操作',
                      style: body,
                    ),
                    _Bullet(
                      text:
                          '通知、短信、支付页面识别三类采集方式均可由用户决定是否开启。'
                          '开关只影响功能本身，不影响记账功能正常使用',
                      style: body,
                    ),
                    _Bullet(
                      text: '截图识别默认关闭，只对已登记的页面触发，图片只用于即时处理不保存本地',
                      style: body,
                    ),
                    _Bullet(
                      text: '邮箱导入只直连用户配置的 IMAP 服务器，授权码存系统加密保存',
                      style: body,
                    ),
                    _Bullet(text: '用户随时可撤回同意、导出账本或主动选择清除本机全部数据', style: body),
                    const SizedBox(height: 6),
                    Text(
                      '敏感个人信息说明',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontSize: context.ledgerType(15),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '此产品自动记账功能需要处理支付与交易记录信息、金融账户信息和银行短信等'
                      '敏感信息。这些信息仅保存在本机用于还原用户流水，不用于画像、营销或上传。'
                      '本产品坚决保护用户隐私。',
                      style: body,
                    ),
                    const SizedBox(height: 8),
                    Text.rich(
                      const TextSpan(
                        children: [
                          TextSpan(
                            text: '不同意使用自动记账时，账本、手动记账、账单导入与报表依然保持可用状态',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          TextSpan(text: '；后续可在设置中手动开启。'),
                        ],
                      ),
                      style: body,
                    ),
                    const SizedBox(height: 6),
                    CheckboxListTile(
                      key: const ValueKey('privacy-read-checkbox'),
                      value: _read,
                      onChanged: _policyRead && !_busy
                          ? (value) => setState(() => _read = value ?? false)
                          : null,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('我已阅读并同意', style: consent),
                          TextButton(
                            onPressed: _busy ? null : _openPolicy,
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 28),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: consent,
                              foregroundColor: colors.primary,
                            ),
                            child: const Text('《隐私政策》'),
                          ),
                        ],
                      ),
                    ),
                    if (!_policyRead)
                      Padding(
                        padding: const EdgeInsets.only(left: 12, bottom: 4),
                        child: Text(
                          '先打开《隐私政策》并滑动到文末，读完才能勾选',
                          style: theme.settingsCaption?.copyWith(
                            fontSize: context.ledgerType(12),
                            color: colors.tertiary,
                          ),
                        ),
                      ),
                    CheckboxListTile(
                      key: const ValueKey('privacy-sensitive-checkbox'),
                      value: _sensitive,
                      onChanged: _busy
                          ? null
                          : (value) =>
                                setState(() => _sensitive = value ?? false),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text('我同意此产品处理上述敏感个人信息', style: consent),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const ValueKey('privacy-accept-button'),
                      onPressed: _canAccept ? _accept : null,
                      child: Text(_busy ? '正在保存…' : '同意并继续'),
                    ),
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      key: const ValueKey('privacy-decline-button'),
                      onPressed: _busy ? null : _decline,
                      child: const Text('暂不同意，仅使用手动记账'),
                    ),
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

class _Bullet extends StatelessWidget {
  const _Bullet({required this.text, required this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.check_circle_outline,
              size: 14,
              color: colors.primary,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}
