//
//  LiquidGlass.metal
//  智阅题库 · 液态玻璃的 Metal 着色器
//
//  三个 [[stitchable]] 函数，对应 SwiftUI 的三个效果修饰符：
//    liquidLens  → distortionEffect：标签栏镜头把内容往中心拉，边缘弯折（真实折射）
//    glassEdge   → colorEffect：卡片 / 玻璃条的边缘高光（上亮下暗 + 角度闪光 + 轻微色散）
//    glassSheen  → colorEffect：玻璃表面的顶部高光 + 缓慢流动的柔光带
//
//  约定：position 与 boundingRect 处在同一坐标系，先减掉 rect.xy 再按 rect.zw 归一化，
//  这样无论 SwiftUI 传的是视图内坐标还是父坐标，结果都一致。
//  三个函数都不改 alpha，只改颜色 / 采样位置，着色器缺席时界面不会缺块。
//

#include <metal_stdlib>
using namespace metal;

// 镜头折射：越靠边采样点越往中心收 → 中间放大、边缘弯折
[[stitchable]] float2 liquidLens(float2 position, float4 rect, float strength) {
    float2 size = max(rect.zw, float2(1.0, 1.0));
    float2 local = position - rect.xy;
    float2 uv = local / size;
    float2 c = uv - float2(0.5, 0.5);
    float r2 = dot(c, c);
    float2 warped = c * (1.0 - strength * r2);
    return (warped + float2(0.5, 0.5)) * size + rect.xy;
}

// 玻璃边缘：贴边处最亮，上方比下方亮，左上角带一道闪光，三个通道衰减略有差异（色散）
[[stitchable]] half4 glassEdge(float2 position, half4 color, float4 rect, float radius, float strength) {
    float2 size = max(rect.zw, float2(1.0, 1.0));
    // 胶囊 / 圆形的 radius 传的是 999，这里夹到短边一半，圆形距离场才对得上
    float r = min(radius, min(size.x, size.y) * 0.5);
    float2 p = (position - rect.xy) - size * 0.5;
    float2 b = size * 0.5 - float2(r, r);
    float2 d = abs(p) - b;
    float dist = length(max(d, float2(0.0, 0.0))) + min(max(d.x, d.y), 0.0) - r;
    float rim = 1.0 - smoothstep(-9.0, 0.0, dist);
    float ang = atan2(p.y, p.x);
    float top = 0.5 - 0.5 * sin(ang);
    float glint = pow(max(0.0, cos(ang + 2.35)), 10.0);
    float3 base = float3(color.rgb) * (0.62 + 0.50 * top + 1.10 * glint) * strength;
    base.r *= (0.90 + 0.22 * rim);
    base.b *= (0.90 + 0.12 * (1.0 - rim));
    return half4(half3(base), color.a);
}

// 玻璃表面：顶部高光 + 一条缓慢横扫的柔光带
[[stitchable]] half4 glassSheen(float2 position, half4 color, float4 rect, float time, float strength) {
    float2 size = max(rect.zw, float2(1.0, 1.0));
    float2 uv = (position - rect.xy) / size;
    float sweep = 0.5 + 0.5 * sin((uv.x * 1.6 + uv.y * 2.4) * 3.14159265 - time * 1.1);
    float top = 1.0 - uv.y;
    float sheen = (0.55 * top * top + 0.45 * sweep * top) * strength;
    return half4(color.rgb * half(1.0 + sheen), color.a);
}
