# ML Kit 的组件注册器只通过反射实例化：ComponentDiscovery 用
# Class.getDeclaredConstructor().newInstance() 建对象。R8 看不到直接调用，
# 会把无参构造删掉，注册器加载失败后 MlKitContext 里就没有 SharedPrefManager，
# 首次 OCR 会在 mlkit_vision_common.zzmj.<init> 抛 NPE。
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
}
