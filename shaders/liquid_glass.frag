#version 320 es

// 液态玻璃滤镜：对背后内容做边缘折射、色散与一圈高光。
// 通过 ImageFilter.shader + BackdropFilter 使用，仅支持 Impeller。
// uniform 约定：第一个 vec2 由引擎填充为滤镜输入纹理尺寸（物理像素），
// 第一个 sampler2D 由引擎绑定为滤镜输入（玻璃背后的内容）。

precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec2 u_size;

// 玻璃参数（物理像素）。
uniform float u_radius;     // 表面圆角半径
uniform float u_refract;    // 边缘折射位移幅度
uniform float u_chroma;     // RGB 色散比例（相对折射位移）
uniform float u_zone;       // 从边缘向内的折射过渡区宽度
uniform float u_edge_glow;  // 边缘高光强度 0..1

uniform sampler2D u_texture;

out vec4 frag_color;

// 圆角矩形 SDF：返回值 < 0 表示在表面内部。
float rounded_rect(vec2 p, vec2 size, float r) {
  vec2 half_size = size * 0.5;
  vec2 q = abs(p - half_size) - (half_size - vec2(r));
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec2 to_uv(vec2 px) {
  vec2 uv = px / u_size;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return clamp(uv, vec2(0.001), vec2(0.999));
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  float d = rounded_rect(p, u_size, u_radius);

  // 圆角外不输出内容（ClipRRect 已裁切，这里再兜底一次避免描边渗色）。
  if (d > 0.0) {
    frag_color = vec4(0.0);
    return;
  }

  float edge = -d; // 到边缘的距离，内部为正
  vec2 dir = normalize(p - u_size * 0.5 + vec2(0.0001, 0.0001));

  // 折射系数：边缘最强，向内平滑衰减。
  float t = clamp(1.0 - edge / max(u_zone, 1.0), 0.0, 1.0);
  float bend = t * t * (3.0 - 2.0 * t);
  vec2 lens = dir * bend * u_refract;

  // 色散：三个通道以略不同的折射率采样，边缘出现细彩虹边。
  float ca = u_chroma * bend;
  vec3 color;
  color.r = texture(u_texture, to_uv(p + lens * (1.0 + ca))).r;
  color.g = texture(u_texture, to_uv(p + lens)).g;
  color.b = texture(u_texture, to_uv(p + lens * (1.0 - ca))).b;

  // 边缘高光：贴边一圈渐亮，顶部略强（模拟上方光源）。
  float rim = 1.0 - smoothstep(0.0, 6.0, edge);
  float top = clamp(0.5 - dir.y * 0.75, 0.0, 1.0);
  color += rim * u_edge_glow * (0.35 + 0.65 * top);

  frag_color = vec4(color, 1.0);
}
