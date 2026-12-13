import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../ports/ui_prefs.dart';
import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'glass_effect.dart';

/// Settings controls keep the same interaction language in both glass modes.
///
/// Liquid mode uses the package's full optics. Regular mode deliberately keeps
/// the package press/spring behaviour but disables refraction, chromatic
/// aberration and lighting so it stays cheap and visually close to a normal
/// Material surface.
GlassEffectMode ledgerGlassModeOf(BuildContext context) {
  if (MediaQuery.highContrastOf(context)) return GlassEffectMode.regular;
  return GlassEffectScope.maybeOf(context);
}

bool ledgerUsesLiquidGlass(BuildContext context) =>
    ledgerGlassModeOf(context) == GlassEffectMode.liquid;

GlassQuality ledgerGlassQualityOf(
  BuildContext context, {
  GlassQuality liquid = GlassQuality.premium,
  GlassQuality regular = GlassQuality.minimal,
}) => ledgerUsesLiquidGlass(context) ? liquid : regular;

GlassSurfaceStyle ledgerGlassButtonStyleOf(BuildContext context) =>
    ledgerUsesLiquidGlass(context)
    ? GlassSurfaceStyle.glass
    : GlassSurfaceStyle.solid;

LiquidGlassSettings ledgerGlassSettingsOf(
  BuildContext context, {
  required Color tint,
  bool opaqueRegular = true,
}) {
  if (!ledgerUsesLiquidGlass(context)) {
    return LiquidGlassSettings(
      glassColor: opaqueRegular ? tint : tint.withValues(alpha: 0.08),
      thickness: 0,
      blur: 0,
      frost: 0,
      chromaticAberration: 0,
      lightIntensity: 0,
      ambientStrength: 0,
      ambientRim: 0,
      fresnelStrength: 0,
      refractiveIndex: 1,
      saturation: 1,
      glowIntensity: 0,
      shadowElevation: 0,
      shadow: const <BoxShadow>[],
      rimLight: 0,
      bodyShade: 0,
    );
  }

  final strength = LiquidGlassStrengthScope.maybeOf(context);
  final style = context.ledgerTrayGlass.trayGlass.liquidAtStrength(strength);
  final base = LiquidGlassSettings.ios27(context);
  return base.copyWith(
    glassColor: tint.withValues(
      alpha: style.opacity.clamp(0.08, 0.72).toDouble(),
    ),
    thickness: 24 + style.refraction * 16,
    refractiveIndex: 1.16 + style.refraction.clamp(0, 1) * 0.18,
    chromaticAberration: style.dispersion.clamp(0, 1) * 0.16,
    frost: style.frost,
    saturation: style.saturation,
    rimLight: style.highlight,
  );
}

/// 复用底部托盘的材质参数。顶栏浮层与托盘属于同一层系统控件，
/// 液态 / 常规档位、透明度和模糊都应保持一致。
LiquidGlassSettings ledgerTraySurfaceSettingsOf(
  BuildContext context, {
  required Color tint,
  bool reduceEffects = false,
}) {
  final preset = LiquidGlassPresetScope.maybeOf(context);
  final tray = context.ledgerTrayGlass.trayGlass;
  final liquidStyle = switch (preset) {
    LiquidGlassPreset.clear => tray.clear,
    LiquidGlassPreset.standard => tray.standard,
    LiquidGlassPreset.rich => tray.rich,
  };
  final style = context.ledgerComponentStyle(ThemeComponentKind.navigation);
  if (ledgerGlassModeOf(context) == GlassEffectMode.liquid && !reduceEffects) {
    return LiquidGlassSettings.ios27(context).copyWith(
      glassColor: tint.withValues(alpha: liquidStyle.opacity),
      thickness: 24 + liquidStyle.refraction * 16,
      refractiveIndex: 1.16 + liquidStyle.refraction * 0.18,
      chromaticAberration: liquidStyle.dispersion * 0.16,
      frost: liquidStyle.frost,
      saturation: liquidStyle.saturation,
      rimLight: liquidStyle.highlight,
    );
  }
  final regular = tray.regular;
  final explicitRegular = context.ledgerTrayGlass.explicit && regular != null;
  return LiquidGlassSettings.ios27(context).copyWith(
    glassColor: tint.withValues(
      alpha: reduceEffects
          ? 1
          : explicitRegular
          ? regular.opacity
          : style?.opacity ?? context.ledgerEffects.navigationSurfaceOpacity,
    ),
    thickness: 0,
    blur: reduceEffects
        ? 0
        : explicitRegular
        ? regular.blur
        : style?.blur ?? context.ledgerEffects.navigationBlurSigma,
    saturation: reduceEffects ? 1 : regular?.saturation ?? 1,
    frost: 0,
    chromaticAberration: 0,
    refractiveIndex: 1,
    lightIntensity: 0,
    ambientStrength: 0,
    fresnelStrength: 0,
    shadowElevation: 0,
    shadow: const <BoxShadow>[],
  );
}
