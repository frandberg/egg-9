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

struct _39;
struct _43;
struct _56;
struct _50;
struct _53;
struct _55;
struct _41;
struct _37;

struct _8
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _30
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
    uint4 _m9;
    float4 _m10;
};

struct _36
{
    float4x4 _m0;
    device _39* _m1;
    device _43* _m2;
    device _56* _m3;
};

struct _37
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _39
{
    _37 _m0[1];
};

struct _41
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
    uint4 _m9;
    float4 _m10;
};

struct _43
{
    _41 _m0[1];
};

struct _47
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _50* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _53* _m12;
    device _55* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
    uint _m19;
};

struct _48
{
    float4 _m0;
    float4 _m1;
};

struct _50
{
    _48 _m0[1];
};

struct _53
{
    uint2 _m0[1];
};

struct _55
{
    uint _m0[1];
};

struct _56
{
    _47 _m0;
};

struct main0_out
{
    float3 m_179 [[user(locn0)]];
    float3 m_182 [[user(locn1)]];
    float4 m_185 [[user(locn2)]];
    float2 m_189 [[user(locn3)]];
    uint m_193 [[user(locn4)]];
    float3 m_195 [[user(locn5)]];
    uint2 m_221 [[user(locn6)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _36& _58 [[buffer(0)]], uint gl_InstanceIndex [[instance_id]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint _202 = uint(int(gl_InstanceIndex));
    _8 _212;
    _212._m0 = _58._m1->_m0[int(gl_VertexIndex)]._m0;
    _212._m1 = _58._m1->_m0[int(gl_VertexIndex)]._m1;
    _212._m2 = _58._m1->_m0[int(gl_VertexIndex)]._m2;
    _30 _251;
    _251._m0 = _58._m2->_m0[_202]._m0;
    _251._m1[0] = _58._m2->_m0[_202]._m1[0];
    _251._m1[1] = _58._m2->_m0[_202]._m1[1];
    _251._m1[2] = _58._m2->_m0[_202]._m1[2];
    _251._m2 = _58._m2->_m0[_202]._m2;
    _251._m3 = _58._m2->_m0[_202]._m3;
    _251._m4 = _58._m2->_m0[_202]._m4;
    _251._m5 = _58._m2->_m0[_202]._m5;
    _251._m6 = _58._m2->_m0[_202]._m6;
    _251._m7 = _58._m2->_m0[_202]._m7;
    _251._m8 = _58._m2->_m0[_202]._m8;
    _251._m9 = _58._m2->_m0[_202]._m9;
    _251._m10 = _58._m2->_m0[_202]._m10;
    float4 _261 = _251._m0 * float4(_212._m0.xyz, 1.0);
    out.gl_Position = _58._m0 * _261;
    out.m_179 = _261.xyz;
    out.m_182 = float3x3(float3(_251._m1[0].xyz), float3(_251._m1[1].xyz), float3(_251._m1[2].xyz)) * _212._m1.xyz;
    out.m_185 = float4(float3x3(_251._m0[0].xyz, _251._m0[1].xyz, _251._m0[2].xyz) * _212._m2.xyz, _212._m2.w * _251._m1[0].w);
    out.m_189 = float2(_212._m0.w, _212._m1.w);
    out.m_193 = _202;
    out.m_195 = _212._m0.xyz;
    out.m_221 = uint2(2147483648u | _58._m2->_m0[_202]._m6.z, uint(int(gl_VertexIndex)));
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

