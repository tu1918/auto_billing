import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// shader 声明错节不会报构建错误，只会在运行时静默回退：
/// 放 assets: 原样拷贝 GLSL 文本，FragmentProgram.fromAsset 抛错 -> 永远毛玻璃。
/// 用这个测试锁住「着色器必须在 shaders: 节」的约定。
void main() {
  test('liquid_glass.frag 声明在 shaders: 节，且不在 assets: 节', () {
    final text = File('pubspec.yaml').readAsStringSync();
    final flutterSection = text.substring(text.indexOf('flutter:\n'));

    final shaders = RegExp(
      r'^  shaders:\n((?:    .*\n)+)',
      multiLine: true,
    ).firstMatch(flutterSection);
    expect(shaders, isNotNull, reason: '缺少 flutter.shaders 节，shader 不会被编译');
    expect(shaders!.group(1)!, contains('shaders/liquid_glass.frag'));

    final assets = RegExp(
      r'^  assets:\n((?:    .*\n)+)',
      multiLine: true,
    ).firstMatch(flutterSection);
    if (assets != null) {
      expect(
        assets.group(1)!,
        isNot(contains('liquid_glass.frag')),
        reason: 'shader 放 assets: 只会拷贝源码不编译，运行时静默回退毛玻璃',
      );
    }
  });

  test('液态玻璃 shader 的 sampler 分支只保留一个返回点', () {
    final text = File('shaders/liquid_glass.frag').readAsStringSync();
    final main = text.substring(text.indexOf('void main() {'));

    // Flutter 对 sampler + main 多 return 会发出 Windows 兼容性告警，
    // 某些后端可能直接编译失败（flutter/flutter#190809）。先剔除注释，
    // 避免说明文字本身影响检查。
    final code = main
        .split('\n')
        .where((line) => !line.trimLeft().startsWith('//'))
        .join('\n');
    expect(RegExp(r'\breturn\b').allMatches(code), isEmpty);
    expect(main.trim(), endsWith('frag_color = color;\n}'));
  });
}
