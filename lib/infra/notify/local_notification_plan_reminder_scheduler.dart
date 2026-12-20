import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_10y.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../ports/plan_reminder_scheduler.dart';

/// Android / iOS 的跨进程本地通知实现。
///
/// 使用平台原生定时器；App 关闭后到点仍由系统发出。提醒只带类目数量，
/// 不带金额、账户、往来对象。
final class LocalNotificationPlanReminderScheduler
    implements PlanReminderScheduler {
  LocalNotificationPlanReminderScheduler({FlutterLocalNotificationsPlugin? plugin})
    : plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin plugin;
  Future<bool>? _initialization;
  String? _timeZoneId;

  @override
  Future<bool> ensureAvailable() {
    return _initialization ??= _initialize();
  }

  @override
  Future<bool> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime at,
  }) async {
    if (!await ensureAvailable()) return false;
    final timeZoneId = _timeZoneId;
    if (timeZoneId == null) return false;
    final scheduledDate = tz.TZDateTime.from(
      at,
      tz.getLocation(timeZoneId),
    );
    if (!scheduledDate.isAfter(tz.TZDateTime.now(tz.getLocation(timeZoneId)))) {
      return false;
    }
    try {
      await plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: scheduledDate,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'plan_day_reminders',
            '计划前一天提醒',
            channelDescription: '还款计划、周期支出与待还的前一天提醒',
            visibility: NotificationVisibility.private,
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
          iOS: DarwinNotificationDetails(
            interruptionLevel: InterruptionLevel.active,
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
      return true;
    } on Object {
      // 预约失败不影响记账主链路；下次启动或刷新会重试。
      return false;
    }
  }

  @override
  Future<void> cancelAll() async {
    try {
      await plugin.cancelAll();
    } on Object {
      // 没有旧预约或插件未初始化时直接忽略。
    }
  }

  Future<bool> _initialize() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return false;
    try {
      final initialized = await plugin.initialize(
        settings:
        const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_stat_ledger'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestSoundPermission: false,
            requestBadgePermission: false,
          ),
        ),
      );
      if (initialized != true) return false;
      tz_data.initializeTimeZones();
      final identifier = (await FlutterTimezone.getLocalTimezone()).identifier;
      tz.getLocation(identifier);
      _timeZoneId = identifier;
      return await _hasPermission();
    } on Object {
      _initialization = null;
      return false;
    }
  }

  Future<bool> _hasPermission() async {
    if (Platform.isAndroid) {
      final android = plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return await android?.areNotificationsEnabled() ?? false;
    }
    if (Platform.isIOS) {
      final ios = plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      final options = await ios?.checkPermissions();
      return options?.isEnabled == true;
    }
    return false;
  }
}
