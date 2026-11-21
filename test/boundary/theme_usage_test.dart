import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _themeFiles = {
  'theme/ledger_theme.dart',
  'theme/brand_colors.dart',
  'theme/picker_colors.dart',
};
const _radiusHelpers = {
  'widgets/ledger_glass_surface.dart',
  // 背景装饰里的圆角是画面内部几何，不参与组件主题。
  'widgets/ledger_backdrop.dart',
};

bool _matches(File file, Set<String> suffix) {
  final normalized = file.path.replaceAll('\\', '/');
  return suffix.any((item) => normalized.endsWith('/ui/$item'));
}

void main() {
  test('主题颜色、字号与圆角必须走主题角色', () {
    final files = Directory('lib/ui')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    for (final file in files) {
      final themeFile = _matches(file, _themeFiles);
      final radiusHelper = _matches(file, _radiusHelpers);
      final source = file.readAsStringSync();
      if (!themeFile) {
        expect(
          source.contains('LedgerColors.'),
          isFalse,
          reason: '${file.path} 直接引用了默认调色板',
        );
        expect(
          RegExp(r'Color\(0x').hasMatch(source),
          isFalse,
          reason: '${file.path} 有裸 Color(0x...)',
        );
        final withoutTransparent = source.replaceAll('Colors.transparent', '');
        expect(
          RegExp(r'(?<![A-Za-z0-9_])Colors\.').hasMatch(withoutTransparent),
          isFalse,
          reason: '${file.path} 有裸 Colors.xxx',
        );
      }
      if (!themeFile && !radiusHelper) {
        expect(
          RegExp(r'fontSize:\s*[0-9]').hasMatch(source),
          isFalse,
          reason: '${file.path} 有裸数字 fontSize，应使用 context.ledgerType()',
        );
        expect(
          source.contains('BorderRadius.circular('),
          isFalse,
          reason: '${file.path} 有裸 BorderRadius.circular，应使用 LedgerShapes',
        );
        expect(
          source.contains('Radius.circular('),
          isFalse,
          reason: '${file.path} 有裸 Radius.circular，应使用 LedgerShapes',
        );
      }
    }
  });
}
