import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../ports/device_bridge.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_session.dart';
import 'theme_edit_chrome.dart';
import 'theme_edit_panel.dart';

/// 外观编辑的下托盘：可拖动调整高度，顶部是编辑工具条，
/// 内容按当前选中项展示组件配置或页面背景。
///
/// 面板通过 [GlobalKey] 固定在同一个子树里，收起 / 展开时只换位置，
/// 不销毁内部状态（例如背景自动配色开关）。
final class ThemeEditTray extends StatefulWidget {
  const ThemeEditTray({
    super.key,
    required this.session,
    required this.device,
    required this.height,
    this.heightFraction,
    this.viewportHeight,
    required this.onDragBy,
    required this.onDragEnd,
    required this.onCancel,
    required this.onConfirm,
    required this.saving,
    this.panel,
    this.compact = false,
    this.onToggleCompact,
  });

  final ThemeEditSession session;
  final DeviceBridge device;

  /// 拖动时只更新这里，避免让整页跟着指针事件重建。
  final ValueListenable<double>? heightFraction;
  final double? viewportHeight;
  final double height;
  final ValueChanged<double> onDragBy;
  final VoidCallback onDragEnd;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;
  final bool saving;

  /// 面板内容；为 null 时是组件配置面板，背景编辑换成背景面板。
  final Widget? panel;

  /// 收起态只保留工具条，页面完整露出。
  final bool compact;

  final VoidCallback? onToggleCompact;

  @override
  State<ThemeEditTray> createState() => _ThemeEditTrayState();
}

class _ThemeEditTrayState extends State<ThemeEditTray>
    with SingleTickerProviderStateMixin {
  final _panelKey = GlobalKey();
  final _compactHeightKey = GlobalKey();
  late final AnimationController _motionController;
  late final CurvedAnimation _panelProgress;
  late final CurvedAnimation _panelFade;
  late final Animation<Offset> _panelSlide;
  late final Animation<double> _panelScale;
  late final Animation<double> _handleWidth;
  late final Animation<double> _handleRotation;

  static const _expandDuration = Duration(milliseconds: 420);
  static const _collapseDuration = Duration(milliseconds: 420);

  double _compactHeight = 96;
  bool _compactHeightMeasurementScheduled = false;

  @override
  void initState() {
    super.initState();
    _motionController = AnimationController(
      vsync: this,
      value: widget.compact ? 0 : 1,
    );
    _panelProgress = CurvedAnimation(
      parent: _motionController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _panelFade = CurvedAnimation(
      parent: _motionController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _panelSlide = Tween<Offset>(
      begin: const Offset(0, 0.06),
      end: Offset.zero,
    ).animate(_panelProgress);
    _panelScale = Tween<double>(begin: 0.985, end: 1).animate(_panelProgress);
    _handleWidth = Tween<double>(begin: 40, end: 52).animate(_panelProgress);
    _handleRotation = Tween<double>(begin: 0.5, end: 0).animate(_panelProgress);
  }

  @override
  void didUpdateWidget(ThemeEditTray oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.compact != oldWidget.compact) {
      final target = widget.compact ? 0.0 : 1.0;
      if (MediaQuery.disableAnimationsOf(context)) {
        _motionController.value = target;
      } else {
        _motionController.animateTo(
          target,
          duration: widget.compact ? _collapseDuration : _expandDuration,
          curve: Curves.linear,
        );
      }
    }
  }

  @override
  void dispose() {
    _panelFade.dispose();
    _panelProgress.dispose();
    _motionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    _scheduleCompactHeightMeasurement();

    final body = Column(
      children: [
        _buildHandle(colors),
        _buildChrome(),
        Expanded(
          child: AnimatedBuilder(
            animation: _motionController,
            child: _panelWithMotion(),
            builder: (context, child) => Offstage(
              offstage: widget.compact && _motionController.value == 0,
              child: child,
            ),
          ),
        ),
      ],
    );
    final visibleTray = AnimatedBuilder(
      animation: Listenable.merge([
        _motionController,
        if (widget.heightFraction case final heightFraction?) heightFraction,
      ]),
      child: body,
      builder: (context, child) {
        final progress = _motionController.value;
        final expandedHeight = widget.heightFraction == null
            ? widget.height
            : (widget.viewportHeight ?? widget.height) *
                  widget.heightFraction!.value;
        final panelRange = (expandedHeight - _compactHeight).clamp(
          0.0,
          double.infinity,
        );
        final trayHeight = _compactHeight + panelRange * progress;
        return Material(
          key: ValueKey(
            widget.compact ? 'theme-edit-tray-compact' : 'theme-edit-tray',
          ),
          color: colors.surfaceContainerHigh,
          elevation: 8 + 6 * progress,
          shadowColor: colors.shadow.withValues(alpha: 0.18 + 0.1 * progress),
          borderRadius: context.ledgerShapes.sheetRadius,
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: double.infinity,
            height: trayHeight,
            child: SafeArea(top: false, child: child!),
          ),
        );
      },
    );
    final compactMeasurement = Offstage(
      offstage: true,
      child: SizedBox(
        key: _compactHeightKey,
        width: double.infinity,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [_buildHandle(colors), _buildChrome()],
          ),
        ),
      ),
    );
    return Stack(
      alignment: Alignment.bottomCenter,
      clipBehavior: Clip.none,
      children: [visibleTray, compactMeasurement],
    );
  }

  Widget _buildChrome() => Padding(
    padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
    child: ThemeEditChrome(
      session: widget.session,
      onCancel: widget.onCancel,
      onConfirm: widget.onConfirm,
      saving: widget.saving,
    ),
  );

  Widget _buildHandle(ColorScheme colors) => Semantics(
    label: widget.compact ? '展开编辑面板' : '拖动调整面板高度，点按收起编辑面板',
    button: true,
    child: GestureDetector(
      key: const ValueKey('theme-edit-tray-handle'),
      behavior: HitTestBehavior.opaque,
      onTap: widget.onToggleCompact,
      onVerticalDragUpdate: (details) => widget.onDragBy(details.delta.dy),
      onVerticalDragEnd: (_) => widget.onDragEnd(),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _handleWidth,
                builder: (context, _) => SizedBox(
                  key: const ValueKey('theme-edit-tray-handle-bar'),
                  width: _handleWidth.value,
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.onSurfaceVariant.withValues(alpha: 0.4),
                      borderRadius: context.ledgerShapes.exact(2),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              RotationTransition(
                turns: _handleRotation,
                child: Icon(
                  Icons.keyboard_arrow_down,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  void _scheduleCompactHeightMeasurement() {
    if (_compactHeightMeasurementScheduled) return;
    _compactHeightMeasurementScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _compactHeightMeasurementScheduled = false;
      if (!mounted) return;
      final renderObject = _compactHeightKey.currentContext?.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.hasSize) return;
      final measured = renderObject.size.height;
      if ((measured - _compactHeight).abs() < 0.5) return;
      setState(() => _compactHeight = measured);
    });
  }

  Widget _panelWithMotion() => FadeTransition(
    key: const ValueKey('theme-edit-tray-panel-fade'),
    opacity: _panelFade,
    child: SlideTransition(
      key: const ValueKey('theme-edit-tray-panel-slide'),
      position: _panelSlide,
      child: ScaleTransition(
        key: const ValueKey('theme-edit-tray-panel-scale'),
        scale: _panelScale,
        child: _panel(),
      ),
    ),
  );

  Widget _panel() => KeyedSubtree(
    key: _panelKey,
    child:
        widget.panel ??
        ThemeEditPanel(session: widget.session, device: widget.device),
  );
}
