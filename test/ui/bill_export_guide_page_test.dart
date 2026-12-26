import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ui/pages/bill_export_guide_page.dart';

void main() {
  for (final source in BillExportGuideSource.values) {
    final steps = BillExportGuidePage.stepsOf(source);

    testWidgets('${source.pageTitle}：步骤逐条列出并可滚到最后一步', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: BillExportGuidePage(source: source)),
      );
      await tester.pumpAndSettle();

      expect(find.text(source.pageTitle), findsOneWidget);
      expect(find.text(steps.first.title), findsOneWidget);
      expect(
        find.byKey(ValueKey('bill-export-guide-${source.name}-step-1')),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is AssetImage &&
              (widget.image as AssetImage).assetName == steps.first.asset,
        ),
        findsOneWidget,
      );

      final last = steps.last;
      await tester.scrollUntilVisible(
        find.text(last.title),
        600,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(last.title), findsOneWidget);
      expect(
        find.byKey(
          ValueKey('bill-export-guide-${source.name}-step-${steps.length}'),
        ),
        findsOneWidget,
      );
    });

    test('${source.pageTitle}：每张截图都打包进了 assets', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      for (final step in steps) {
        final data = await rootBundle.load(step.asset);
        expect(data.lengthInBytes, greaterThan(0), reason: step.asset);
      }
    });
  }
}
