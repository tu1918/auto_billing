import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';
import 'ledger_app_bar.dart';
import 'ledger_backdrop.dart';
import 'theme_edit_target.dart';

/// 页面内容构造器：外壳把 `contentTopInset`（状态栏 + 顶栏高度）交给内容，
/// 内容从这个位置起始，滚动后可以穿过顶栏的 header 模糊材质。
typedef LedgerPageBodyBuilder =
    Widget Function(BuildContext context, double contentTopInset);

/// 统一页面外壳（规范 §1）。
///
/// 自下而上四层：
/// - L0 背景层：主题底色 / 背景图 / 渐变（[LedgerBackdrop] + 主题编辑长按层）；
/// - L1 内容层：由 [body] 输出的滚动内容，起始于 `contentTopInset`；
/// - L2 液态玻璃操作层：顶栏（[LedgerAppBar] + [toolbar]）与底部托盘 [bottomBar]，
///   作为 Scaffold 的独立槽位覆盖在内容之上，不嵌进内容层；
/// - L3 临时浮层由页面按需叠加，外壳不参与。
///
/// 所有页面（主壳、管理页、独立子页面、选择页、表单页）共用这一个骨架：
/// 页面只声明标题、页面级操作（工具药丸）、内容与（根页面的）底部导航。
final class LedgerPageShell extends StatelessWidget {
  const LedgerPageShell({
    super.key,
    required this.body,
    this.title,
    this.appBar,
    this.toolbar,
    this.bottomBar,
    this.extendBody = false,
    this.hideAppBar = false,
  }) : assert(
         appBar != null || title != null || hideAppBar,
         '页面外壳需要标题或一条预构建的顶栏',
       );

  /// 标题；顶栏标题保持屏幕水平居中。
  final String? title;

  /// 预构建的顶栏（主壳需要进度驱动顶栏、或带底部页签时使用）；
  /// 为空时外壳用 [title] 与 [toolbar] 生成统一的 [LedgerAppBar]。
  final PreferredSizeWidget? appBar;

  /// L2 右侧页面工具（通常是 [PageToolbar]）；左侧返回 / 入口由 [LedgerAppBar]
  /// 统一给出，不在页面里另拼一套顶栏操作。
  final Widget? toolbar;

  /// L2 底部操作层（托盘 / 主操作）；只有根页面使用。
  final Widget? bottomBar;

  /// 内容是否延伸到 [bottomBar] 之后（托盘透明或带模糊时为 true）。
  final bool extendBody;

  /// 整条顶栏隐藏（例如拍照识别复核条铺满整个页面时）。
  final bool hideAppBar;

  /// L1 内容。
  final LedgerPageBodyBuilder body;

  @override
  Widget build(BuildContext context) {
    final PreferredSizeWidget? bar = hideAppBar
        ? null
        : appBar ??
              LedgerAppBar(
                title: title == null ? null : Text(title!),
                centerTitle: true,
                actions: toolbar == null ? null : [toolbar!],
              );
    return Scaffold(
      extendBody: extendBody,
      extendBodyBehindAppBar: bar != null,
      appBar: bar,
      bottomNavigationBar: bottomBar,
      body: Builder(
        builder: (context) {
          // extendBodyBehindAppBar 已把顶栏（含状态栏）的高度写进 body 的
          // MediaQuery.padding.top，内容起始位置直接取它；再叠一次
          // preferredSize 会把顶栏高度算两遍，内容上方多出一条空白。
          final contentTopInset = MediaQuery.paddingOf(context).top;
          final content = body(context, contentTopInset);
          // 主题编辑时长按 / 点按页面空白处回到页面背景配置。
          return ThemeEditBackground(child: _withBackdrop(context, content));
        },
      ),
    );
  }

  /// L0 页面背景层。
  ///
  /// 全局背景图已经在 app 层画过，这里不再叠一层；页面自带的背景
  /// （深鲸 / 自定义渐变）由 [LedgerBackdrop] 画出来。
  Widget _withBackdrop(BuildContext context, Widget child) =>
      context.ledgerMotif.hasImage ? child : LedgerBackdrop(child: child);

  /// 独立子页面列表末尾的底部留白：安全区 + 32（规范 §1.2）。
  static double bottomInsetOf(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom + 32;

  /// 统一左右边距（规范 §1.2）。
  static double horizontalPadOf(BuildContext context) =>
      context.ledgerSpacing.pagePadding;
}
