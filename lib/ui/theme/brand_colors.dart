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

/// 规划页的语义色与计划标识色。
///
/// 灰与黄是占用色，只表示「已完成 / 未完成」；计划独立色不包含这两类，
/// 也不包含每日超额红与结余绿。计划色固定不跟随主题，保证同一计划在
/// 列表和收支日历里始终是同一种颜色。
abstract final class PlanningColors {
  static const completed = Color(0xFFA5A8AD);
  static const completedSurface = Color(0xFFE9EAEC);
  static const completedBorder = Color(0xFFD9DBDE);
  static const unfinished = Color(0xFFD99A00);
  static const unfinishedSurface = Color(0xFFF8C94C);
  static const unfinishedText = Color(0xFF8A6100);
  static const over = Color(0xFFD14343);
  static const under = Color(0xFF0E9F6E);

  /// 计划独立色。顺序固定；灰色、黄色、红色、绿色都不在表内。
  static const palette = <int>[
    0xFF2F6BFF,
    0xFF00A6C8,
    0xFF7C5CFC,
    0xFFB14CF0,
    0xFFE1569D,
    0xFFF07A25,
    0xFF5865E0,
    0xFF0E8FA8,
    0xFF9B5DE5,
    0xFFE86A33,
    0xFF3D8BFD,
    0xFF8E44AD,
    0xFFD94F8A,
    0xFF2B9EB3,
  ];
}
