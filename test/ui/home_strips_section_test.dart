import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive_window_dues.dart';
import 'package:flowledger/domain/model/home_strips.dart';
import 'package:flowledger/ui/widgets/home_strips_section.dart';

WindowDues _dues({int receivable = 0, int payable = 0, int transfer = 0}) =>
    WindowDues(
      receivableCents: receivable,
      receivableCount: receivable == 0 ? 0 : 1,
      payableCents: payable,
      payableCount: payable == 0 ? 0 : 1,
      plannedTransferCents: transfer,
      plannedTransferCount: transfer == 0 ? 0 : 1,
    );

Future<void> _pump(
  WidgetTester tester, {
  required HomeStripsSettings settings,
  WindowDues? month,
  WindowDues? upcoming,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: HomeStripsSection(
          month:
              month ?? _dues(receivable: 30000, payable: 20000, transfer: 5000),
          upcoming: upcoming ?? _dues(receivable: 8000, payable: 6000),
          settings: settings,
          upcomingLabel: '未来 7 天',
          onOpenReceivables: () {},
          onOpenPayables: () {},
          onOpenPlannedTransfers: () {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('ST-01 默认配置显示本月待收待还，不显示预计转移', (tester) async {
    await _pump(tester, settings: const HomeStripsSettings.fallback());
    expect(find.text('本月待收'), findsOneWidget);
    expect(find.text('本月待还'), findsOneWidget);
    expect(find.text('本月预计转移'), findsNothing);
    expect(find.text('未来 7 天待收待还'), findsNothing);
    expect(find.text('¥ 300.00'), findsOneWidget);
    expect(find.text('¥ 200.00'), findsOneWidget);
  });

  testWidgets('ST-02 打开预计转移与自定义窗口后显示对应条目', (tester) async {
    await _pump(
      tester,
      settings: const HomeStripsSettings(
        monthPlannedTransfer: true,
        upcomingDues: true,
        upcomingDays: 7,
      ),
    );
    expect(find.text('本月预计转移'), findsOneWidget);
    expect(find.text('¥ 50.00'), findsOneWidget);
    expect(find.text('未来 7 天待收待还'), findsOneWidget);
    expect(find.text('¥ 140.00'), findsOneWidget);
  });

  testWidgets('ST-03 全部关闭时整块收起，编辑入口只在顶栏', (tester) async {
    await _pump(
      tester,
      settings: const HomeStripsSettings(
        monthReceivable: false,
        monthPayable: false,
        monthPlannedTransfer: false,
        upcomingDues: false,
      ),
    );
    // 编辑入口统一收在首页顶栏「更多工具」里，没有数字时不留空卡。
    expect(find.byKey(const ValueKey('home-strips')), findsNothing);
    expect(find.byKey(const ValueKey('strip-edit')), findsNothing);
    expect(find.text('本月待收'), findsNothing);
    expect(find.text('本月待还'), findsNothing);
  });

  testWidgets('ST-04 编辑弹层切换开关并返回新配置', (tester) async {
    // 弹层内容比默认 800×600 高，用手机高度。
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    HomeStripsSettings? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async {
                  result = await showHomeStripsEditSheet(
                    context,
                    settings: const HomeStripsSettings.fallback(),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('strip-toggle-month-transfer')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('strip-edit-done')));
    await tester.pumpAndSettle();

    expect(result?.monthPlannedTransfer, isTrue);
    expect(result?.monthReceivable, isTrue);
  });
}
