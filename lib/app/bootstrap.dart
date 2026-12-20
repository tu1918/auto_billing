import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../application/capture/capture_commit_service.dart';
import '../application/capture/capture_runner.dart';
import '../application/capture/watcher_parsers.dart';
import '../application/capture/watcher_registry.dart';
import '../application/recognition/account_recognition_post_processor.dart';
import '../application/recognition/recognition_registry.dart';
import '../application/session/ledger_session.dart';
import '../application/usecases/account_prefs.dart';
import '../application/usecases/backfill_wechat_transfer_received_at.dart';
import '../application/usecases/bill_archive.dart';
import '../application/usecases/budget_cleanup.dart';
import '../application/usecases/bill_password_feedback.dart';
import '../application/usecases/bill_passwords.dart';
import '../application/usecases/add_txn.dart';
import '../application/usecases/capture_events.dart';
import '../application/usecases/claim_account.dart';
import '../application/usecases/delete_txn.dart';
import '../application/usecases/edit_txn.dart';
import '../application/usecases/import_from_mailbox.dart';
import '../application/usecases/import_local_bills.dart';
import '../application/usecases/link_paths.dart';
import '../application/usecases/page_extensions.dart';
import '../application/usecases/plan_migration.dart';
import '../application/usecases/replay_parses.dart';
import '../application/usecases/retention.dart';
import '../application/usecases/theme_extensions.dart';
import '../application/usecases/mail_settings.dart';
import '../application/usecases/merge_accounts.dart';
import '../application/usecases/merge_txns.dart';
import '../application/usecases/ui_prefs.dart';
import '../core/clock.dart';
import '../domain/derivation_config.dart';
import '../domain/model/draft.dart';
import '../domain/model/ledger_view.dart';
import '../domain/model/op.dart';
import '../domain/parser/notify.dart';
import '../domain/parser/page_extension.dart';
import '../domain/parser/sms.dart';
import '../infra/capture/android_billing_watcher.dart';
import '../infra/capture/android_capture_signals.dart';
import '../infra/capture/android_password_ball.dart';
import '../infra/capture/ios_file_billing_watcher.dart';
import '../infra/capture/ios_capture_signals.dart';
import '../infra/capture/page_words_channel.dart';
import '../infra/capture/unsupported_billing_watcher.dart';
import '../infra/capture/unsupported_capture_signals.dart';
import '../infra/device/android_device_bridge.dart';
import '../infra/device/ios_device_bridge.dart';
import '../infra/device/unsupported_device_bridge.dart';
import '../infra/diag/file_diagnostics.dart';
import '../infra/diag/capture_trace.dart';
import '../infra/mail/file_bill_inbox.dart';
import '../infra/mail/imap_mailbox_source.dart';
import '../infra/mail/zip_bill_unpacker.dart';
import '../infra/notify/android_bill_password_notifier.dart';
import '../infra/notify/android_txn_notifier.dart';
import '../infra/notify/app_notice_center.dart';
import '../infra/notify/ios_bill_password_notifier.dart';
import '../infra/notify/ios_txn_notifier.dart';
import '../infra/notify/local_notification_plan_reminder_scheduler.dart';
import '../infra/notify/unsupported_bill_password_notifier.dart';
import '../infra/notify/unsupported_txn_notifier.dart';
import '../infra/parser/page_extension_store.dart';
import '../infra/privacy/file_local_data.dart';
import '../infra/privacy/file_privacy_marker.dart';
import '../infra/secure/flutter_secure_store.dart';
import '../infra/store/account_prefs_store.dart';
import '../infra/store/file_bill_archive_store.dart';
import '../infra/store/file_bill_password_store.dart';
import '../infra/store/file_ui_prefs_store.dart';
import '../infra/store/ledger_storage_selector.dart';
import '../infra/store/sqlite_projection_store.dart';
import '../infra/text/text_decoder.dart';
import '../infra/theme/theme_extension_store.dart';
import '../ports/bill_password_notifier.dart';
import '../ports/billing_watcher.dart';
import '../ports/device_bridge.dart';
import '../ports/diagnostics.dart';
import '../ports/local_data.dart';
import '../ports/password_ball.dart';
import '../ports/plan_reminder_scheduler.dart';
import '../ports/txn_notifier.dart';
import 'app_features.dart';
import 'app_notice_bar.dart';

/// 启动时装配好的依赖。界面只读取这里暴露的数据。
final class BootData {
  const BootData({
    required this.session,
    required this.dataDirectory,
    required this.diagnostics,
    required this.mailSettings,
    required this.mailImport,
    required this.localBillsImport,
    required this.claimAccount,
    required this.accountPrefs,
    required this.mergeAccounts,
    required this.editTxn,
    required this.confirmTxnMerge,
    required this.rejectTxnMerge,
    required this.linkPaths,
    required this.addTxn,
    required this.deleteTxn,
    required this.captureRunner,
    required this.deviceBridge,
    required this.notifier,
    required this.uiPrefs,
    required this.billPasswords,
    required this.billArchive,
    required this.localData,
    this.features = AppFeatures.all,
    this.passwordBall,
    this.pageExtensions,
    this.themePacks,
    this.reminderScheduler,
  });

  final LedgerSession session;
  final Directory dataDirectory;
  final Diagnostics diagnostics;
  final MailSettingsUseCase mailSettings;
  final ImportFromMailboxUseCase mailImport;
  final ImportLocalBillsUseCase localBillsImport;
  final ClaimAccountUseCase claimAccount;
  final AccountPrefsUseCase accountPrefs;
  final MergeAccountsUseCase mergeAccounts;
  final EditTxnUseCase editTxn;
  final ConfirmTxnMergeUseCase confirmTxnMerge;
  final RejectTxnMergeUseCase rejectTxnMerge;
  final LinkPathsUseCase linkPaths;
  final AddTxnUseCase addTxn;
  final DeleteTxnUseCase deleteTxn;
  final CaptureRunner captureRunner;
  final DeviceBridge deviceBridge;
  final TxnNotifier notifier;
  final UiPrefsUseCase uiPrefs;
  final BillPasswords billPasswords;
  final BillArchive billArchive;
  final LocalData localData;
  final AppFeatures features;
  final PasswordBall? passwordBall;
  final PageExtensionService? pageExtensions;
  final ThemeExtensionService? themePacks;

  /// 计划前一天提醒的跨进程预约能力；测试默认不启用。
  final PlanReminderScheduler? reminderScheduler;
}

Future<BootData> bootstrap() async {
  final support = await getApplicationSupportDirectory();
  final ledgerDirectory = Directory(
    '${support.path}${Platform.pathSeparator}ledger',
  );
  await ledgerDirectory.create(recursive: true);

  final diagnostics = FileDiagnostics(
    directory: Directory('${support.path}${Platform.pathSeparator}diagnostics'),
    sharedCaptureLogPaths: Platform.isIOS ? _iosCaptureLogPaths : null,
  );

  try {
    diagnostics.log(LogLevel.info, 'app_start');
    if (Platform.isAndroid) {
      await _injectPageWords(diagnostics);
    }
    final storage = await selectLedgerStorage(ledgerDirectory);
    final store = storage.store;
    diagnostics.log(
      storage.isReadOnly ? LogLevel.warning : LogLevel.info,
      storage.isReadOnly ? 'ledger_storage_read_only' : 'ledger_storage',
      {
        'backend': storage.description,
        'migratedFromJsonl': storage.migratedFromJsonl,
        if (storage.migrationFailure case final failure?)
          'migrationFailure': failure,
      },
    );
    final projectionStore = SqliteProjectionStore(
      file: File('${ledgerDirectory.path}${Platform.pathSeparator}projection.sqlite3'),
    );
    final accountPrefsStore = FileAccountPrefsStore(directory: support);
    final secure = FlutterSecureStore();
    final uiPrefs = UiPrefsUseCase(
      store: FileUiPrefsStore(directory: support),
      privacyMarker: FilePrivacyMarker(
        directory: support,
        onWritten: Platform.isIOS ? _mirrorIosPrivacyConsent : null,
      ),
    );
    await uiPrefs.load();
    final themePacks = ThemeExtensionService(
      store: ThemeExtensionStore(
        directory: Directory('${support.path}${Platform.pathSeparator}themes'),
      ),
    );
    try {
      await themePacks.load();
      final savedThemeId = uiPrefs.themeId;
      final themeId = resolveThemeId(savedThemeId, themePacks);
      if (savedThemeId != null && themeId == null) {
        await uiPrefs.setThemeId(null);
        diagnostics.log(LogLevel.warning, 'theme_pack_missing', {
          'saved': savedThemeId,
        });
      }
    } catch (error) {
      diagnostics.log(LogLevel.warning, 'theme_pack_load_failed', {
        'error': '$error',
      });
    }
    final passwordBall = Platform.isAndroid
        ? const AndroidPasswordBall()
        : null;
    if (passwordBall != null) {
      try {
        if (!uiPrefs.privacyAccepted) {
          // 未同意或已撤回：悬浮球也不能在系统界面上读取文字。
          await passwordBall.setEnabled(false);
        } else {
          final native = await passwordBall.isEnabled();
          if (native == false && uiPrefs.autoRecognizePasswords) {
            // 长按关闭过悬浮球：以原生侧为准，避免下次启动又把球打开。
            await uiPrefs.setAutoRecognizePasswords(false);
          } else if (uiPrefs.autoRecognizePasswords) {
            await passwordBall.setEnabled(true);
          } else {
            await passwordBall.setEnabled(false);
          }
        }
      } catch (error) {
        diagnostics.log(LogLevel.warning, 'capture.password_ball_sync_failed', {
          'error': '$error',
        });
      }
    }
    final billPasswords = BillPasswords(
      store: FileBillPasswordStore(directory: support),
      clock: const SystemClock(),
    );
    await billPasswords.load();
    final billArchive = BillArchive(
      store: FileBillArchiveStore(directory: support),
    );
    await billArchive.load();
    final appDefaults = await accountPrefsStore.loadAppDefaults();
    final session = LedgerSession(
      store: store,
      clock: const SystemClock(),
      idGen: UuidV7IdGen(),
      deviceId: await _deviceId(ledgerDirectory),
      config: DerivationConfig(appDefaultAccounts: appDefaults),
      projectionStore: projectionStore,
    );
    await session.load();
    // 旧计划迁到统一节点：迁移幂等，已处理过的来源直接跳过，失败不挡启动。
    try {
      final migration = await PlanMigrationUseCase(session: session).migrate();
      final migrated =
          migration.migratedPlans +
          migration.migratedFlows +
          migration.migratedBudgets +
          migration.migratedRules;
      final pending =
          migration.pendingPlans +
          migration.pendingFlows +
          migration.pendingBudgets +
          migration.pendingRules;
      if (migrated > 0 || pending > 0) {
        diagnostics.log(LogLevel.info, 'plan_migration', {
          'migrated': migrated,
          'pending': pending,
        });
      }
    } on Object catch (error) {
      diagnostics.log(LogLevel.warning, 'plan_migration_failed', {
        'error': '$error',
      });
    }
    final cleanup = BudgetCleanupUseCase(session: session);
    // 只清旧 BudgetPlan；统一预算节点已重新成为正式入口，不能每次启动封存。
    final removedLegacyBudgets = await cleanup.closeLegacyBudgets();
    if (removedLegacyBudgets > 0) {
      diagnostics.log(LogLevel.info, 'legacy_budgets_closed', {
        'legacyPlans': removedLegacyBudgets,
      });
    }
    final accountTrackingEnabled = await uiPrefs.ensureAccountTrackingEnabled(
      hasAccountEvidence: session.evidence.decisions.any(
        (op) => op is AccountClaimed,
      ),
    );
    await session.setAccountTrackingEnabled(accountTrackingEnabled);
    final features = AppFeatures(
      accountTrackingEnabled: accountTrackingEnabled,
    );
    final pageExtensions = PageExtensionService(
      store: PageExtensionStore(
        directory: Directory(
          '${support.path}${Platform.pathSeparator}page_extensions',
        ),
      ),
      session: session,
      diagnostics: diagnostics,
      // 适配文件声明的新包名/Activity 与停用集合也要进传输层，否则页面读不到。
      onExtensionsChanged: (extensions, disabledTree, disabledOcr) async {
        if (Platform.isAndroid) {
          await _injectPageWords(
            diagnostics,
            extensions: extensions,
            disabledTree: disabledTree,
            disabledOcr: disabledOcr,
          );
        }
      },
    );
    await pageExtensions.load();
    final recognizers = RecognitionRegistry([
      LegacyCaptureRecognizer(
        id: 'payment-method',
        version: () => 1,
        kinds: const {CaptureKind.paymentMethod},
        parse: parsePaymentMethodEvent,
      ),
      LegacyCaptureRecognizer(
        id: 'notify',
        version: () => notifyParserVersion,
        kinds: const {CaptureKind.wechatNotify, CaptureKind.alipayNotify},
        parse: parseNotifyEvent,
      ),
      LegacyCaptureRecognizer(
        id: 'sms',
        version: () => smsParserVersion,
        kinds: const {CaptureKind.bankSms},
        parse: parseSmsEvent,
      ),
      LegacyCaptureRecognizer(
        id: 'page',
        version: () => pageExtensions.parserVersion,
        kinds: const {
          CaptureKind.wechatPage,
          CaptureKind.alipayPage,
          CaptureKind.page,
        },
        parse: pageExtensions.parser,
      ),
    ]);
    // 解析器升级后重放旧事件：新的 Parsed 版本更高，折叠时会替换旧流水。
    // 未同意或已撤回时不做任何解析处理，等用户重新同意后再跑。
    final replayed = uiPrefs.privacyAccepted
        ? await ReplayParsedUseCase(
            session: session,
            parsers: {
              TxnSource.notify: const ReplaySpec(
                version: notifyParserVersion,
                parse: parseNotifyEvent,
              ),
              TxnSource.sms: const ReplaySpec(
                version: smsParserVersion,
                parse: parseSmsEvent,
              ),
              TxnSource.page: ReplaySpec(
                version: pageExtensions.parserVersion,
                parse: pageExtensions.parser,
              ),
            },
          )()
        : 0;
    if (replayed > 0) {
      diagnostics.log(LogLevel.info, 'parsed_replayed', {'raws': replayed});
    }
    final backfilledTransfers = uiPrefs.privacyAccepted
        ? await BackfillWechatTransferReceivedAtUseCase(session: session)()
        : 0;
    if (backfilledTransfers > 0) {
      diagnostics.log(LogLevel.info, 'wechat_transfer_received_at_backfilled', {
        'events': backfilledTransfers,
      });
    }
    final opCount = await store.version();
    diagnostics.log(LogLevel.info, 'ledger_loaded', {'ops': opCount});
    final mailSettings = MailSettingsUseCase(store: secure);
    final billInbox = FileBillInbox(
      directory: Directory('${support.path}${Platform.pathSeparator}bills'),
    );
    final mailImport = ImportFromMailboxUseCase(
      mailbox: const ImapMailboxSource(),
      unpacker: const ZipBillUnpacker(),
      inbox: billInbox,
      session: session,
      decode: decodeCsvBytes,
      passwords: billPasswords,
      archive: billArchive,
    );
    // 旧版本解析过的账单没有归档：只在归档文件第一次建立时补一次，
    // 之后用户清空归档不会在下次启动时被重新填回来。
    try {
      if (!await billArchive.isInitialized) {
        final backfilled = await mailImport.backfillArchive();
        await billArchive.markInitialized();
        if (backfilled > 0) {
          diagnostics.log(LogLevel.info, 'mail.bill_archive_backfilled', {
            'count': backfilled,
          });
        }
      }
    } catch (error) {
      diagnostics.log(LogLevel.warning, 'mail.bill_archive_backfill_failed', {
        'error': '$error',
      });
    }
    // 回填出的旧归档当时没记密码；用桶里已有的码补匹配一次，之后靠新码触发。
    try {
      if (uiPrefs.billArchiveRecoveryVersion < 1) {
        final report = await mailImport.recoverAllArchivedPasswords();
        await uiPrefs.setBillArchiveRecoveryVersion(1);
        if (report.recovered > 0) {
          diagnostics.log(
            LogLevel.info,
            'mail.bill_archive_password_recovered',
            {'count': report.recovered},
          );
        }
      }
    } catch (error) {
      diagnostics.log(
        LogLevel.warning,
        'mail.bill_archive_password_recovery_failed',
        {'error': '$error'},
      );
    }
    // 保留期清理：原文 30 天、账单附件解析后 7 天。放在重放与归档恢复之后，
    // 这样解析器升级仍有机会在清理前用上原文。
    try {
      final report = await RetentionUseCase(
        session: session,
        inbox: billInbox,
      )();
      if (!report.isEmpty) {
        diagnostics.log(LogLevel.info, 'retention.purged', {
          'rawCaptures': report.rawCapturesPurged,
          'billAttachments': report.billAttachmentsPurged,
        });
      }
    } catch (error, stack) {
      diagnostics.log(LogLevel.warning, 'retention.failed', {
        'error': '$error',
        'stack': '$stack',
      });
    }
    final iosCaptureRoot = Directory(
      '${support.path}${Platform.pathSeparator}capture',
    );
    final registry = WatcherRegistry([
      _watcherFor(
        TxnSource.notify,
        iosCaptureRoot: iosCaptureRoot,
        diagnostics: diagnostics,
      ),
      _watcherFor(
        TxnSource.sms,
        iosCaptureRoot: iosCaptureRoot,
        diagnostics: diagnostics,
      ),
      _watcherFor(
        TxnSource.page,
        iosCaptureRoot: iosCaptureRoot,
        diagnostics: diagnostics,
      ),
    ], diagnostics: diagnostics);
    final DeviceBridge device = Platform.isAndroid
        ? AndroidDeviceBridge()
        : Platform.isIOS
        ? IosDeviceBridge()
        : const UnsupportedDeviceBridge();
    final localBillsImport = ImportLocalBillsUseCase(
      device: device,
      importer: mailImport,
    );
    if (uiPrefs.privacyAccepted) {
      try {
        final report = await localBillsImport.syncShared();
        if (report.received > 0) {
          diagnostics.log(LogLevel.info, 'local_bill.sync_on_boot', {
            'received': report.received,
            'imported': report.imported,
            'needsPassword': report.needsPassword,
            'failed': report.failed,
            'newTxns': report.newTxns,
          });
        }
      } catch (error, stack) {
        diagnostics.log(LogLevel.warning, 'local_bill.sync_on_boot_failed', {
          'error': '$error',
          'stack': '$stack',
        });
      }
    }
    final TxnNotifier systemNotifier = Platform.isAndroid
        ? AndroidTxnNotifier()
        : Platform.isIOS
        ? IosTxnNotifier()
        : const UnsupportedTxnNotifier();
    final BillPasswordNotifier systemPasswordNotifier = Platform.isAndroid
        ? const AndroidBillPasswordNotifier()
        : Platform.isIOS
        ? const IosBillPasswordNotifier()
        : const UnsupportedBillPasswordNotifier();
    // 所有提醒都从这里出去：应用在前台时显示应用内通知条，只有不在前台
    // （后台 / 未打开）才发系统通知。
    final notifier = AppNoticeCenter(
      system: systemNotifier,
      passwords: systemPasswordNotifier,
      isForeground: _appIsForeground,
      showInAppBar: showAppNoticeBar,
    );
    final passwordNotifier = notifier;
    final reminderScheduler =
        Platform.isAndroid || Platform.isIOS
        ? LocalNotificationPlanReminderScheduler()
        : null;
    final passwordFeedback = BillPasswordFeedback(notifier: passwordNotifier);
    final captureSignals = Platform.isAndroid
        ? AndroidCaptureSignals()
        : Platform.isIOS
        ? IosCaptureSignals()
        : const UnsupportedCaptureSignals();
    final commitGateway = CaptureCommitService(
      session: session,
      diagnostics: diagnostics,
      trace: ChannelCaptureTrace(),
      passwords: billPasswords,
      postProcessors: accountTrackingEnabled
          ? const [AccountRecognitionPostProcessor()]
          : const [],
    );
    final captureRunner = CaptureRunner(
      registry: registry,
      capture: CaptureEventsUseCase(
        session: session,
        registry: registry,
        diagnostics: diagnostics,
        recognizers: recognizers,
        commitGateway: commitGateway,
        trace: ChannelCaptureTrace(),
        passwords: billPasswords,
        postProcessors: accountTrackingEnabled
            ? const [AccountRecognitionPostProcessor()]
            : const [],
        onNewPasswords: (platform, codes) async {
          BillAutoUnpackReport? unpack;
          BillArchiveRecoveryReport? matched;
          try {
            unpack = await mailImport.unpackPending(codes: codes);
            diagnostics.log(LogLevel.info, 'capture.bill_auto_unpack', {
              'platform': platform.name,
              'attempted': unpack.attempted,
              'parsed': unpack.parsed,
              'failed': unpack.failed,
              'newTxns': unpack.newTxns,
            });
            matched = await mailImport.recoverArchivedPasswords(codes: codes);
            diagnostics.log(LogLevel.info, 'capture.bill_archive_password', {
              'platform': platform.name,
              'count': matched.recovered,
            });
          } catch (error, stack) {
            diagnostics.log(
              LogLevel.error,
              'capture.bill_password_unpack_failed',
              {'platform': platform.name, 'error': '$error', 'stack': '$stack'},
            );
          }
          // 通知异步发：不阻塞采集，失败只记日志；iOS 换实现不影响这里。
          unawaited(() async {
            try {
              await passwordFeedback.notify(
                platform: platform,
                codes: codes,
                unpack: unpack,
                matched: matched,
              );
            } catch (error, stack) {
              diagnostics.log(
                LogLevel.error,
                'capture.bill_password_notify_failed',
                {
                  'platform': platform.name,
                  'error': '$error',
                  'stack': '$stack',
                },
              );
            }
          }());
        },
      ),
      diagnostics: diagnostics,
      device: device,
      notifier: notifier,
      uiPrefs: uiPrefs,
      signals: captureSignals,
    );
    return BootData(
      session: session,
      dataDirectory: ledgerDirectory,
      diagnostics: diagnostics,
      mailSettings: mailSettings,
      mailImport: mailImport,
      localBillsImport: localBillsImport,
      claimAccount: ClaimAccountUseCase(session: session),
      accountPrefs: AccountPrefsUseCase(store: accountPrefsStore),
      mergeAccounts: MergeAccountsUseCase(session: session),
      editTxn: EditTxnUseCase(session: session),
      confirmTxnMerge: ConfirmTxnMergeUseCase(session: session),
      rejectTxnMerge: RejectTxnMergeUseCase(session: session),
      linkPaths: LinkPathsUseCase(session: session),
      addTxn: AddTxnUseCase(session: session),
      deleteTxn: DeleteTxnUseCase(session: session),
      captureRunner: captureRunner,
      deviceBridge: device,
      notifier: notifier,
      uiPrefs: uiPrefs,
      billPasswords: billPasswords,
      billArchive: billArchive,
      localData: FileLocalData(
        support: support,
        secure: secure,
        ledgerStore: store,
      ),
      features: features,
      passwordBall: passwordBall,
      pageExtensions: pageExtensions,
      themePacks: themePacks,
      reminderScheduler: reminderScheduler,
    );
  } catch (error, stack) {
    diagnostics.log(LogLevel.error, 'boot_failed', {
      'error': '$error',
      'stack': '$stack',
    });
    rethrow;
  }
}

/// 页面放行规则只有 Dart 一份，启动时推给 Kotlin 粗筛；注入失败不影响启动，
/// 只是采集侧会拒收页面，诊断里能查到原因。
///
/// [extensions] 是全部有效页面（含被停用的），两个集合说明哪些页面在
/// 页面文字识别 / 截图识别下被关掉；启动时先注入内置规则，加载完文件后
/// 再注入一次。
Future<void> _injectPageWords(
  Diagnostics diagnostics, {
  List<PageExtension> extensions = const [],
  Set<String> disabledTree = const {},
  Set<String> disabledOcr = const {},
}) async {
  try {
    await const PageWordsChannel().inject(
      extensions: extensions,
      disabledTree: disabledTree,
      disabledOcr: disabledOcr,
    );
    diagnostics.log(LogLevel.info, 'capture.page_words_injected', {
      'version': PageWordsChannel.version,
      'extensions': extensions.length,
      'disabledTree': disabledTree.length,
      'disabledOcr': disabledOcr.length,
    });
  } catch (error) {
    diagnostics.log(LogLevel.warning, 'capture.page_words_inject_failed', {
      'error': '$error',
    });
  }
}

/// iOS 的 Swift 采集日志在 App Group；诊断导出时从原生侧拿到路径一起带走。
Future<List<String>> _iosCaptureLogPaths() async {
  try {
    final path = await const MethodChannel('flowledger/ios_device')
        .invokeMethod<String>('captureLogPath');
    return path == null || path.isEmpty ? const [] : [path];
  } on Object {
    return const [];
  }
}

Future<void> _mirrorIosPrivacyConsent(Map<String, Object?> payload) async {
  try {
    await const MethodChannel('flowledger/ios_device')
        .invokeMethod<bool>('mirrorPrivacyConsent', payload);
  } on Object {
    // App Group 镜像失败时主 App 仍按自己的沙盒标记工作；
    // 分享扩展会在下次启动同步时再补一次。
  }
}

/// 每个来源的采集实现：Android 走通道，iOS 读快捷指令写的文件队列，
/// 通知在 iOS 没有替代通道，显式不可用。
BillingWatcher _watcherFor(
  TxnSource source, {
  Directory? iosCaptureRoot,
  required Diagnostics diagnostics,
}) {
  if (Platform.isAndroid) {
    return AndroidBillingWatcher(source: source);
  }
  if (Platform.isIOS && source != TxnSource.notify && iosCaptureRoot != null) {
    return IosFileBillingWatcher(
      source: source,
      root: iosCaptureRoot,
      diagnostics: diagnostics,
    );
  }
  return UnsupportedBillingWatcher(source: source);
}

/// 每次安装生成一次，落盘后随数据目录一起走。
Future<String> _deviceId(Directory directory) async {
  final file = File('${directory.path}${Platform.pathSeparator}device_id');
  if (await file.exists()) {
    final saved = (await file.readAsString()).trim();
    if (saved.isNotEmpty) return saved;
  }
  final random = Random.secure();
  final id = [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  await file.writeAsString(id, flush: true);
  return id;
}

/// App 是否在前台可见：只有在 resumed 状态才拦下系统通知，改用应用内通知条。
bool _appIsForeground() =>
    WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
