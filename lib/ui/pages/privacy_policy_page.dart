import 'package:flutter/material.dart';

import '../../domain/model/privacy.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_app_bar.dart';

/// 上架前替换为专用隐私邮箱或商店开发者联系页。
const String privacyContact = '应用商店页面公示的开发者联系方式';

/// 隐私政策全文。内容必须与代码实际行为一致：改动采集范围、保留期或
/// 第三方组件时，同时递增 [privacyPolicyVersion] 并让用户重新同意。
const List<({String title, String body})> privacyPolicySections = [
  (
    title: '一、我们是谁',
    body:
        '流水账本是一款本地离线的自动记账工具，由流水账本开发者提供。'
        '我们不设立账号体系，不运营接收你账本数据的服务器。'
        '个人信息保护相关事宜可通过$privacyContact联系我们。',
  ),
  (
    title: '二、我们处理哪些信息',
    body:
        '1. 支付通知：仅处理微信、支付宝的支付类通知，读取通知标题与正文中的金额、商户、'
        '时间、单号等支付信息；其他通知只记录包名与长度，不保存正文。\n\n'
        '2. 银行短信：仅处理疑似银行通知的短信，读取发送方、正文中的金额、余额、卡尾号与时间；'
        '其他短信只记录脱敏发送方与长度，不保存正文。\n\n'
        '3. 支付结果页：在你开启无障碍服务并单独开启“页面文字读取”后，读取微信、支付宝'
        '支付结果页上的可见文字；页面出现密码、验证码等输入控件时直接跳过，不读取输入内容，'
        '也不读取聊天页与历史账单列表。\n\n'
        '4. 空树页截图识别：仅在你单独开启“截图识别”后，对已登记的微信转账、红包等'
        '无障碍树为空的页面截取一次屏幕，用随安装包内置的 ML Kit 中文模型在本机识别；'
        '图片不写入文件，识别完立即释放。识别出的文字与页面文字适用同一规则。\n\n'
        '5. 账单文件：你主动导入的微信、支付宝、京东、美团等账单附件与解析结果，'
        '保存在应用私有目录，用于对账与后续补解析。\n\n'
        '6. 邮箱导入：你填写的 IMAP 服务器、账号与授权码只保存在系统加密存储中；'
        'App 只直连你配置的邮箱服务器收取账单邮件，不经过我们的服务器。\n\n'
        '7. 诊断信息：采集失败、页面被拒、权限状态等元数据写入本机诊断日志；'
        '未识别页面的候选样本可能包含页面文字。诊断只在你主动导出或分享时离开设备。\n\n'
        '8. 本机偏好：主题、通知开关、页面能力开关、同意记录与随机设备标识，保存在应用私有目录。',
  ),
  (
    title: '三、敏感个人信息与单独同意',
    body:
        '支付与交易记录、金融账户信息、银行短信属于《个人信息保护法》定义的敏感个人信息。'
        '处理这些信息是为了实现自动记账的核心功能：把你在微信、支付宝、银行卡上实际发生的'
        '收支还原成本机账本。\n\n'
        '必要性：没有这些信息，自动记账无法工作；不使用自动记账时，你仍可手动记账、导入账单，'
        '账本功能不受影响。\n\n'
        '对个人权益的影响：这些信息能反映你的消费习惯、账户余额与资金往来；一旦泄露，'
        '可能被用于画像、诈骗或财产侵害。我们通过仅本机处理、最小范围过滤、日志脱敏、'
        '关闭系统备份与加密存储凭据来降低风险。\n\n'
        '我们不会仅因你不同意处理敏感个人信息而拒绝提供手动记账、账单导入与账本查看等基本功能。',
  ),
  (
    title: '四、权限与用途',
    body:
        '• 短信：读取疑似银行通知的短信，用于自动记一笔。拒绝后银行短信不会自动入账，'
        '其他功能不受影响。\n'
        '• 通知使用权：读取微信、支付宝的支付通知。拒绝后扫码支付不会自动入账。\n'
        '• 无障碍服务：读取支付结果页文字；只有你再次打开“页面文字读取”后才生效。'
        '拒绝后页面采集不可用。\n'
        '• 系统通知：识别到新流水时提醒，正文只报条数，锁屏按私密内容隐藏。\n'
        '• 电池优化豁免：避免后台采集被系统清理。拒绝后采集可能不及时。\n'
        '• 网络：仅用于直连你配置的 IMAP 服务器收取账单邮件，不用于上传账本或采集内容。\n\n'
        '我们不申请存储、位置、通讯录、相机、麦克风权限。',
  ),
  (
    title: '五、保存期限与存储地点',
    body:
        '账本、采集原文、账单附件、页面样本与诊断日志都只保存在你的设备上。'
        '采集原文（通知、短信、页面文字与 OCR 结果）默认保留 30 天，'
        '到期后自动清除正文与页面隐藏文本，只保留哈希与解析出的流水；'
        '导入的账单附件在解析成功后保留 7 天，到期只保留文件名、体积、哈希与导入结果。'
        '其余数据保存到你使用本应用期间，直到在设置中“清除本机全部数据”或卸载应用；'
        '诊断日志按 256 KB 环形覆盖，导出的账本与诊断文件各最多保留 5 份。\n\n'
        '采集原文在保留期内会随解析器升级被重新解析；你可以在设置中随时清除全部数据。'
        '我们不会主动把数据传输到境外；邮箱导入直连你选择的 IMAP 服务器，'
        '若你选择境外邮箱服务商，邮件由该服务商按其规则处理。',
  ),
  (
    title: '六、第三方组件',
    body:
        '• ML Kit 中文文字识别：模型随安装包内置，在本机识别截图，不联网、不上传图片。\n'
        '• flutter_secure_storage：把邮箱授权码等凭据写入 Android Keystore / iOS Keychain。\n'
        '• enough_mail：只用于连接你配置的 IMAP 服务器。\n'
        '• path_provider、archive、crypto、xml：只做本机文件、压缩包、哈希与 XML 解析。\n\n'
        '本应用不接入广告、统计分析、推送、崩溃上报或社交 SDK，不会向第三方提供你的个人信息。',
  ),
  (
    title: '七、共享、委托与公开',
    body:
        '我们不向任何第三方提供、出售或公开你的个人信息，也不委托第三方处理账本数据。'
        '只有你主动使用“导出账本”“导出诊断”或系统分享时，文件才会离开应用，'
        '接收方与保存位置由你选择。邮箱导入由你选择 IMAP 服务商；若选择境外服务商，'
        '邮件由该服务商按其规则处理，不属于我们主动向境外提供。',
  ),
  (
    title: '八、安全措施',
    body:
        '应用私有目录存放账本与采集数据，Android 已关闭系统云备份与换机迁移；'
        '邮箱授权码等凭据放入系统加密存储；采集入口在传输层按包名、发送方与页面类型过滤；'
        '入库前对验证码、完整卡号、身份证号做脱敏；密码与输入框内容不读取；'
        '截图不落盘；诊断日志不含短信与通知正文。',
  ),
  (
    title: '九、你的权利',
    body:
        '• 查阅与复制：在设置中“导出账本数据”可导出完整 op_log。\n'
        '• 更正：流水、账户、类目与备注都可以在应用内修改。\n'
        '• 删除：在设置中“清除本机全部数据”会删除账本、采集队列、账单、诊断、适配文件、'
        '偏好与系统加密存储中的凭据；卸载应用也会删除这些数据。\n'
        '• 撤回同意：在设置中“撤回同意并关闭自动记账”，撤回后立即停止后续采集；'
        '不影响撤回前已经完成的处理。\n'
        '• 解释与投诉：可通过$privacyContact联系我们，或向网信、工信、市场监管部门举报。',
  ),
  (
    title: '十、未成年人',
    body:
        '本应用不面向不满十四周岁的未成年人。若你是不满十四周岁的未成年人，'
        '请在父母或其他监护人陪同下阅读本政策并取得其同意后使用。',
  ),
  (
    title: '十一、政策更新',
    body:
        '处理目的、方式、信息种类或第三方组件发生变化时，我们会更新本政策并提高版本号，'
        '在下次启动时重新征求你的同意。当前版本：$privacyPolicyVersion。',
  ),
];

/// 隐私政策全文页，从首次同意页与设置页进入。
///
/// 首次同意时必须打开并滑动到文末，[requireReadToEnd] 为 true 时底部按钮
/// 在到达文末前不可用；从设置页查看时不强制。
final class PrivacyPolicyPage extends StatefulWidget {
  const PrivacyPolicyPage({super.key, this.requireReadToEnd = false});

  final bool requireReadToEnd;

  @override
  State<PrivacyPolicyPage> createState() => _PrivacyPolicyPageState();
}

class _PrivacyPolicyPageState extends State<PrivacyPolicyPage> {
  final _controller = ScrollController();
  bool _reachedEnd = false;

  @override
  void initState() {
    super.initState();
    if (!widget.requireReadToEnd) return;
    _controller.addListener(_checkEnd);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkEnd();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _checkEnd() {
    if (!_controller.hasClients || _reachedEnd) return;
    if (_controller.position.extentAfter <= 24) {
      setState(() => _reachedEnd = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: const LedgerAppBar(title: Text('隐私政策')),
      body: ListView(
        controller: _controller,
        padding: EdgeInsets.fromLTRB(
          24,
          8,
          24,
          widget.requireReadToEnd ? 24 : 40,
        ),
        children: [
          Text('生效日期：2026-11-18', style: theme.settingsCaption),
          const SizedBox(height: 12),
          for (final section in privacyPolicySections) ...[
            Text(section.title, style: theme.settingsCardTitle),
            const SizedBox(height: 6),
            SelectableText(section.body, style: theme.settingsCaption),
            const SizedBox(height: 18),
          ],
          if (widget.requireReadToEnd) ...[
            const SizedBox(height: 4),
            Text(
              '— 已到文末 —',
              textAlign: TextAlign.center,
              style: theme.settingsCaption,
            ),
          ],
        ],
      ),
      bottomNavigationBar: widget.requireReadToEnd
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: FilledButton(
                  onPressed: _reachedEnd
                      ? () => Navigator.of(context).pop(true)
                      : null,
                  child: Text(_reachedEnd ? '我已阅读到底' : '请滑动到文末'),
                ),
              ),
            )
          : null,
    );
  }
}
