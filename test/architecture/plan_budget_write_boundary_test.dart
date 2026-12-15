import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('规划总览的新增预算入口不再调用旧预算创建用例', () {
    final source = File('lib/ui/pages/planning_overview_page.dart')
        .readAsStringSync();
    expect(
      source,
      isNot(contains('BudgetUseCase(session: widget.session).create')),
    );
    expect(source, contains('createUnifiedBudgetFromEntry'));
    expect(source, contains('budgetForRange'));
  });

  test('首页新增预算复用同一个适配器和统一写入口', () {
    final source = File('lib/ui/pages/home_page.dart').readAsStringSync();
    expect(
      source,
      isNot(contains('BudgetUseCase(session: widget.session).create')),
    );
    expect(source, contains('createUnifiedBudgetFromEntry'));
  });

  test('独立预算页也复用统一创建适配器', () {
    final source = File('lib/ui/pages/budget_page.dart').readAsStringSync();
    expect(source, isNot(contains('BudgetUseCase(session: widget.session).create')));
    expect(source, contains('createUnifiedBudgetFromEntry'));
  });
}
