/// 右下角记一笔浮动按钮的显示、位置与外观。
///
/// 悬浮加号是记一笔的唯一入口，用 [enabled] 手动开关，默认开启。
/// 颜色不单独配置，始终跟随当前页面种子色与对应的前景色。
/// 位置用 0~1 的相对坐标，右上角是 (1, 1)，左上角是 (0, 0)；
/// 页面会把坐标落到实际可用区域里，因此换屏幕尺寸也不会跑出边界。
enum FabShape { circle, rounded, square }

final class FabSettings {
  const FabSettings({
    this.enabled = true,
    this.x = 1,
    this.y = 1,
    this.icon = 'add_rounded',
    this.size = 56,
    this.shape = FabShape.circle,
  });

  final bool enabled;
  final double x;
  final double y;
  final String icon;
  final double size;
  final FabShape shape;

  FabSettings copyWith({
    bool? enabled,
    double? x,
    double? y,
    String? icon,
    double? size,
    FabShape? shape,
  }) => FabSettings(
    enabled: enabled ?? this.enabled,
    x: (x ?? this.x).clamp(0.0, 1.0),
    y: (y ?? this.y).clamp(0.0, 1.0),
    icon: icon ?? this.icon,
    size: (size ?? this.size).clamp(40.0, 96.0),
    shape: shape ?? this.shape,
  );
}
