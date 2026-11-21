import 'package:flutter/material.dart';

/// 取色器自身需要固定光谱与高对比遮罩，不随账本主题变化。
final class PickerColors {
  const PickerColors._();

  static const black = Color(0xFF000000);
  static const white = Color(0xFFFFFFFF);
  static const black54 = Color(0x8A000000);
  static const white54 = Color(0x8AFFFFFF);
  static const white70 = Color(0xB3FFFFFF);

  static const spectrum = <Color>[
    Color(0xFFFF0000),
    Color(0xFFFFFF00),
    Color(0xFF00FF00),
    Color(0xFF00FFFF),
    Color(0xFF0000FF),
    Color(0xFFFF00FF),
    Color(0xFFFF0000),
  ];
}
