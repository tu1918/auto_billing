import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';

/// 捏合后的预览态：整页缩放成一张“桌面”，页面本身被冻结，
/// 点击通过 [ThemeEditSession.targetAt] 命中目标；底部用缩略图换页签，
/// 选中组件后由底部面板替换缩略图。
final class ThemeEditPreview extends StatelessWidget {
  const ThemeEditPreview({
    super.key,
    required this.session,
    required this.page,
    required this.pageIndex,
    required this.onPage,
    required this.chrome,
    required this.panel,
  });

  final ThemeEditSession session;
  final Widget page;
  final int pageIndex;
  final ValueChanged<int> onPage;
  final Widget chrome;
  final Widget panel;

  static const _pageTitles = ['流水', '账户', '报表', '设置'];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final selected = session.selected != null;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(color: colors.scrim.withValues(alpha: 0.42)),
          ),
          SafeArea(
            child: Column(
              children: [
                chrome,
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
                        selected ? '改动实时生效，点面板右上角收起' : '点组件调样式，点缩略图换页签',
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
                      Positioned.fill(
                        child: IgnorePointer(
                          child: FittedBox(
                            fit: BoxFit.contain,
                            child: _PreviewPage(size: screen, child: page),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (details) => session.select(
                            session.targetAt(details.globalPosition),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!selected)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                    child: _PageStrip(
                      pageIndex: pageIndex,
                      titles: _pageTitles,
                      onPage: onPage,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                  child: panel,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 缩放后的整页：圆角 + 阴影，让预览像一张独立的桌面。
final class _PreviewPage extends StatelessWidget {
  const _PreviewPage({required this.size, required this.child});

  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final radius = context.ledgerShapes.circular(26);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: 0.32),
            blurRadius: 32,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: SizedBox(width: size.width, height: size.height, child: child),
      ),
    );
  }
}

/// 页签缩略图条：点一张切到对应页；选中的用强调色描边。
final class _PageStrip extends StatelessWidget {
  const _PageStrip({
    required this.pageIndex,
    required this.titles,
    required this.onPage,
  });

  final int pageIndex;
  final List<String> titles;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('theme-edit-page-strip'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow.withValues(alpha: 0.9),
        borderRadius: context.ledgerShapes.circular(22),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (var i = 0; i < titles.length; i++)
            _PageThumb(
              key: ValueKey('theme-edit-page-$i'),
              title: titles[i],
              selected: i == pageIndex,
              onTap: () => onPage(i),
            ),
        ],
      ),
    );
  }
}

final class _PageThumb extends StatelessWidget {
  const _PageThumb({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.tertiary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 48,
            height: selected ? 66 : 60,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: context.ledgerShapes.circular(7),
              border: Border.all(
                color: selected ? accent : colors.outlineVariant,
                width: selected ? 2 : 1,
              ),
            ),
            child: _MiniPage(accent: selected ? accent : null),
          ),
          const SizedBox(height: 3),
          Text(
            title,
            style: TextStyle(
              fontSize: context.ledgerType(10),
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? accent : colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 缩略图里的线框：标题栏、主卡片、几行列表，和真页面结构一致。
final class _MiniPage extends StatelessWidget {
  const _MiniPage({this.accent});

  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final line = colors.onSurfaceVariant.withValues(alpha: 0.28);
    final block = (accent ?? colors.primary).withValues(alpha: 0.35);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 4,
          decoration: BoxDecoration(
            color: line,
            borderRadius: context.ledgerShapes.circular(2),
          ),
        ),
        const SizedBox(height: 3),
        Container(
          height: 16,
          decoration: BoxDecoration(
            color: block,
            borderRadius: context.ledgerShapes.circular(3),
          ),
        ),
        const SizedBox(height: 4),
        for (var i = 0; i < 3; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Container(
              height: 3,
              decoration: BoxDecoration(
                color: line,
                borderRadius: context.ledgerShapes.circular(2),
              ),
            ),
          ),
      ],
    );
  }
}
