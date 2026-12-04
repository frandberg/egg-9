#pragma clang diagnostic ignored "-Wmissing-prototypes"

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct Lines;

struct PushConstants
{
    float4x4 view_projection;
    device Lines* lines;
    float2 size;
    uint encode_srgb;
};

struct Line
{
    float4 from_width;
    float4 to;
    float4 color;
};

struct Lines
{
    Line lines[1];
};

struct main0_out
{
    float4 frag_color [[color(0)]];
};

struct main0_in
{
    float4 in_color [[user(locn0), flat]];
};

static inline __attribute__((always_inline))
float3 linearToSrgb(thread const float3& linear)
{
    float3 cutoff = step(float3(0.003130800090730190277099609375), linear);
    float3 low = linear * 12.9200000762939453125;
    float3 high = (powr(fast::max(linear, float3(0.0)), float3(0.4166666567325592041015625)) * 1.05499994754791259765625) - float3(0.054999999701976776123046875);
    return mix(low, high, cutoff);
}

fragment main0_out main0(main0_in in [[stage_in]], constant PushConstants& push_constants [[buffer(0)]])
{
    main0_out out = {};
    float3 color = in.in_color.xyz;
    if (push_constants.encode_srgb != 0u)
    {
        float3 param = color;
        color = linearToSrgb(param);
    }
    out.frag_color = float4(color, in.in_color.w);
    return out;
}

