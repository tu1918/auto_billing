import 'package:flutter/material.dart';

/// 平台品牌色固定，不跟随主题；换成主题色会失去渠道识别度。
abstract final class BrandColors {
  static const wechat = Color(0xFF07C160);
  static const alipay = Color(0xFF1677FF);
  static const jd = Color(0xFFE1251B);
  static const meituan = Color(0xFFFFB300);
  static const douyin = Color(0xFF161823);
}

/// 设置行图标块的稳定语义色（iOS 系统色板，规范 §9.2）。
/// 固定不跟随主题，保证分组图标长期可识别。
abstract final class SettingsIconColors {
  static const blue = Color(0xFF007AFF);
  static const purple = Color(0xFFAF52DE);
  static const teal = Color(0xFF30B0C7);
  static const orange = Color(0xFFFF9500);
  static const green = Color(0xFF34C759);
  static const gray = Color(0xFF8E8E93);
}
