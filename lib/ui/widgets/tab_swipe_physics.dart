import 'package:flutter/widgets.dart';

/// 页签横滑的统一手感。
///
/// 默认的 TabBarView 在安卓上以 [ClampingScrollPhysics] 收边：滑到第一页 /
/// 最后一页会被硬挡住，没有任何“到头了”的反馈；松手后的归位弹簧也偏软，
/// 半页回弹要晃上约半秒才停稳。这里换成：
///
/// * 底层用 [BouncingScrollPhysics]，滑到首尾页时页面会跟手拉出一点再弹回，
///   边界变得可感知；
/// * 归位弹簧调硬并保持临界阻尼，松手后干脆地吸附到最近一页，不来回摆。
///
/// TabBarView 会在最外层再套一层 `PageScrollPhysics`，翻到哪一页仍由框架
/// 计算，这里只负责边界行为与弹簧参数。
const ScrollPhysics ledgerTabSwipePhysics = _LedgerTabSnapPhysics(
  parent: BouncingScrollPhysics(),
);

class _LedgerTabSnapPhysics extends ScrollPhysics {
  const _LedgerTabSnapPhysics({super.parent});

  @override
  _LedgerTabSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _LedgerTabSnapPhysics(parent: buildParent(ancestor));

  // 框架默认 mass 0.5 / stiffness 100 / ratio 1.1，半页回弹约 0.5 秒且带
  // 余摆；这里把刚度提高到 280、阻尼收到临界，约 0.3 秒停稳，跟手感更脆。
  @override
  SpringDescription get spring => SpringDescription.withDampingRatio(
    mass: 0.5,
    stiffness: 280.0,
    ratio: 1.0,
  );
}
