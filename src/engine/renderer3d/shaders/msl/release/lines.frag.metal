#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct _54;

struct _51
{
    float4x4 _m0;
    device _54* _m1;
    float2 _m2;
    uint _m3;
};

struct _52
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _54
{
    _52 _m0[1];
};

struct main0_out
{
    float4 m_71 [[color(0)]];
};

struct main0_in
{
    float4 m_44 [[user(locn0), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], constant _51& _56 [[buffer(0)]])
{
    main0_out out = {};
    float3 _102;
    if (_56._m3 != 0u)
    {
        _102 = mix(in.m_44.xyz * 12.9200000762939453125, (powr(fast::max(in.m_44.xyz, float3(0.0)), float3(0.4166666567325592041015625)) * 1.05499994754791259765625) - float3(0.054999999701976776123046875), step(float3(0.003130800090730190277099609375), in.m_44.xyz));
    }
    else
    {
        _102 = in.m_44.xyz;
    }
    out.m_71 = float4(_102, in.m_44.w);
    return out;
}

