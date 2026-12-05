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

struct _22;
struct _26;
struct _32;
struct _31;
struct _24;
struct _20;

struct _13
{
    float4x4 _m0;
    spvUnsafeArray<float4, 3> _m1;
    float4 _m2;
    float4 _m3;
    float4 _m4;
    uint4 _m5;
    uint4 _m6;
    uint4 _m7;
    uint4 _m8;
};

struct _19
{
    float4x4 _m0;
    device _22* _m1;
    device _26* _m2;
    device _32* _m3;
};

struct _20
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _22
{
    _20 _m0[1];
};

struct _24
{
    float4x4 _m0;
    float4 _m1[3];
    float4 _m2;
    float4 _m3;
    float4 _m4;
    uint4 _m5;
    uint4 _m6;
    uint4 _m7;
    uint4 _m8;
};

struct _26
{
    _24 _m0[1];
};

struct _28
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _31* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
};

struct _29
{
    float4 _m0;
    float4 _m1;
};

struct _31
{
    _29 _m0[1];
};

struct _32
{
    _28 _m0;
};

struct _48
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct main0_out
{
    float3 m_103 [[user(locn0)]];
    float3 m_106 [[user(locn1)]];
    float4 m_113 [[user(locn2)]];
    float2 m_139 [[user(locn3)]];
    uint m_146 [[user(locn4)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _19& _34 [[buffer(0)]], uint gl_InstanceIndex [[instance_id]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    _13 _47;
    _47._m0 = _34._m2->_m0[int(gl_InstanceIndex)]._m0;
    _47._m1[0] = _34._m2->_m0[int(gl_InstanceIndex)]._m1[0];
    _47._m1[1] = _34._m2->_m0[int(gl_InstanceIndex)]._m1[1];
    _47._m1[2] = _34._m2->_m0[int(gl_InstanceIndex)]._m1[2];
    _47._m2 = _34._m2->_m0[int(gl_InstanceIndex)]._m2;
    _47._m3 = _34._m2->_m0[int(gl_InstanceIndex)]._m3;
    _47._m4 = _34._m2->_m0[int(gl_InstanceIndex)]._m4;
    _47._m5 = _34._m2->_m0[int(gl_InstanceIndex)]._m5;
    _47._m6 = _34._m2->_m0[int(gl_InstanceIndex)]._m6;
    _47._m7 = _34._m2->_m0[int(gl_InstanceIndex)]._m7;
    _47._m8 = _34._m2->_m0[int(gl_InstanceIndex)]._m8;
    _48 _60;
    _60._m0 = _34._m1->_m0[int(gl_VertexIndex)]._m0;
    _60._m1 = _34._m1->_m0[int(gl_VertexIndex)]._m1;
    _60._m2 = _34._m1->_m0[int(gl_VertexIndex)]._m2;
    float4 _75 = _47._m0 * float4(_60._m0.xyz, 1.0);
    out.m_103 = _75.xyz;
    out.m_106 = float3x3(float3(_47._m1[0].xyz), float3(_47._m1[1].xyz), float3(_47._m1[2].xyz)) * _60._m1.xyz;
    out.m_113 = float4(float3x3(_47._m0[0].xyz, _47._m0[1].xyz, _47._m0[2].xyz) * _60._m2.xyz, _60._m2.w * _47._m1[0].w);
    out.m_139 = float2(_60._m0.w, _60._m1.w);
    out.m_146 = uint(int(gl_InstanceIndex));
    out.gl_Position = _34._m0 * _75;
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

