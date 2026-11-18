/// 右下角记一笔浮动按钮的显示、位置与外观。
///
/// 位置用 0~1 的相对坐标，右上角是 (1, 1)，左上角是 (0, 0)；
/// 页面会把坐标落到实际可用区域里，因此换屏幕尺寸也不会跑出边界。
enum FabVisibility {
  /// 跟随页面骨架：紧凑骨架显示，托盘与 iOS 骨架自带入口时不重复显示。
  followShell,

  /// 任何骨架都显示。
  always,

  /// 任何骨架都不显示。
  hidden,
}

enum FabShape { circle, rounded, square }

final class FabSettings {
  const FabSettings({
    this.visibility = FabVisibility.followShell,
    this.x = 1,
    this.y = 1,
    this.icon = 'add_rounded',
    this.size = 56,
    this.shape = FabShape.circle,
    this.background,
    this.foreground,
  });

  final FabVisibility visibility;
  final double x;
  final double y;
  final String icon;
  final double size;
  final FabShape shape;
  final int? background;
  final int? foreground;

  FabSettings copyWith({
    FabVisibility? visibility,
    double? x,
    double? y,
    String? icon,
    double? size,
    FabShape? shape,
    int? background,
    int? foreground,
    bool clearBackground = false,
    bool clearForeground = false,
  }) => FabSettings(
    visibility: visibility ?? this.visibility,
    x: (x ?? this.x).clamp(0.0, 1.0),
    y: (y ?? this.y).clamp(0.0, 1.0),
    icon: icon ?? this.icon,
    size: (size ?? this.size).clamp(40.0, 96.0),
    shape: shape ?? this.shape,
    background: clearBackground ? null : background ?? this.background,
    foreground: clearForeground ? null : foreground ?? this.foreground,
  );
}
