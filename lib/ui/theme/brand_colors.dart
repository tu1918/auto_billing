import 'package:flutter/material.dart';

/// 平台品牌色固定，不跟随主题；换成主题色会失去渠道识别度。
abstract final class BrandColors {
  static const wechat = Color(0xFF07C160);
  static const alipay = Color(0xFF1677FF);
  static const jd = Color(0xFFE1251B);
  static const meituan = Color(0xFFFFB300);
  static const douyin = Color(0xFF161823);
}
