import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'theme_edit_jiggle.dart';

/// 捏合后的编辑态：四个主页签以真实尺寸的横向卡片流展示，
/// 相邻页露出一条边提示还有页面。页面本身冻结，
/// 点击经 [ThemeEditSession.targetAt] 选中目标；
/// 滑动换页写回 [ThemeEditSession.page] 并回调宿主同步页签。
final class ThemeEditPreview extends StatefulWidget {
  const ThemeEditPreview({
    super.key,
    required this.session,
    required this.pages,
    required this.initialPage,
    required this.onPageChanged,
    required this.chrome,
    required this.panel,
  });

  final ThemeEditSession session;

  /// 已按页面主题包好的四页内容，顺序同 [ThemePageKind.values]。
  final List<Widget> pages;
  final int initialPage;
  final ValueChanged<int> onPageChanged;
  final Widget chrome;
  final Widget panel;

  @override
  State<ThemeEditPreview> createState() => _ThemeEditPreviewState();
}

class _ThemeEditPreviewState extends State<ThemeEditPreview>
    with TickerProviderStateMixin {
  late final PageController _controller = PageController(
    viewportFraction: 0.94,
    initialPage: widget.initialPage,
  );


  late final AnimationController _jiggle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    _jiggle.dispose();
    super.dispose();
  }

  void _onPageChanged(int index) {
    widget.session.page = ThemePageKind.values[index];
    widget.onPageChanged(index);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final selected = widget.session.selected != null;
    return ThemeEditJiggle(
      controller: _jiggle,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(color: colors.scrim.withValues(alpha: 0.42)),
          ),
          SafeArea(
            child: Column(
              children: [
                widget.chrome,
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.touch_app_outlined,
                        size: 14,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        selected ? '改动实时生效，点面板右上角收起' : '点组件调样式，左右滑动换页',
                        style: TextStyle(
                          fontSize: context.ledgerType(11),
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Stack(
                    children: [
                      PageView.builder(
                        controller: _controller,
                        itemCount: widget.pages.length,
                        onPageChanged: _onPageChanged,
                        itemBuilder: (context, index) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: IgnorePointer(
                            child: ClipRRect(
                              borderRadius: context.ledgerShapes.circular(18),
                              child: widget.pages[index],
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTapUp: (details) => widget.session.select(
                            widget.session.targetAt(details.globalPosition),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                  child: widget.panel,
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
