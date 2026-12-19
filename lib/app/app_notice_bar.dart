import 'package:flutter/material.dart';

/// 全 App 共用的 [ScaffoldMessenger] key：根级提示与应用内通知条都走它。
final GlobalKey<ScaffoldMessengerState> appMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// 应用在前台时替代系统通知的「通知条」。
///
/// 统一由 [AppNoticeCenter] 在 App 处于前台时调用：系统通知只在 App
/// 不在前台时发出，前台一律用这条 SnackBar 提示。
void showAppNoticeBar(String title, String body) {
  final messenger = appMessengerKey.currentState;
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title.isNotEmpty)
              Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            if (body.isNotEmpty) Text(body),
          ],
        ),
      ),
    );
}
