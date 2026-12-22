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

struct _30;
struct _28;

struct _20
{
    spvUnsafeArray<float2, 3> _m0;
    float _m1;
    uint _m2;
    spvUnsafeArray<float2, 3> _m3;
    uint _m4;
    uint _m5;
    float4 _m6;
    float4 _m7;
};

struct _25
{
    float4x4 _m0;
    device _30* _m1;
    uint _m2;
    uint _m3;
};

struct _28
{
    float2 _m0[3];
    float _m1;
    uint _m2;
    float2 _m3[3];
    uint _m4;
    uint _m5;
    float4 _m6;
    float4 _m7;
};

struct _30
{
    _28 _m0[1];
};

struct main0_out
{
    float2 m_46 [[user(locn0)]];
    uint m_53 [[user(locn1)]];
    float4 m_74 [[user(locn2)]];
    uint m_59 [[user(locn3)]];
    uint m_64 [[user(locn4)]];
    float4 m_69 [[user(locn5)]];
    float m_79 [[user(locn6)]];
    float2 m_81 [[user(locn7)]];
    float m_83 [[user(locn8)]];
    uint m_84 [[user(locn9)]];
    float4 m_88 [[user(locn10)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _25& _32 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint _13 = uint(int(gl_VertexIndex));
    uint _15 = _13 % 3u;
    uint _40 = _13 / 3u;
    _20 _44;
    _44._m0[0] = _32._m1->_m0[_40]._m0[0];
    _44._m0[1] = _32._m1->_m0[_40]._m0[1];
    _44._m0[2] = _32._m1->_m0[_40]._m0[2];
    _44._m1 = _32._m1->_m0[_40]._m1;
    _44._m2 = _32._m1->_m0[_40]._m2;
    _44._m3[0] = _32._m1->_m0[_40]._m3[0];
    _44._m3[1] = _32._m1->_m0[_40]._m3[1];
    _44._m3[2] = _32._m1->_m0[_40]._m3[2];
    _44._m4 = _32._m1->_m0[_40]._m4;
    _44._m5 = _32._m1->_m0[_40]._m5;
    _44._m6 = _32._m1->_m0[_40]._m6;
    _44._m7 = _32._m1->_m0[_40]._m7;
    spvUnsafeArray<float2, 3> _120 = _44._m0;
    spvUnsafeArray<float2, 3> _123 = _44._m3;
    out.m_46 = _123[_15];
    out.m_53 = _44._m2 & 16777215u;
    out.m_59 = _44._m2 & 4278190080u;
    out.m_64 = _44._m4;
    out.m_69 = _44._m7;
    out.m_74 = _44._m6;
    out.m_79 = 0.0;
    out.m_81 = float2(0.0);
    out.m_83 = 0.0;
    out.m_84 = _44._m5;
    out.m_88 = float4(0.0);
    out.gl_Position = _32._m0 * float4(_120[_15], _44._m1, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

