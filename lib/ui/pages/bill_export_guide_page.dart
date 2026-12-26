import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_page_shell.dart';

/// 账单导出来源应用：每个来源一套分步截图指引。
enum BillExportGuideSource {
  wechat(
    pageTitle: '微信导出账单',
    intro:
        '跟着截图在微信里导出账单，红框就是要点的地方。'
        '最后一步选「寄己记」，账单会直接进「导入账单」页的未处理列表。',
  ),
  alipay(
    pageTitle: '支付宝导出账单',
    intro:
        '跟着截图在支付宝里申请交易流水证明，红框就是要点的地方。'
        '下载完成后回到「导入账单」页，点「从文件中选择」导入。',
  );

  const BillExportGuideSource({required this.pageTitle, required this.intro});

  final String pageTitle;
  final String intro;
}

/// 账单导出的分步指引。
///
/// 截图来自微信 / 支付宝 iOS 版的实际导出流程，红框标注要点的位置。
final class BillExportGuidePage extends StatelessWidget {
  const BillExportGuidePage({super.key, required this.source});

  final BillExportGuideSource source;

  static const List<BillExportStep> wechatSteps = <BillExportStep>[
    BillExportStep(
      title: '打开「我」→「服务」',
      asset: 'assets/wechat_import/step01_service.png',
      note: '打开微信右下角「我」，点「服务」。',
    ),
    BillExportStep(
      title: '点「钱包」',
      asset: 'assets/wechat_import/step02_wallet.png',
      note: '在服务页点「钱包」。',
    ),
    BillExportStep(
      title: '点右上角「账单」',
      asset: 'assets/wechat_import/step03_bills_tab.png',
      note: '在钱包页右上角点「账单」。',
    ),
    BillExportStep(
      title: '点右上角「…」',
      asset: 'assets/wechat_import/step04_more.png',
      note: '在账单页右上角点「…」。',
    ),
    BillExportStep(
      title: '选「下载账单」',
      asset: 'assets/wechat_import/step05_download_menu.png',
      note: '在弹出菜单里点「下载账单」。',
    ),
    BillExportStep(
      title: '选「用于个人对账」',
      asset: 'assets/wechat_import/step06_personal.png',
      note: '账单用途选「用于个人对账」，导出的是 Excel 格式。',
    ),
    BillExportStep(
      title: '接收方式选「微信」，再选账单时间范围',
      asset: 'assets/wechat_import/step07_receiver.png',
      note: '接收方式点「微信」，选好账单时间范围后提交申请；选其它接收方式会收不到。',
    ),
    BillExportStep(
      title: '打开「微信支付」发来的账单流水文件消息',
      asset: 'assets/wechat_import/step08_message.png',
      note: '提交后微信支付会发一条「账单流水文件」消息，点开它。',
    ),
    BillExportStep(
      title: '点「查看详情」',
      asset: 'assets/wechat_import/step09_view_detail.png',
      note: '在这张卡片里点「查看详情」。',
    ),
    BillExportStep(
      title: '点「确定」下载账单',
      asset: 'assets/wechat_import/step10_confirm.png',
      note: '确认文件名和大小后点「确定」。',
    ),
    BillExportStep(
      title: '在文件预览页点右上角「…」',
      asset: 'assets/wechat_import/step11_preview_more.png',
      note: '账单文件打开后，点右上角「…」。',
    ),
    BillExportStep(
      title: '选「用其他应用打开」',
      asset: 'assets/wechat_import/step12_other_app.png',
      note: '在弹出菜单里点「用其他应用打开」。',
    ),
    BillExportStep(
      title: '在系统分享面板里选「寄己记」',
      asset: 'assets/wechat_import/step13_pick_app.png',
      note: '选「寄己记」后账单直接进入「导入账单」页。',
    ),
  ];

  static const List<BillExportStep> alipaySteps = <BillExportStep>[
    BillExportStep(
      title: '打开「我的」→「账单」',
      asset: 'assets/alipay_import/step01_bills_entry.png',
      note: '打开支付宝右下角「我的」，点「账单」。',
    ),
    BillExportStep(
      title: '点右上角「…」',
      asset: 'assets/alipay_import/step02_more_menu.png',
      note: '在账单页右上角点「…」，打开账单工具。',
    ),
    BillExportStep(
      title: '点「开具交易流水证明」',
      asset: 'assets/alipay_import/step03_bill_tools.png',
      note: '在账单工具里点「开具交易流水证明」。',
    ),
    BillExportStep(
      title: '选「用于个人对账」，再点「申请」',
      asset: 'assets/alipay_import/step04_purpose.png',
      note: '用途选左边的 Excel「用于个人对账」（电子客户回单），再点底部「申请」。',
    ),
    BillExportStep(
      title: '选交易类型与时间范围，打开两个展示开关，点「下一步」',
      asset: 'assets/alipay_import/step05_range.png',
      note:
          '交易类型和时间范围按需选（最长可选一年）；把「展示交易对手信息」和'
          '「展示商品说明信息」都打开，否则导出的账单会缺字段；接收方式保持「支付宝」，'
          '然后点「下一步」。',
    ),
    BillExportStep(
      title: '在「我的账单」消息里点「查看详情」',
      asset: 'assets/alipay_import/step06_message.png',
      note: '申请后支付宝会发一条「我的账单」消息，写着「你的交易流水证明已生成」，点「查看详情」。',
    ),
    BillExportStep(
      title: '在「申请记录」里点「下载文件」',
      asset: 'assets/alipay_import/step07_records.png',
      note: '在申请记录里点「下载文件」，把交易流水证明存到手机上。',
    ),
    BillExportStep(
      title: '回到寄己记「导入账单」点「从文件中选择」',
      asset: 'assets/alipay_import/step08_pick_in_app.png',
      note: '下载完成后打开寄己记「导入账单」，点「从文件中选择」挑这份账单；也可以下载后在系统分享面板里直接分享给寄己记。',
    ),
  ];

  static List<BillExportStep> stepsOf(BillExportGuideSource source) =>
      switch (source) {
        BillExportGuideSource.wechat => wechatSteps,
        BillExportGuideSource.alipay => alipaySteps,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pad = LedgerPageShell.horizontalPadOf(context);
    final spacing = context.ledgerSpacing;
    final steps = stepsOf(source);
    return LedgerPageShell(
      key: ValueKey('bill-export-guide-${source.name}'),
      title: source.pageTitle,
      body: (context, contentTopInset) => ListView(
        padding: EdgeInsets.fromLTRB(
          pad,
          contentTopInset + spacing.itemGap,
          pad,
          LedgerPageShell.bottomInsetOf(context),
        ),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: EdgeInsets.all(spacing.cardPadding),
              child: Text(source.intro, style: theme.textTheme.bodySmall),
            ),
          ),
          SizedBox(height: spacing.itemGap),
          for (var index = 0; index < steps.length; index++) ...[
            _GuideStepCard(
              source: source,
              index: index + 1,
              step: steps[index],
            ),
            SizedBox(height: spacing.itemGap),
          ],
        ],
      ),
    );
  }
}

final class BillExportStep {
  const BillExportStep({
    required this.title,
    required this.asset,
    required this.note,
  });

  final String title;
  final String asset;
  final String note;
}

class _GuideStepCard extends StatelessWidget {
  const _GuideStepCard({
    required this.source,
    required this.index,
    required this.step,
  });

  final BillExportGuideSource source;
  final int index;
  final BillExportStep step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = context.ledgerSpacing;
    final colors = theme.colorScheme;
    return LedgerGlassCard(
      key: ValueKey('bill-export-guide-${source.name}-step-$index'),
      child: Padding(
        padding: EdgeInsets.all(spacing.cardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$index',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                SizedBox(width: spacing.itemGap / 2),
                Expanded(
                  child: Text(step.title, style: theme.textTheme.titleSmall),
                ),
              ],
            ),
            SizedBox(height: spacing.itemGap / 2),
            Text(step.note, style: theme.textTheme.bodySmall),
            SizedBox(height: spacing.itemGap),
            ClipRRect(
              borderRadius: context.ledgerShapes.circular(12),
              child: Image.asset(
                step.asset,
                width: double.infinity,
                fit: BoxFit.fitWidth,
                filterQuality: FilterQuality.medium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
