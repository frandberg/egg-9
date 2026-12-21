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

struct _51;
struct _54;
struct _49;

struct _43
{
    int4 _m0;
    float4 _m1;
    float4 _m2;
    float2 _m3;
    float _m4;
    float _m5;
    float _m6;
    float _m7;
    uint _m8;
    uint _m9;
};

struct _48
{
    float2 _m0;
    device _51* _m1;
    device _54* _m2;
    uint _m3;
    uint _m4;
    uint _m5;
    uint _m6;
};

struct _49
{
    int4 _m0;
    float4 _m1;
    float4 _m2;
    float2 _m3;
    float _m4;
    float _m5;
    float _m6;
    float _m7;
    uint _m8;
    uint _m9;
};

struct _51
{
    _49 _m0[1];
};

struct _52
{
    float2 _m0;
    float _m1;
    float _m2;
    float2 _m3;
    float _m4;
    float _m5;
    float _m6;
    float _m7;
    uint _m8;
    uint _m9;
};

struct _54
{
    _52 _m0[1];
};

constant spvUnsafeArray<uint, 6> _26 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
constant spvUnsafeArray<float2, 4> _77 = spvUnsafeArray<float2, 4>({ float2(-0.5), float2(0.5, -0.5), float2(0.5), float2(-0.5, 0.5) });

struct main0_out
{
    uint m_100 [[user(locn0)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _48& _56 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    spvUnsafeArray<uint, 6> _127 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
    main0_out out = {};
    uint _125 = uint(int(gl_VertexIndex));
    uint _126 = _125 / 6u;
    _43 _66;
    _66._m0 = _56._m1->_m0[_126]._m0;
    _66._m1 = _56._m1->_m0[_126]._m1;
    _66._m2 = _56._m1->_m0[_126]._m2;
    _66._m3 = _56._m1->_m0[_126]._m3;
    _66._m4 = _56._m1->_m0[_126]._m4;
    _66._m5 = _56._m1->_m0[_126]._m5;
    _66._m6 = _56._m1->_m0[_126]._m6;
    _66._m7 = _56._m1->_m0[_126]._m7;
    _66._m8 = _56._m1->_m0[_126]._m8;
    _66._m9 = _56._m1->_m0[_126]._m9;
    _127 = _26;
    out.m_100 = _126;
    out.gl_Position = float4((((float2(_66._m0.xy) + ((_77[_127[_125 % 6u]] + float2(0.5)) * float2(_66._m0.zw))) / _56._m0) * 2.0) - float2(1.0), 0.0, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

