import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../ports/ui_prefs.dart';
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

  final preset = LiquidGlassPresetScope.maybeOf(context);
  final tray = context.ledgerTrayGlass.trayGlass;
  final style = switch (preset) {
    LiquidGlassPreset.clear => tray.clear,
    LiquidGlassPreset.standard => tray.standard,
    LiquidGlassPreset.rich => tray.rich,
  };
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
