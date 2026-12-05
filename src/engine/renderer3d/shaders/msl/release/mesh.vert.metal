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
struct _40;
struct _34;
struct _37;
struct _39;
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
    device _40* _m3;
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

struct _31
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _34* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _37* _m12;
    device _39* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
};

struct _32
{
    float4 _m0;
    float4 _m1;
};

struct _34
{
    _32 _m0[1];
};

struct _37
{
    uint2 _m0[1];
};

struct _39
{
    uint _m0[1];
};

struct _40
{
    _31 _m0;
};

struct _56
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct main0_out
{
    float3 m_111 [[user(locn0)]];
    float3 m_114 [[user(locn1)]];
    float4 m_121 [[user(locn2)]];
    float2 m_146 [[user(locn3)]];
    uint m_153 [[user(locn4)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _19& _42 [[buffer(0)]], uint gl_InstanceIndex [[instance_id]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    _13 _55;
    _55._m0 = _42._m2->_m0[int(gl_InstanceIndex)]._m0;
    _55._m1[0] = _42._m2->_m0[int(gl_InstanceIndex)]._m1[0];
    _55._m1[1] = _42._m2->_m0[int(gl_InstanceIndex)]._m1[1];
    _55._m1[2] = _42._m2->_m0[int(gl_InstanceIndex)]._m1[2];
    _55._m2 = _42._m2->_m0[int(gl_InstanceIndex)]._m2;
    _55._m3 = _42._m2->_m0[int(gl_InstanceIndex)]._m3;
    _55._m4 = _42._m2->_m0[int(gl_InstanceIndex)]._m4;
    _55._m5 = _42._m2->_m0[int(gl_InstanceIndex)]._m5;
    _55._m6 = _42._m2->_m0[int(gl_InstanceIndex)]._m6;
    _55._m7 = _42._m2->_m0[int(gl_InstanceIndex)]._m7;
    _55._m8 = _42._m2->_m0[int(gl_InstanceIndex)]._m8;
    _56 _68;
    _68._m0 = _42._m1->_m0[int(gl_VertexIndex)]._m0;
    _68._m1 = _42._m1->_m0[int(gl_VertexIndex)]._m1;
    _68._m2 = _42._m1->_m0[int(gl_VertexIndex)]._m2;
    float4 _83 = _55._m0 * float4(_68._m0.xyz, 1.0);
    out.m_111 = _83.xyz;
    out.m_114 = float3x3(float3(_55._m1[0].xyz), float3(_55._m1[1].xyz), float3(_55._m1[2].xyz)) * _68._m1.xyz;
    out.m_121 = float4(float3x3(_55._m0[0].xyz, _55._m0[1].xyz, _55._m0[2].xyz) * _68._m2.xyz, _68._m2.w * _55._m1[0].w);
    out.m_146 = float2(_68._m0.w, _68._m1.w);
    out.m_153 = uint(int(gl_InstanceIndex));
    out.gl_Position = _42._m0 * _83;
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

