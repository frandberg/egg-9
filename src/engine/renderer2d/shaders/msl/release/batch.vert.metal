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
    char _m0_final_padding[4];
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
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _76& _81 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    spvUnsafeArray<uint, 6> _240 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
    main0_out out = {};
    uint _238 = uint(int(gl_VertexIndex));
    uint _239 = _238 / 6u;
    _240 = _33;
    uint _245 = _238 % 6u;
    _71 _91;
    _91._m0 = _81._m1->_m0[_239]._m0;
    _91._m1 = float3(_81._m1->_m0[_239]._m1);
    _91._m2 = _81._m1->_m0[_239]._m2;
    _91._m3 = _81._m1->_m0[_239]._m3;
    _91._m4 = _81._m1->_m0[_239]._m4;
    _91._m5 = _81._m1->_m0[_239]._m5;
    _91._m6 = _81._m1->_m0[_239]._m6;
    _91._m7 = _81._m1->_m0[_239]._m7;
    uint _300;
    if ((_91._m2 & 2147483648u) != 0u)
    {
        _300 = (_240[_245] + 3u) % 4u;
    }
    else
    {
        _300 = _240[_245];
    }
    out.m_149 = _91._m3.xy + (_91._m3.zw * _161[_300]);
    out.m_169 = _91._m2 & 67108863u;
    out.m_174 = _91._m2 & 4227858432u;
    out.m_179 = _91._m5;
    float _254 = dot(_91._m0.xy, _91._m0.xy);
    float2 _301;
    if (_254 > 0.0)
    {
        _301 = _91._m0.xy * rsqrt(_254);
    }
    else
    {
        _301 = float2(0.0);
    }
    float _271 = dot(_91._m0.zw, _91._m0.zw);
    float2 _302;
    if (_271 > 0.0)
    {
        _302 = _91._m0.zw * rsqrt(_271);
    }
    else
    {
        _302 = float2(0.0);
    }
    out.m_184 = float4(_301, _302);
    out.m_200 = _91._m4;
    out.m_205 = _91._m6;
    out.m_209 = _101[_240[_245]];
    out.m_211 = _91._m7;
    out.gl_Position = _81._m0 * float4(float3((_91._m0.xy * _101[_240[_245]].x) + (_91._m0.zw * _101[_240[_245]].y), 0.0) + _91._m1, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

