import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';

void main() {
  test('识别解压码开关默认开启，关闭后新实例读回', () async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    expect(prefs.autoRecognizePasswords, isTrue);

    await prefs.setAutoRecognizePasswords(false);
    expect(prefs.billArchiveRecoveryVersion, 0);
    await prefs.setBillArchiveRecoveryVersion(1);

    final reopened = UiPrefsUseCase(store: store);
    await reopened.load();
    expect(reopened.autoRecognizePasswords, isFalse);
    expect(reopened.billArchiveRecoveryVersion, 1);
  });

  test('I-13 iOS 引导完成标记写入后新实例可读', () async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    expect(prefs.iosOnboardingCompleted, isFalse);

    final completedAt = DateTime.utc(2026, 11, 15, 6, 30);
    await prefs.completeIosOnboarding(at: completedAt);
    expect(prefs.iosOnboardingCompleted, isTrue);

    final reopened = UiPrefsUseCase(store: store);
    await reopened.load();
    expect(reopened.iosOnboardingCompleted, isTrue);
  });

  test('统计口径默认经济实质，切换后新实例读回', () async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    expect(prefs.statsBasis, StatsBasis.economic);

    await prefs.setStatsBasis(StatsBasis.cashFlow);
    expect(prefs.statsBasis, StatsBasis.cashFlow);

    final reopened = UiPrefsUseCase(store: store);
    await reopened.load();
    expect(reopened.statsBasis, StatsBasis.cashFlow);
  });
}
