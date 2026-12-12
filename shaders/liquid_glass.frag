#version 320 es

// 液态玻璃折射滤镜：移植 Kyant0/AndroidLiquidGlass 的 lens 效果
// （Apache-2.0）。核心差异点：位移方向用圆角矩形 SDF 的解析梯度
// （边缘法线）而非径向方向；缓动用圆弧函数而非 smoothstep，贴边
// 位移足量且快速衰减；depthEffect 混入径向方向制造透镜纵深；
// 色散为七采样光谱合成，角落最强。
// 通过 ImageFilter.shader + BackdropFilter 使用，仅支持 Impeller。
// uniform 约定：第一个 vec2 由引擎填充为滤镜输入纹理尺寸（物理像素），
// 第一个 sampler2D 由引擎绑定为滤镜输入（玻璃背后的内容）。

precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec2 u_size;

// 玻璃参数（物理像素）。
uniform float u_radius;     // 表面圆角半径
uniform float u_height;     // 边缘折射区宽度（Kyant0 refractionHeight）
uniform float u_amount;     // 边缘最大位移（Kyant0 refractionAmount，向内）
uniform float u_depth;      // 透镜纵深：混入径向方向的比例 0..1
uniform float u_chroma;     // 色散强度（1 = Kyant0 chromaticAberration 开）
uniform float u_edge_glow;  // 边缘高光强度 0..1

uniform sampler2D u_texture;

out vec4 frag_color;

// 圆角矩形 SDF：返回值 < 0 表示在表面内部。
float rounded_rect(vec2 p, vec2 size, float r) {
  vec2 half_size = size * 0.5;
  vec2 q = abs(p - half_size) - (half_size - vec2(r));
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// 圆角矩形 SDF 的解析梯度（边缘外法线）；非角落区域为轴向。
vec2 sd_gradient(vec2 p, vec2 size, float r) {
  vec2 half_size = size * 0.5;
  vec2 q = abs(p - half_size) - (half_size - vec2(r));
  if (q.x >= 0.0 || q.y >= 0.0) {
    return sign(p - half_size) * normalize(max(q, vec2(0.0)));
  }
  float grad_x = step(q.y, q.x);
  return sign(p - half_size) * vec2(grad_x, 1.0 - grad_x);
}

// 圆弧缓动：x=1 -> 1，x=0 -> 0，贴边保持大位移（Kyant0 circleMap）。
float circle_map(float x) {
  return 1.0 - sqrt(max(1.0 - x * x, 0.0));
}

vec2 to_uv(vec2 px) {
  vec2 uv = px / u_size;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return clamp(uv, vec2(0.001), vec2(0.999));
}

vec4 sample_backdrop(vec2 px) {
  return texture(u_texture, to_uv(px));
}

void main() {
  vec4 color = vec4(0.0);
  vec2 p = FlutterFragCoord().xy;
  vec2 half_size = u_size * 0.5;
  vec2 centered = p - half_size;
  float d = rounded_rect(p, u_size, u_radius);

  // 只保留一个返回点：Flutter 的 shader 编译器对 sampler + 多 return
  // 会给出 Windows 后端兼容性告警（flutter/flutter#190809）。
  if (d <= 0.0) {
    float edge = -d; // 到边缘的距离，内部为正

    if (edge >= u_height) {
      // 折射区外的内部原样透出（外层已做过背景模糊）。
      color = sample_backdrop(p);
    } else {
      // 圆弧缓动：贴边位移最大，向内衰减到 0。
      float bend = circle_map(1.0 - edge / max(u_height, 1.0)) * u_amount;
      // 位移方向：边缘法线为主，混入径向方向给透镜纵深。
      float grad_radius = min(u_radius * 1.5, min(half_size.x, half_size.y));
      vec2 grad = normalize(
        sd_gradient(p, u_size, grad_radius) +
        u_depth * normalize(centered + vec2(0.0001, 0.0001))
      );
      // 向内折射：把背后内容往透镜里“卷”（Kyant0 传负 refractionAmount）。
      vec2 refracted = p - bend * grad;

      // 色散：七采样光谱合成，角落最强（Kyant0 同款配方）。
      float intensity =
          u_chroma * (centered.x * centered.y) / (half_size.x * half_size.y);
      vec2 dispersed = bend * grad * intensity;

      // Kyant0 的七采样配方会同时合成 alpha；Flutter 的 BackdropFilter
      // 也可能收到透明背景，保留 alpha 才不会把透明区硬填成黑色。
      color = vec4(0.0);
      vec4 red = sample_backdrop(refracted + dispersed);
      color.r += red.r / 3.5;
      color.a += red.a / 7.0;
      vec4 orange = sample_backdrop(refracted + dispersed * (2.0 / 3.0));
      color.r += orange.r / 3.5;
      color.g += orange.g / 7.0;
      color.a += orange.a / 7.0;
      vec4 yellow = sample_backdrop(refracted + dispersed * (1.0 / 3.0));
      color.r += yellow.r / 3.5;
      color.g += yellow.g / 3.5;
      color.a += yellow.a / 7.0;
      vec4 green = sample_backdrop(refracted);
      color.g += green.g / 3.5;
      color.a += green.a / 7.0;
      vec4 cyan = sample_backdrop(refracted - dispersed * (1.0 / 3.0));
      color.g += cyan.g / 3.5;
      color.b += cyan.b / 3.0;
      color.a += cyan.a / 7.0;
      vec4 blue = sample_backdrop(refracted - dispersed * (2.0 / 3.0));
      color.b += blue.b / 3.0;
      color.a += blue.a / 7.0;
      vec4 purple = sample_backdrop(refracted - dispersed);
      color.r += purple.r / 7.0;
      color.b += purple.b / 3.0;
      color.a += purple.a / 7.0;

      // 边缘高光：贴边一圈渐亮，顶部略强（模拟上方光源）。
      float rim = 1.0 - smoothstep(0.0, 6.0, edge);
      vec2 dir = normalize(centered + vec2(0.0001, 0.0001));
      float top = clamp(0.5 - dir.y * 0.75, 0.0, 1.0);
      color.rgb += rim * u_edge_glow * (0.35 + 0.65 * top);
    }
  }

  frag_color = color;
}
