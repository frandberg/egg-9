#pragma clang diagnostic ignored "-Wmissing-prototypes"
#pragma clang diagnostic ignored "-Wmissing-braces"

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

template<typename T, size_t Num>
struct spvUnsafeArray
{
    T elements[Num ? Num : 1];
    
    thread T& operator [] (size_t pos) thread
    {
        return elements[pos];
    }
    constexpr const thread T& operator [] (size_t pos) const thread
    {
        return elements[pos];
    }
    
    device T& operator [] (size_t pos) device
    {
        return elements[pos];
    }
    constexpr const device T& operator [] (size_t pos) const device
    {
        return elements[pos];
    }
    
    constexpr const constant T& operator [] (size_t pos) const constant
    {
        return elements[pos];
    }
    
    threadgroup T& operator [] (size_t pos) threadgroup
    {
        return elements[pos];
    }
    constexpr const threadgroup T& operator [] (size_t pos) const threadgroup
    {
        return elements[pos];
    }
};

struct _79;
struct _77;

struct _71
{
    float4 _m0;
    float3 _m1;
    uint _m2;
    float4 _m3;
    float4 _m4;
    uint _m5;
    float _m6;
    float _m7;
    uint _m8;
};

struct _76
{
    float4x4 _m0;
    device _79* _m1;
    uint _m2;
    uint _m3;
    char _m4_pad[16];
    float2 _m4;
};

struct _77
{
    float4 _m0;
    packed_float3 _m1;
    uint _m2;
    float4 _m3;
    float4 _m4;
    uint _m5;
    float _m6;
    float _m7;
    uint _m8;
};

struct _79
{
    _77 _m0[1];
};

constant spvUnsafeArray<uint, 6> _33 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
constant spvUnsafeArray<float2, 4> _101 = spvUnsafeArray<float2, 4>({ float2(-0.5), float2(0.5, -0.5), float2(0.5), float2(-0.5, 0.5) });
constant spvUnsafeArray<float2, 4> _249 = spvUnsafeArray<float2, 4>({ float2(0.0, 1.0), float2(1.0), float2(1.0, 0.0), float2(0.0) });

struct main0_out
{
    float2 m_238 [[user(locn0)]];
    uint m_257 [[user(locn1)]];
    float4 m_287 [[user(locn2)]];
    uint m_262 [[user(locn3)]];
    uint m_266 [[user(locn4)]];
    float4 m_271 [[user(locn5)]];
    float m_291 [[user(locn6)]];
    float2 m_295 [[user(locn7)]];
    float m_297 [[user(locn8)]];
    uint m_301 [[user(locn9)]];
    float4 m_305 [[user(locn10)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _76& _81 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    spvUnsafeArray<uint, 6> _333 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
    main0_out out = {};
    uint _331 = uint(int(gl_VertexIndex));
    uint _332 = _331 / 6u;
    _333 = _33;
    uint _338 = _331 % 6u;
    _71 _91;
    _91._m0 = _81._m1->_m0[_332]._m0;
    _91._m1 = float3(_81._m1->_m0[_332]._m1);
    _91._m2 = _81._m1->_m0[_332]._m2;
    _91._m3 = _81._m1->_m0[_332]._m3;
    _91._m4 = _81._m1->_m0[_332]._m4;
    _91._m5 = _81._m1->_m0[_332]._m5;
    _91._m6 = _81._m1->_m0[_332]._m6;
    _91._m7 = _81._m1->_m0[_332]._m7;
    _91._m8 = _81._m1->_m0[_332]._m8;
    uint _112 = _91._m2 & 4278190080u;
    bool _116 = (_112 & 1073741824u) != 0u;
    bool _123;
    if (_116)
    {
        _123 = (_112 & 83886080u) != 0u;
    }
    else
    {
        _123 = _116;
    }
    float2 _397;
    if (_123)
    {
        float2 _152 = (_81._m4 * 0.5) / float2(fast::max(abs((_81._m0 * float4(_91._m1, 1.0)).w), 9.9999999747524270787835121154785e-07));
        _397 = _101[_333[_338]] * (float2(1.0) + (fast::min(float2(1.0) / fast::max(float2(length((_81._m0 * float4(_91._m0.xy, 0.0, 0.0)).xy * _152), length((_81._m0 * float4(_91._m0.zw, 0.0, 0.0)).xy * _152)), float2(9.9999999747524270787835121154785e-07)), float2(1000000.0)) * 2.0));
    }
    else
    {
        _397 = _101[_333[_338]];
    }
    uint _398;
    if ((_91._m2 & 2147483648u) != 0u)
    {
        _398 = (_333[_338] + 3u) % 4u;
    }
    else
    {
        _398 = _333[_338];
    }
    out.m_238 = _91._m3.xy + (_91._m3.zw * _249[_398]);
    out.m_257 = _91._m2 & 16777215u;
    out.m_262 = _112;
    out.m_266 = _91._m5;
    float _347 = dot(_91._m0.xy, _91._m0.xy);
    float2 _399;
    if (_347 > 0.0)
    {
        _399 = _91._m0.xy * rsqrt(_347);
    }
    else
    {
        _399 = float2(0.0);
    }
    float _364 = dot(_91._m0.zw, _91._m0.zw);
    float2 _400;
    if (_364 > 0.0)
    {
        _400 = _91._m0.zw * rsqrt(_364);
    }
    else
    {
        _400 = float2(0.0);
    }
    out.m_271 = float4(_399, _400);
    out.m_287 = _91._m4;
    out.m_291 = _91._m6;
    out.m_295 = _397;
    out.m_297 = _91._m7;
    out.m_301 = _91._m8;
    out.m_305 = _91._m3;
    out.gl_Position = _81._m0 * float4(float3((_91._m0.xy * _397.x) + (_91._m0.zw * _397.y), 0.0) + _91._m1, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

