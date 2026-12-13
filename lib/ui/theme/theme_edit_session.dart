import 'dart:developer' as developer;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';

/// 1×1 透明 PNG：实时预览时先让主题进入「有背景图」状态（透明 scaffold、
/// 创建背景层），真正的像素由裁切预览层直接画。
final Uint8List _transparentPreviewBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, //
  0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, //
  0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, //
  0x0D, 0x0A, 0x2D, 0xB4, //
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, //
  0xAE, 0x42, 0x60, 0x82,
]);

/// 背景裁切的实时预览：直接把取景框内的原图区域画到页面背景上，
/// 不经过 PNG 编码，也不重建整套主题。
final class ThemeBackgroundPreview {
  const ThemeBackgroundPreview({
    required this.page,
    required this.image,
    required this.source,
  });

  /// null 表示应用背景；否则是对应页签。
  final ThemePageKind? page;

  final ui.Image image;

  /// 取景框覆盖的原图像素区域；按 [image] 的像素坐标计。
  final Rect source;
}

/// 组件背景图的实时裁切预览；直接使用原图，不经过 PNG 编解码。
final class ThemeComponentPreview {
  const ThemeComponentPreview({
    required this.kind,
    required this.image,
    required this.source,
  });

  final ThemeComponentKind kind;
  final ui.Image image;

  /// 取景框覆盖的原图像素区域；按 [image] 的像素坐标计。
  final Rect source;
}

/// 编辑会话里的完整草稿：token 加上还没落盘的图片字节。
final class ThemeDraft {
  const ThemeDraft({
    required this.tokens,
    this.backgroundBytes,
    this.componentImageBytes = const {},
    this.pageBackgroundBytes = const {},
  });

  final ThemeTokens tokens;
  final Uint8List? backgroundBytes;
  final Map<ThemeComponentKind, Uint8List> componentImageBytes;

  /// 页面背景图的原始字节，键为 [ThemePageKind]。
  final Map<ThemePageKind, Uint8List> pageBackgroundBytes;
}

/// 就地主题编辑的会话状态：草稿、撤销/重做、当前选中组件与亮暗同步。
///
/// 颜色按当前主题调色板的角色映射到另一套；找不到足够接近的角色时
/// 回落到 HSL 翻转，保证任何时候都有一套可用的默认值。
final class ThemeEditSession extends ChangeNotifier {
  static const _probeEnabled = bool.fromEnvironment('CROP_PROBE');

  factory ThemeEditSession({
    required ThemeDraft initial,
    required Brightness editingBrightness,
  }) => ThemeEditSession._(initial, editingBrightness);

  ThemeEditSession._(ThemeDraft initial, this._editingBrightness)
    : _history = [initial];

  final List<ThemeDraft> _history;
  int _index = 0;
  String? _lastCoalesceKey;
  ThemeComponentKind? _selected;
  Brightness _editingBrightness;
  bool _syncBrightness = true;
  BuildContext? _selectionAnchor;

  ThemeDraft get draft => _history[_index];

  ThemeDraft? _preview;

  /// 背景裁切的 GPU 预览；和 [renderDraft] 不同，它不触发整棵主题重建。
  final ValueNotifier<ThemeBackgroundPreview?> rawBackgroundPreview =
      ValueNotifier(null);

  /// 组件裁切的 GPU 预览；拖动时只刷新对应组件表面，不重建整份主题。
  final ValueNotifier<ThemeComponentPreview?> rawComponentPreview =
      ValueNotifier(null);

  /// 页面渲染用的草稿：裁切取景会临时叠一层预览，不进入撤销历史。
  ThemeDraft get renderDraft => _preview ?? draft;

  bool get isPreviewing => _preview != null;

  bool _chromeCollapsed = false;
  bool _chromeHidden = false;

  /// 用户手动收起底部面板，只留一条工具条。
  bool get chromeCollapsed => _chromeCollapsed;

  /// 裁切取景期间隐藏整个托盘，让页面完整显示；不销毁面板状态。
  bool get chromeHidden => _chromeHidden;

  void setChromeCollapsed(bool value) {
    if (_chromeCollapsed == value) return;
    _chromeCollapsed = value;
    notifyListeners();
  }

  void toggleChromeCollapsed() => setChromeCollapsed(!_chromeCollapsed);

  void setChromeHidden(bool value) {
    if (_chromeHidden == value) return;
    _chromeHidden = value;
    notifyListeners();
  }

  /// 应用背景的实时裁切预览：首次只换 token，之后逐帧只更新裁切区域，
  /// 不触发整棵主题重建。
  void previewGlobalBackgroundRaw(ui.Image image, Rect source) {
    if (renderDraft.tokens.background?.image != 'background.png') {
      final tokens = draft.tokens.copyWith(
        background: (draft.tokens.background ?? const ThemeBackground())
            .copyWith(image: 'background.png'),
      );
      _preview = ThemeDraft(
        tokens: tokens,
        backgroundBytes: draft.backgroundBytes ?? _transparentPreviewBytes,
        componentImageBytes: draft.componentImageBytes,
        pageBackgroundBytes: draft.pageBackgroundBytes,
      );
      notifyListeners();
    }
    rawBackgroundPreview.value = ThemeBackgroundPreview(
      page: null,
      image: image,
      source: source,
    );
  }

  /// 页面背景的实时裁切预览；只影响这一页。
  void previewPageBackgroundRaw(
    ThemePageKind page,
    ui.Image image,
    Rect source,
  ) {
    final resource = '${page.name}.png';
    if (renderDraft.tokens.pages[page]?.background?.image != resource) {
      final override = draft.tokens.pages[page] ?? const ThemePageTokens();
      final pages = Map<ThemePageKind, ThemePageTokens>.of(draft.tokens.pages)
        ..[page] = override.copyWith(
          background: ThemeBackground(image: resource),
        );
      final pageBytes = Map<ThemePageKind, Uint8List>.of(
        draft.pageBackgroundBytes,
      )..putIfAbsent(page, () => _transparentPreviewBytes);
      _preview = ThemeDraft(
        tokens: draft.tokens.copyWith(pages: pages),
        backgroundBytes: draft.backgroundBytes,
        componentImageBytes: draft.componentImageBytes,
        pageBackgroundBytes: pageBytes,
      );
      notifyListeners();
    }
    rawBackgroundPreview.value = ThemeBackgroundPreview(
      page: page,
      image: image,
      source: source,
    );
  }

  /// 组件背景图的实时裁切预览：首次只让组件进入可绘制背景的状态，
  /// 后续每一帧只更新原图区域。
  void previewComponentImageRaw(
    ThemeComponentKind kind,
    ui.Image image,
    Rect source,
  ) {
    final resource = '${kind.name}.png';
    if (_probeEnabled) {
      final message =
          '[crop-probe] ${DateTime.now().microsecondsSinceEpoch} session-raw '
          'kind=$kind source=$source '
          'token=${renderDraft.tokens.componentImages[kind]}';
      developer.log(message, name: 'crop-probe');
      // ignore: avoid_print
      print(message);
    }
    if (renderDraft.tokens.componentImages[kind] != resource) {
      final images = Map<ThemeComponentKind, String>.of(
        draft.tokens.componentImages,
      )..[kind] = resource;
      final bytes = Map<ThemeComponentKind, Uint8List>.of(
        draft.componentImageBytes,
      )..putIfAbsent(kind, () => _transparentPreviewBytes);
      _preview = ThemeDraft(
        tokens: draft.tokens.copyWith(componentImages: images),
        backgroundBytes: draft.backgroundBytes,
        componentImageBytes: bytes,
        pageBackgroundBytes: draft.pageBackgroundBytes,
      );
      notifyListeners();
    }
    rawComponentPreview.value = ThemeComponentPreview(
      kind: kind,
      image: image,
      source: source,
    );
  }

  /// 裁切取景时的全局背景候选；松手后铺到真实页面上看一眼。
  void previewGlobalBackground(Uint8List bytes, String resource) {
    final tokens = draft.tokens.copyWith(
      background: (draft.tokens.background ?? const ThemeBackground()).copyWith(
        image: resource,
      ),
    );
    _setPreview(
      ThemeDraft(
        tokens: tokens,
        backgroundBytes: bytes,
        componentImageBytes: draft.componentImageBytes,
        pageBackgroundBytes: draft.pageBackgroundBytes,
      ),
    );
  }

  /// 壁纸设置里的全局候选；图片字节与透明度 / 模糊一起铺到真实首页。
  void previewGlobalBackgroundCandidate(
    ThemeBackground? background, {
    Uint8List? imageBytes,
  }) {
    if (background == null) {
      clearBackgroundPreview();
      return;
    }
    // 纯色候选必须真正清掉旧图字节，否则运行时 motif 仍会判定有背景图。
    final bytes = background.image == null
        ? null
        : imageBytes ?? draft.backgroundBytes;
    _setPreview(
      ThemeDraft(
        tokens: draft.tokens.copyWith(background: background),
        backgroundBytes: bytes,
        componentImageBytes: draft.componentImageBytes,
        pageBackgroundBytes: draft.pageBackgroundBytes,
      ),
    );
  }

  /// 裁切取景时的页面背景候选；只影响当前页。
  void previewPageBackground(
    ThemePageKind page,
    Uint8List bytes,
    String resource,
  ) {
    final override = draft.tokens.pages[page] ?? const ThemePageTokens();
    final pages = Map<ThemePageKind, ThemePageTokens>.of(
      draft.tokens.pages,
    )..[page] = override.copyWith(background: ThemeBackground(image: resource));
    final pageBytes = Map<ThemePageKind, Uint8List>.of(
      draft.pageBackgroundBytes,
    )..[page] = bytes;
    _setPreview(
      ThemeDraft(
        tokens: draft.tokens.copyWith(pages: pages),
        backgroundBytes: draft.backgroundBytes,
        componentImageBytes: draft.componentImageBytes,
        pageBackgroundBytes: pageBytes,
      ),
    );
  }

  /// 纯色取色时的全局背景候选；拖色相时即时铺到页面。
  void previewBackgroundColor(int color) {
    final background = (draft.tokens.background ?? const ThemeBackground())
        .copyWith(
          color: color,
          clearImage: true,
          clearScrim: true,
          clearAccent: true,
          motif: ThemeMotif.none,
        );
    _setPreview(
      _draftWith(tokens: draft.tokens.copyWith(background: background)),
    );
  }

  /// 纯色取色时的页面背景候选；只影响当前页。
  void previewPageBackgroundColor(ThemePageKind page, int color) {
    final override = draft.tokens.pages[page] ?? const ThemePageTokens();
    final pages = Map<ThemePageKind, ThemePageTokens>.of(draft.tokens.pages)
      ..[page] = override.copyWith(
        background: ThemeBackground(color: color, motif: ThemeMotif.none),
      );
    _setPreview(_draftWith(tokens: draft.tokens.copyWith(pages: pages)));
  }

  /// 裁切取景时的组件背景候选。
  void previewComponentImage(
    ThemeComponentKind kind,
    Uint8List bytes,
    String resource,
  ) {
    final images = Map<ThemeComponentKind, String>.of(
      draft.tokens.componentImages,
    )..[kind] = resource;
    final bytesMap = Map<ThemeComponentKind, Uint8List>.of(
      draft.componentImageBytes,
    )..[kind] = bytes;
    _setPreview(
      ThemeDraft(
        tokens: draft.tokens.copyWith(componentImages: images),
        backgroundBytes: draft.backgroundBytes,
        componentImageBytes: bytesMap,
        pageBackgroundBytes: draft.pageBackgroundBytes,
      ),
    );
  }

  /// 选中组件在屏幕上实际占的矩形；裁切取景框与预览亮区都按它定位。
  Rect? get selectionRect {
    final anchor = _selectionAnchor;
    if (anchor == null || !anchor.mounted) return null;
    final box = anchor.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final size = box.size;
    if (size.width <= 0 || size.height <= 0) return null;
    return box.localToGlobal(Offset.zero) & size;
  }

  /// 选中组件在屏幕上实际占的尺寸；裁切取景框按它取比例。
  Size? get selectionSize => selectionRect?.size;

  void clearBackgroundPreview() {
    if (rawBackgroundPreview.value != null) {
      rawBackgroundPreview.value = null;
    }
    if (rawComponentPreview.value != null) {
      rawComponentPreview.value = null;
    }
    if (_preview == null) return;
    _preview = null;
    notifyListeners();
  }

  void _setPreview(ThemeDraft preview) {
    _preview = preview;
    notifyListeners();
  }

  ThemeComponentKind? get selected => _selected;
  Brightness get editingBrightness => _editingBrightness;
  bool get syncBrightness => _syncBrightness;
  bool get canUndo => _index > 0;
  bool get canRedo => _index < _history.length - 1;
  bool get dirty => _index > 0;

  /// 会写进当前页覆盖段的组件；其余组件（含 appBar / navigation）始终全局。
  static const Set<ThemeComponentKind> pageScopedKinds = {
    ThemeComponentKind.assetsCard,
    ThemeComponentKind.card,
    ThemeComponentKind.reportCard,
    ThemeComponentKind.accountRow,
    ThemeComponentKind.txnRow,
    ThemeComponentKind.listTile,
  };

  ThemePageKind _page = ThemePageKind.transactions;

  /// 正在编辑的主页签；组件与种子覆盖写进这一页的覆盖段。
  ThemePageKind get page => _page;

  set page(ThemePageKind value) {
    if (_page == value) return;
    _page = value;
    _lastCoalesceKey = null;
    notifyListeners();
  }

  /// 当前页是否存在任一覆盖（种子、样式或页面背景）。
  bool get pageHasOverrides => draft.tokens.hasPageOverrides(_page);

  ThemeDraft _draftWith({
    ThemeTokens? tokens,
    Uint8List? backgroundBytes,
    Map<ThemeComponentKind, Uint8List>? componentImageBytes,
    Map<ThemePageKind, Uint8List>? pageBackgroundBytes,
  }) => ThemeDraft(
    tokens: tokens ?? draft.tokens,
    backgroundBytes: backgroundBytes ?? draft.backgroundBytes,
    componentImageBytes: componentImageBytes ?? draft.componentImageBytes,
    pageBackgroundBytes: pageBackgroundBytes ?? draft.pageBackgroundBytes,
  );

  void select(ThemeComponentKind? kind, {BuildContext? anchor}) {
    if (kind == null) {
      _selectionAnchor = null;
    } else if (anchor != null) {
      _selectionAnchor = anchor;
    }
    if (_selected == kind) return;
    _selected = kind;
    _lastCoalesceKey = null;
    notifyListeners();
  }

  /// 会话创建晚于长按回调时，由宿主补上被长按组件的锚点。
  void setSelectionAnchor(BuildContext? anchor) {
    _selectionAnchor = anchor;
  }

  /// 把当前选中的组件滚动到托盘上方的可见区域。
  Future<void> revealSelection({double alignment = 0.12}) async {
    final anchor = _selectionAnchor;
    if (anchor == null || !anchor.mounted) return;
    await Scrollable.ensureVisible(
      anchor,
      alignment: alignment,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  /// 第一次切到另一套亮度后，同步永久关闭。
  void switchBrightness() {
    _editingBrightness = _editingBrightness == Brightness.dark
        ? Brightness.light
        : Brightness.dark;
    _syncBrightness = false;
    _lastCoalesceKey = null;
    notifyListeners();
  }

  void updateStyle(
    ThemeComponentKind kind,
    ThemeComponentStyle style, {
    String? coalesceKey,
  }) {
    final dark = _editingBrightness == Brightness.dark;
    final pageScoped = pageScopedKinds.contains(kind);
    var tokens = pageScoped
        ? draft.tokens.replacePageComponentStyle(_page, kind, style, dark: dark)
        : draft.tokens.replaceComponentStyle(kind, style, dark: dark);
    if (_syncBrightness) {
      final synced = _syncedStyle(style, toDark: !dark, tokens: draft.tokens);
      tokens = pageScoped
          ? tokens.replacePageComponentStyle(_page, kind, synced, dark: !dark)
          : tokens.replaceComponentStyle(kind, synced, dark: !dark);
    }
    _commit(_draftWith(tokens: tokens), coalesceKey: coalesceKey);
  }

  /// 写当前页的种子色；亮暗同步开启时另一套亮度按背景角色映射一并写入。
  void updatePageSeed(int argb) {
    final dark = _editingBrightness == Brightness.dark;
    var tokens = draft.tokens.withPageSeed(_page, argb, dark: dark);
    if (_syncBrightness) {
      final opposite = _mapColor(
        argb,
        role: _ColorRole.background,
        toDark: !dark,
        tokens: draft.tokens,
      );
      tokens = tokens.withPageSeed(_page, opposite, dark: !dark);
    }
    _commit(_draftWith(tokens: tokens), coalesceKey: 'pageSeed');
  }

  /// 清掉当前页的全部覆盖（种子、样式与页面背景），该页回到全局配置。
  void resetPageOverrides() {
    final pageBytes = Map<ThemePageKind, Uint8List>.of(
      draft.pageBackgroundBytes,
    )..remove(_page);
    _commit(
      _draftWith(
        tokens: draft.tokens.withoutPage(_page),
        pageBackgroundBytes: pageBytes,
      ),
      coalesceKey: 'resetPage',
    );
  }

  /// 按背景主色重设整套配色：亮/暗种子都换成主色，页面种子与组件级颜色
  /// 覆盖清空，圆角等非颜色字段保留，页面背景不动。
  void applyBackgroundSeed(int argb) {
    final tokens = draft.tokens;
    var next = tokens.copyWith(
      light: tokens.light == null ? null : ThemePalette(seed: argb),
      dark: tokens.dark == null ? null : ThemePalette(seed: argb),
    );
    next = _withoutStyleColors(next);
    _commit(_draftWith(tokens: next), coalesceKey: 'imageSeed');
  }

  /// 纯色应用背景：清掉图片、遮罩与渐变，只留所选底色。
  void setBackgroundColor(int color) {
    final background = draft.tokens.background ?? const ThemeBackground();
    final next = background.copyWith(
      color: color,
      clearImage: true,
      clearScrim: true,
      clearAccent: true,
      motif: ThemeMotif.none,
    );
    _commit(
      _draftWith(tokens: draft.tokens.copyWith(background: next)),
      coalesceKey: 'background.color',
    );
  }

  /// 背景预设一键应用；null 表示回到主题默认（不画自定义背景层）。
  void setBackground(
    ThemeBackground? background, {
    Uint8List? imageBytes,
    bool clearPageBackgrounds = false,
  }) {
    final tokens = clearPageBackgrounds
        ? draft.tokens.pages.entries.fold(
            draft.tokens.copyWith(clearBackground: true),
            (current, entry) => current.copyWith(
              pages: {
                ...current.pages,
                entry.key: entry.value.copyWith(clearBackground: true),
              },
            ),
          )
        : draft.tokens;
    final pageBytes = clearPageBackgrounds
        ? <ThemePageKind, Uint8List>{}
        : draft.pageBackgroundBytes;
    _commit(
      ThemeDraft(
        tokens: tokens.copyWith(background: background),
        backgroundBytes: background?.image == null ? null : imageBytes,
        componentImageBytes: draft.componentImageBytes,
        pageBackgroundBytes: pageBytes,
      ),
      coalesceKey: 'background.preset',
    );
  }

  void setBackgroundOpacity(double value) {
    final background = draft.tokens.background;
    if (background == null) return;
    _commit(
      _draftWith(
        tokens: draft.tokens.copyWith(
          background: background.copyWith(opacity: value),
        ),
      ),
      coalesceKey: 'background.opacity',
    );
  }

  void setBackgroundBlur(double value) {
    final background = draft.tokens.background;
    if (background == null) return;
    _commit(
      _draftWith(
        tokens: draft.tokens.copyWith(
          background: background.copyWith(blur: value),
        ),
      ),
      coalesceKey: 'background.blur',
    );
  }

  /// 页面纯色背景；传 null 表示回到跟随应用背景。
  void setPageBackgroundColor(ThemePageKind page, int? color) {
    final override = draft.tokens.pages[page] ?? const ThemePageTokens();
    final updated = color == null
        ? override.copyWith(clearBackground: true)
        : override.copyWith(
            background: ThemeBackground(color: color, motif: ThemeMotif.none),
          );
    final pages = Map<ThemePageKind, ThemePageTokens>.of(draft.tokens.pages);
    if (updated.isEmpty) {
      pages.remove(page);
    } else {
      pages[page] = updated;
    }
    _commit(
      _draftWith(tokens: draft.tokens.copyWith(pages: pages)),
      coalesceKey: 'pageBackground.${page.name}',
    );
  }

  /// 单页应用背景预设；null 表示这一页回到全局背景，但保留本页其它覆盖。
  void setPageBackground(
    ThemePageKind page,
    ThemeBackground? background, {
    Uint8List? imageBytes,
  }) {
    final override = draft.tokens.pages[page] ?? const ThemePageTokens();
    final updated = override.copyWith(
      background: background,
      clearBackground: background == null,
    );
    final pages = Map<ThemePageKind, ThemePageTokens>.of(draft.tokens.pages);
    if (updated.isEmpty) {
      pages.remove(page);
    } else {
      pages[page] = updated;
    }
    final pageBytes = Map<ThemePageKind, Uint8List>.of(
      draft.pageBackgroundBytes,
    )..remove(page);
    if (background?.image != null && imageBytes != null) {
      pageBytes[page] = imageBytes;
    }
    _commit(
      _draftWith(
        tokens: draft.tokens.copyWith(pages: pages),
        pageBackgroundBytes: pageBytes,
      ),
      coalesceKey: 'background.preset.${page.name}',
    );
  }

  void setPageBackgroundOpacity(ThemePageKind page, double value) {
    final background = draft.tokens.pages[page]?.background;
    if (background == null) return;
    final override = draft.tokens.pages[page]!;
    final pages = Map<ThemePageKind, ThemePageTokens>.of(draft.tokens.pages)
      ..[page] = override.copyWith(
        background: background.copyWith(opacity: value),
      );
    _commit(
      _draftWith(tokens: draft.tokens.copyWith(pages: pages)),
      coalesceKey: 'pageBackground.${page.name}.opacity',
    );
  }

  void setPageBackgroundBlur(ThemePageKind page, double value) {
    final background = draft.tokens.pages[page]?.background;
    if (background == null) return;
    final override = draft.tokens.pages[page]!;
    final pages = Map<ThemePageKind, ThemePageTokens>.of(
      draft.tokens.pages,
    )..[page] = override.copyWith(background: background.copyWith(blur: value));
    _commit(
      _draftWith(tokens: draft.tokens.copyWith(pages: pages)),
      coalesceKey: 'pageBackground.${page.name}.blur',
    );
  }

  /// 全局背景图：整库共用一张，设置后按主色重算配色。
  void setBackgroundImage(Uint8List bytes, String resource) {
    _commit(
      _draftWith(
        tokens: draft.tokens.copyWith(
          background: (draft.tokens.background ?? const ThemeBackground())
              .copyWith(image: resource),
        ),
        backgroundBytes: bytes,
      ),
      coalesceKey: 'background.image',
    );
  }

  void clearBackgroundImage() {
    final cleared = draft.tokens.background?.copyWith(
      clearImage: true,
      clearScrim: true,
    );
    _commit(
      ThemeDraft(
        tokens: draft.tokens.copyWith(background: cleared),
        backgroundBytes: null,
        componentImageBytes: draft.componentImageBytes,
        pageBackgroundBytes: draft.pageBackgroundBytes,
      ),
      coalesceKey: 'background.image',
    );
  }

  /// 页面背景图：只影响这一页，与全局背景互相独立。
  void setPageBackgroundImage(
    ThemePageKind page,
    Uint8List bytes,
    String resource,
  ) {
    final override = draft.tokens.pages[page] ?? const ThemePageTokens();
    final updated = override.copyWith(
      background: ThemeBackground(image: resource),
    );
    final pagesNext = Map<ThemePageKind, ThemePageTokens>.of(draft.tokens.pages)
      ..[page] = updated;
    final pageBytes = Map<ThemePageKind, Uint8List>.of(
      draft.pageBackgroundBytes,
    )..[page] = bytes;
    _commit(
      _draftWith(
        tokens: draft.tokens.copyWith(pages: pagesNext),
        pageBackgroundBytes: pageBytes,
      ),
      coalesceKey: 'pageBackground.${page.name}',
    );
  }

  void clearPageBackgroundImage(ThemePageKind page) {
    final pageBytes = Map<ThemePageKind, Uint8List>.of(
      draft.pageBackgroundBytes,
    )..remove(page);
    final override = draft.tokens.pages[page];
    if (override == null) {
      _commit(
        _draftWith(pageBackgroundBytes: pageBytes),
        coalesceKey: 'pageBackground.${page.name}',
      );
      return;
    }
    final updated = override.copyWith(clearBackground: true);
    final pagesNext = Map<ThemePageKind, ThemePageTokens>.of(
      draft.tokens.pages,
    );
    if (updated.isEmpty) {
      pagesNext.remove(page);
    } else {
      pagesNext[page] = updated;
    }
    _commit(
      _draftWith(
        tokens: draft.tokens.copyWith(pages: pagesNext),
        pageBackgroundBytes: pageBytes,
      ),
      coalesceKey: 'pageBackground.${page.name}',
    );
  }

  void resetKind(ThemeComponentKind kind) {
    updateStyle(
      kind,
      const ThemeComponentStyle(),
      coalesceKey: 'reset:${kind.name}',
    );
  }

  void setComponentImage(
    ThemeComponentKind kind,
    Uint8List bytes,
    String resource,
  ) {
    final images = Map<ThemeComponentKind, String>.of(
      draft.tokens.componentImages,
    )..[kind] = resource;
    final bytesMap = Map<ThemeComponentKind, Uint8List>.of(
      draft.componentImageBytes,
    )..[kind] = bytes;
    _commit(
      _draftWith(
        tokens: draft.tokens.copyWith(componentImages: images),
        componentImageBytes: bytesMap,
      ),
      coalesceKey: 'component.${kind.name}.image',
    );
  }

  void clearComponentImage(ThemeComponentKind kind) {
    final images = Map<ThemeComponentKind, String>.of(
      draft.tokens.componentImages,
    )..remove(kind);
    final bytesMap = Map<ThemeComponentKind, Uint8List>.of(
      draft.componentImageBytes,
    )..remove(kind);
    _commit(
      _draftWith(
        tokens: draft.tokens.copyWith(componentImages: images),
        componentImageBytes: bytesMap,
      ),
      coalesceKey: 'component.${kind.name}.image',
    );
  }

  void undo() {
    if (!canUndo) return;
    _index--;
    _lastCoalesceKey = null;
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    _index++;
    _lastCoalesceKey = null;
    notifyListeners();
  }

  void _commit(ThemeDraft next, {String? coalesceKey}) {
    // 任何真实改动都取代裁切预览，避免预览覆盖用户刚提交的结果。
    _preview = null;
    if (rawBackgroundPreview.value != null) {
      rawBackgroundPreview.value = null;
    }
    if (rawComponentPreview.value != null) {
      rawComponentPreview.value = null;
    }
    if (coalesceKey != null &&
        coalesceKey == _lastCoalesceKey &&
        _index == _history.length - 1) {
      _history[_index] = next;
    } else {
      _history.removeRange(_index + 1, _history.length);
      _history.add(next);
      _index++;
    }
    _lastCoalesceKey = coalesceKey;
    notifyListeners();
  }

  /// 清掉页面种子与所有组件样式里的颜色字段，保留圆角等非颜色字段。
  ThemeTokens _withoutStyleColors(ThemeTokens tokens) {
    Map<ThemeComponentKind, ThemeComponentStyle> strip(
      Map<ThemeComponentKind, ThemeComponentStyle> styles,
    ) {
      final next = <ThemeComponentKind, ThemeComponentStyle>{};
      for (final entry in styles.entries) {
        final style = entry.value.copyWith(
          clear: const {'background', 'foreground', 'border'},
        );
        if (!style.isEmpty) next[entry.key] = style;
      }
      return next;
    }

    final pagesNext = <ThemePageKind, ThemePageTokens>{};
    for (final entry in tokens.pages.entries) {
      final page = entry.value.copyWith(
        clearLightSeed: true,
        clearDarkSeed: true,
        lightComponentStyles: strip(entry.value.lightComponentStyles),
        darkComponentStyles: strip(entry.value.darkComponentStyles),
      );
      if (!page.isEmpty) pagesNext[entry.key] = page;
    }
    return tokens.copyWith(
      lightComponentStyles: strip(tokens.lightComponentStyles),
      darkComponentStyles: strip(tokens.darkComponentStyles),
      pages: pagesNext,
    );
  }

  ThemeComponentStyle _syncedStyle(
    ThemeComponentStyle style, {
    required bool toDark,
    required ThemeTokens tokens,
  }) {
    int? map(int? color, _ColorRole role) => color == null
        ? null
        : _mapColor(color, role: role, toDark: toDark, tokens: tokens);
    return ThemeComponentStyle(
      background: map(style.background, _ColorRole.background),
      foreground: map(style.foreground, _ColorRole.foreground),
      border: map(style.border, _ColorRole.border),
      borderWidth: style.borderWidth,
      radius: style.radius,
      opacity: style.opacity,
      blur: style.blur,
      height: style.height,
      paddingX: style.paddingX,
      paddingY: style.paddingY,
      fontSize: style.fontSize,
      fontWeight: style.fontWeight,
      iconSize: style.iconSize,
    );
  }

  @override
  void dispose() {
    rawBackgroundPreview.dispose();
    rawComponentPreview.dispose();
    super.dispose();
  }
}

enum _ColorRole { background, foreground, border }

final _paletteRoles = <String, int? Function(ThemePalette)>{
  'primary': (p) => p.primary,
  'onPrimary': (p) => p.onPrimary,
  'primaryContainer': (p) => p.primaryContainer,
  'onPrimaryContainer': (p) => p.onPrimaryContainer,
  'secondary': (p) => p.secondary,
  'onSecondary': (p) => p.onSecondary,
  'secondaryContainer': (p) => p.secondaryContainer,
  'onSecondaryContainer': (p) => p.onSecondaryContainer,
  'tertiary': (p) => p.tertiary,
  'onTertiary': (p) => p.onTertiary,
  'tertiaryContainer': (p) => p.tertiaryContainer,
  'onTertiaryContainer': (p) => p.onTertiaryContainer,
  'error': (p) => p.error,
  'onError': (p) => p.onError,
  'errorContainer': (p) => p.errorContainer,
  'onErrorContainer': (p) => p.onErrorContainer,
  'surface': (p) => p.surface,
  'onSurface': (p) => p.onSurface,
  'onSurfaceVariant': (p) => p.onSurfaceVariant,
  'surfaceDim': (p) => p.surfaceDim,
  'surfaceBright': (p) => p.surfaceBright,
  'surfaceContainerLowest': (p) => p.surfaceContainerLowest,
  'surfaceContainerLow': (p) => p.surfaceContainerLow,
  'surfaceContainer': (p) => p.surfaceContainer,
  'surfaceContainerHigh': (p) => p.surfaceContainerHigh,
  'surfaceContainerHighest': (p) => p.surfaceContainerHighest,
  'outline': (p) => p.outline,
  'outlineVariant': (p) => p.outlineVariant,
  'inverseSurface': (p) => p.inverseSurface,
  'onInverseSurface': (p) => p.onInverseSurface,
  'inversePrimary': (p) => p.inversePrimary,
};

int _mapColor(
  int color, {
  required _ColorRole role,
  required bool toDark,
  required ThemeTokens tokens,
}) {
  final source = toDark ? tokens.light : tokens.dark;
  final target = toDark ? tokens.dark : tokens.light;
  if (source != null && target != null) {
    String? bestRole;
    var bestDistance = 1 << 30;
    for (final entry in _paletteRoles.entries) {
      final candidate = entry.value(source);
      if (candidate == null) continue;
      final distance = _rgbDistance(candidate, color);
      if (distance < bestDistance) {
        bestDistance = distance;
        bestRole = entry.key;
      }
    }
    if (bestRole != null && bestDistance <= 96) {
      final mapped = _paletteRoles[bestRole]!(target);
      if (mapped != null) return mapped;
    }
  }
  return _hslMap(color, role: role, toDark: toDark);
}

int _rgbDistance(int a, int b) {
  final ar = (a >> 16) & 0xFF;
  final ag = (a >> 8) & 0xFF;
  final ab = a & 0xFF;
  final br = (b >> 16) & 0xFF;
  final bg = (b >> 8) & 0xFF;
  final bb = b & 0xFF;
  final dr = ar - br;
  final dg = ag - bg;
  final db = ab - bb;
  return dr * dr + dg * dg + db * db;
}

int _hslMap(int color, {required _ColorRole role, required bool toDark}) {
  final hsl = HSLColor.fromColor(Color(color));
  double lightness;
  switch (role) {
    case _ColorRole.foreground:
      lightness = toDark
          ? (0.82 + (1 - hsl.lightness) * 0.12)
          : (0.10 + (1 - hsl.lightness) * 0.18);
    case _ColorRole.background:
    case _ColorRole.border:
      lightness = toDark
          ? (0.10 + (1 - hsl.lightness) * 0.20)
          : (0.90 + hsl.lightness * 0.08);
  }
  return hsl.withLightness(lightness.clamp(0.05, 0.98)).toColor().toARGB32();
}
