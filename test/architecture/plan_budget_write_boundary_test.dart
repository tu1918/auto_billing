import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('规划页已删除，收入 / 分配规则页不再保留页内旧创建入口', () {
    expect(
      File('lib/ui/pages/planning_overview_page.dart').existsSync(),
      isFalse,
    );
    final source = File(
      'lib/ui/pages/rule_management_page.dart',
    ).readAsStringSync();
    expect(
      source,
      isNot(contains('BudgetUseCase(session: widget.session).create')),
    );
    // 新建支出预算走统一预算适配器（周期预算规则），不再是旧预算入口。
    expect(source, contains('createUnifiedBudgetFromEntry'));
    expect(source, contains('showBudgetEntryDialog'));
    expect(source, isNot(contains('planning-add-plan')));
    expect(source, isNot(contains("ValueKey('plan-add')")));
  });

  test('首页不再保留创建预算入口', () {
    final source = File('lib/ui/pages/home_page.dart').readAsStringSync();
    expect(
      source,
      isNot(contains('BudgetUseCase(session: widget.session).create')),
    );
    expect(source, isNot(contains('createUnifiedBudgetFromEntry')));
    expect(source, isNot(contains('showBudgetEntryDialog')));
  });

  test('独立预算页也复用统一创建适配器', () {
    final source = File('lib/ui/pages/budget_page.dart').readAsStringSync();
    expect(
      source,
      isNot(contains('BudgetUseCase(session: widget.session).create')),
    );
    expect(source, contains('createUnifiedBudgetFromEntry'));
  });

  test('计划预算页面不直接追加事件或复制账户余额', () {
    final files = Directory('lib/ui')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(source, isNot(contains('tx.append(')), reason: file.path);
      expect(
        source,
        isNot(matches(RegExp(r'balancesCents\[[^\]]+\]\s*='))),
        reason: '${file.path} 只能读取账户视图，不能写余额表',
      );
    }
  });

  test('UI 不再通过旧用例直接创建预算或专项目标', () {
    const explicitLegacyBridges = {
      'lib/ui/pages/account_detail_page.dart',
      'lib/ui/pages/home_page.dart',
      'lib/ui/pages/party_detail_page.dart',
      'lib/ui/pages/plan_detail_page.dart',
      'lib/ui/pages/planning_page.dart',
      'lib/ui/widgets/advance_plan_menu.dart',
    };
    final files = Directory('lib/ui')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    for (final file in files) {
      // 这些入口仍负责账户归还、往来或旧目标的显式兼容分支；预算和普通
      // 收支必须先在适配器里分流，只有走到账户/往来/旧目标分支才会调用旧接口。
      if (explicitLegacyBridges.contains(file.path)) continue;
      final source = file.readAsStringSync();
      expect(
        source,
        isNot(contains('BudgetUseCase(session: widget.session).create')),
        reason: file.path,
      );
      expect(source, isNot(contains('PlanUseCase(session: widget.session)\n')));
      expect(source, isNot(contains('.addFutureFlow(')), reason: file.path);
      expect(source, isNot(contains('.createRecurring(')), reason: file.path);
    }
  });
}
