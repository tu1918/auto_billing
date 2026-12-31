import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/page_shell.dart';
import 'package:flowledger/domain/model/privacy.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/ports/ui_prefs.dart';

void main() {
  test('首页预算进度引用默认自动，设置后新实例读回', () async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    expect(prefs.homeBudgetRef, isNull);

    await prefs.setHomeBudgetRef('rule:r1');
    expect(prefs.homeBudgetRef, 'rule:r1');

    final reopened = UiPrefsUseCase(store: store);
    await reopened.load();
    expect(reopened.homeBudgetRef, 'rule:r1');

    await reopened.setHomeBudgetRef(null);
    expect(reopened.homeBudgetRef, isNull);
    final cleared = UiPrefsUseCase(store: store);
    await cleared.load();
    expect(cleared.homeBudgetRef, isNull);
  });

  test('账户功能首次按已有账户证据决定并持久化', () async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();

    expect(prefs.accountTrackingPreference, isNull);
    expect(
      await prefs.ensureAccountTrackingEnabled(hasAccountEvidence: true),
      isTrue,
    );
    expect(prefs.accountTrackingPreference, isTrue);

    final reopened = UiPrefsUseCase(store: store);
    await reopened.load();
    expect(reopened.accountTrackingPreference, isTrue);

    await reopened.setAccountTrackingEnabled(false);
    final disabled = UiPrefsUseCase(store: store);
    await disabled.load();
    expect(disabled.accountTrackingPreference, isFalse);
  });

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

  test('页面骨架默认底部托盘，切换后新实例读回', () async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    expect(prefs.pageShell, PageShell.tray);

    await prefs.setPageShell(PageShell.ios);
    expect(prefs.pageShell, PageShell.ios);

    final reopened = UiPrefsUseCase(store: store);
    await reopened.load();
    expect(reopened.pageShell, PageShell.ios);
  });

  test('玻璃模式默认常规，液态玻璃强度默认标准并可读回', () async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    expect(prefs.glassEffectMode, GlassEffectMode.regular);
    expect(prefs.liquidGlassStrength, defaultLiquidGlassStrength);

    await prefs.setGlassEffectMode(GlassEffectMode.liquid);
    await prefs.setLiquidGlassStrength(1.0);

    final reopened = UiPrefsUseCase(store: store);
    await reopened.load();
    expect(reopened.glassEffectMode, GlassEffectMode.liquid);
    expect(reopened.liquidGlassStrength, 1.0);
  });

  test('待办已读标记写入后新实例读回', () async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    expect(prefs.isTodoUnread('batch:x'), isTrue);

    await prefs.markTodoRead('batch:x');
    expect(prefs.isTodoUnread('batch:x'), isFalse);
    await prefs.markTodosRead(['batch:y', ' gap:z ']);

    final reopened = UiPrefsUseCase(store: store);
    await reopened.load();
    expect(reopened.isTodoUnread('batch:x'), isFalse);
    expect(reopened.isTodoUnread('batch:y'), isFalse);
    expect(reopened.isTodoUnread('gap:z'), isFalse);
    expect(reopened.isTodoUnread('gap:y'), isTrue);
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

  test('隐私同意默认未取得，接受后版本匹配才有效', () async {
    final store = MemoryUiPrefsStore(consented: false);
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();

    expect(prefs.privacyAccepted, isFalse);
    expect(prefs.privacyDeclined, isFalse);
    expect(prefs.privacyDecided, isFalse);
    expect(prefs.pageReadEnabled, isFalse);

    await prefs.acceptPrivacy(at: DateTime.utc(2026, 11, 17, 8));
    expect(prefs.privacyAccepted, isTrue);
    expect(prefs.privacyConsent?.policyVersion, privacyPolicyVersion);

    final reopened = UiPrefsUseCase(store: store);
    await reopened.load();
    expect(reopened.privacyAccepted, isTrue);
  });

  test('拒绝后不再弹窗，撤回同意会关掉页面能力', () async {
    final store = MemoryUiPrefsStore(consented: false);
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();
    await prefs.acceptPrivacy();
    await prefs.setPageReadEnabled(true);
    await prefs.setPageOcrEnabled(true);
    expect(prefs.pageReadEnabled, isTrue);
    expect(prefs.pageOcrEnabled, isTrue);

    await prefs.revokePrivacy();
    expect(prefs.privacyAccepted, isFalse);
    expect(prefs.privacyDeclined, isTrue);
    expect(prefs.pageReadEnabled, isFalse);
    expect(prefs.pageOcrEnabled, isFalse);

    final reopened = UiPrefsUseCase(store: store);
    await reopened.load();
    expect(reopened.privacyDecided, isTrue);
    expect(reopened.privacyAccepted, isFalse);
  });

  test('政策版本更新后旧同意失效，需要重新同意', () async {
    final store = MemoryUiPrefsStore();
    final oldPrefs = UiPrefsUseCase(store: store);
    await oldPrefs.load();
    expect(oldPrefs.privacyAccepted, isTrue);

    final next = UiPrefsUseCase(store: store, policyVersion: '2027-01-01');
    await next.load();
    expect(next.privacyAccepted, isFalse);
    expect(next.privacyDecided, isFalse);
    expect(next.pageReadEnabled, isFalse);
  });

  test('截图 OCR 依赖页面文字读取', () async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore(consented: false));
    await prefs.load();
    await prefs.acceptPrivacy();

    await prefs.setPageOcrEnabled(true);
    expect(prefs.pageOcrEnabled, isFalse);

    await prefs.setPageReadEnabled(true);
    await prefs.setPageOcrEnabled(true);
    expect(prefs.pageOcrEnabled, isTrue);

    await prefs.setPageReadEnabled(false);
    expect(prefs.pageReadEnabled, isFalse);
    expect(prefs.pageOcrEnabled, isFalse);
  });
}
