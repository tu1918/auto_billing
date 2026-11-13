import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试默认的 800×600 放不下首页的资产卡、月份页签和当天流水。
/// 只补高度，保留用例自己设置的宽度，手机宽度用例不能被拉宽。
void usePhoneHeight(WidgetTester tester) {
  final dpr = tester.view.devicePixelRatio;
  final logical = tester.view.physicalSize / dpr;
  tester.view.physicalSize =
      Size(logical.width, logical.height < 900 ? 900 : logical.height) * dpr;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}
