import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../domain/theme/image_resource.dart';
import '../../ports/device_bridge.dart';
import '../theme/theme_edit_session.dart';
import 'image_crop_dialog.dart';
import '../theme/page_themes.dart';

/// 背景图与组件图共用的选图流程：选文件、校验体积与格式、裁切，再返回结果。
/// 只有调用方要求实时预览时才隐藏托盘并把页面当画布；普通背景裁切保持
/// 独立取景器，不把整页真实界面铺成全屏预览。
Future<Uint8List?> pickAndCropThemeImage({
  required BuildContext context,
  required DeviceBridge device,
  required ThemeEditSession session,
  required String label,
  required double aspectRatio,
  required void Function(String message) onMessage,
  void Function(Uint8List preview)? onPreview,
  void Function(ui.Image image, Rect source)? onRawPreview,
  Rect? anchorRect,
  bool scrimOutside = false,
  bool fullBleedCrop = false,
  int maxBytes = 4 * 1024 * 1024,
}) async {
  try {
    final picked = await device.pickBackgroundImage();
    if (picked == null || !context.mounted) return null;
    if (picked.length > maxBytes) {
      onMessage('$label超过 4MB');
      return null;
    }
    if (backgroundResourceName(picked) == null) {
      onMessage('只支持 PNG / JPG / WebP');
      return null;
    }
    final cropped = await _crop(
      context: context,
      session: session,
      bytes: picked,
      aspectRatio: aspectRatio,
      anchorRect: anchorRect,
      scrimOutside: scrimOutside,
      fullBleedCrop: fullBleedCrop,
      onPreview: onPreview,
      onRawPreview: onRawPreview,
      maxBytes: maxBytes,
    );
    if (cropped == null || !context.mounted) return null;
    if (cropped.length > maxBytes) {
      onMessage('裁切后的$label超过 4MB');
      return null;
    }
    return backgroundResourceName(cropped) == null ? null : cropped;
  } catch (error) {
    onMessage('选择图片失败：$error');
    return null;
  }
}

Future<Uint8List?> _crop({
  required BuildContext context,
  required ThemeEditSession session,
  required Uint8List bytes,
  required double aspectRatio,
  required Rect? anchorRect,
  required bool scrimOutside,
  required bool fullBleedCrop,
  void Function(Uint8List preview)? onPreview,
  void Function(ui.Image image, Rect source)? onRawPreview,
  required int maxBytes,
}) async {
  final livePreview = onPreview != null || onRawPreview != null;
  session.setChromeHidden(livePreview);
  try {
    final dialog = ImageCropDialog(
      bytes: bytes,
      aspectRatio: aspectRatio,
      anchorRect: anchorRect,
      scrimOutside: scrimOutside,
      livePreview: livePreview,
      fullBleedCrop: fullBleedCrop,
      maxBytes: maxBytes,
      onPreview: onPreview,
      onPreviewDismissed: session.clearBackgroundPreview,
      onRawPreview: onRawPreview,
    );
    if (fullBleedCrop && !livePreview) {
      // 背景预设不依赖真实页面做实时预览，用独立路由代替弹层。
      return await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<Uint8List>(
          fullscreenDialog: true,
          builder: (_) => dialog,
        ),
      );
    }
    return await showLedgerDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      builder: (_) => dialog,
    );
  } finally {
    session.clearBackgroundPreview();
    session.setChromeHidden(false);
  }
}
