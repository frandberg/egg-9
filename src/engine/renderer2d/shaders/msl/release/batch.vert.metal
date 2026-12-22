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
constant spvUnsafeArray<float2, 4> _161 = spvUnsafeArray<float2, 4>({ float2(0.0, 1.0), float2(1.0), float2(1.0, 0.0), float2(0.0) });

struct main0_out
{
    float2 m_149 [[user(locn0)]];
    uint m_169 [[user(locn1)]];
    float4 m_200 [[user(locn2)]];
    uint m_174 [[user(locn3)]];
    uint m_179 [[user(locn4)]];
    float4 m_184 [[user(locn5)]];
    float m_205 [[user(locn6)]];
    float2 m_209 [[user(locn7)]];
    float m_211 [[user(locn8)]];
    uint m_215 [[user(locn9)]];
    float4 m_219 [[user(locn10)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _76& _81 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    spvUnsafeArray<uint, 6> _249 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
    main0_out out = {};
    uint _247 = uint(int(gl_VertexIndex));
    uint _248 = _247 / 6u;
    _249 = _33;
    uint _254 = _247 % 6u;
    _71 _91;
    _91._m0 = _81._m1->_m0[_248]._m0;
    _91._m1 = float3(_81._m1->_m0[_248]._m1);
    _91._m2 = _81._m1->_m0[_248]._m2;
    _91._m3 = _81._m1->_m0[_248]._m3;
    _91._m4 = _81._m1->_m0[_248]._m4;
    _91._m5 = _81._m1->_m0[_248]._m5;
    _91._m6 = _81._m1->_m0[_248]._m6;
    _91._m7 = _81._m1->_m0[_248]._m7;
    _91._m8 = _81._m1->_m0[_248]._m8;
    uint _311;
    if ((_91._m2 & 2147483648u) != 0u)
    {
        _311 = (_249[_254] + 3u) % 4u;
    }
    else
    {
        _311 = _249[_254];
    }
    out.m_149 = _91._m3.xy + (_91._m3.zw * _161[_311]);
    out.m_169 = _91._m2 & 16777215u;
    out.m_174 = _91._m2 & 4278190080u;
    out.m_179 = _91._m5;
    float _263 = dot(_91._m0.xy, _91._m0.xy);
    float2 _312;
    if (_263 > 0.0)
    {
        _312 = _91._m0.xy * rsqrt(_263);
    }
    else
    {
        _312 = float2(0.0);
    }
    float _280 = dot(_91._m0.zw, _91._m0.zw);
    float2 _313;
    if (_280 > 0.0)
    {
        _313 = _91._m0.zw * rsqrt(_280);
    }
    else
    {
        _313 = float2(0.0);
    }
    out.m_184 = float4(_312, _313);
    out.m_200 = _91._m4;
    out.m_205 = _91._m6;
    out.m_209 = _101[_249[_254]];
    out.m_211 = _91._m7;
    out.m_215 = _91._m8;
    out.m_219 = _91._m3;
    out.gl_Position = _81._m0 * float4(float3((_91._m0.xy * _101[_249[_254]].x) + (_91._m0.zw * _101[_249[_254]].y), 0.0) + _91._m1, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

