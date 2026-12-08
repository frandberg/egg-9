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
struct _34;
struct _48;
struct _42;
struct _45;
struct _47;
struct _32;
struct _28;

struct _8
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _21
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

struct _27
{
    float4x4 _m0;
    device _30* _m1;
    device _34* _m2;
    device _48* _m3;
};

struct _28
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _30
{
    _28 _m0[1];
};

struct _32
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

struct _34
{
    _32 _m0[1];
};

struct _39
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _42* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _45* _m12;
    device _47* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
    uint _m19;
};

struct _40
{
    float4 _m0;
    float4 _m1;
};

struct _42
{
    _40 _m0[1];
};

struct _45
{
    uint2 _m0[1];
};

struct _47
{
    uint _m0[1];
};

struct _48
{
    _39 _m0;
};

struct main0_out
{
    float3 m_105 [[user(locn0)]];
    float3 m_108 [[user(locn1)]];
    float4 m_115 [[user(locn2)]];
    float2 m_140 [[user(locn3)]];
    uint m_147 [[user(locn4)]];
    float3 m_149 [[user(locn5)]];
    uint2 m_154 [[user(locn6)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _27& _50 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]], uint gl_InstanceIndex [[instance_id]])
{
    main0_out out = {};
    uint _183 = uint(int(gl_InstanceIndex));
    _8 _188;
    _188._m0 = _50._m1->_m0[int(gl_VertexIndex)]._m0;
    _188._m1 = _50._m1->_m0[int(gl_VertexIndex)]._m1;
    _188._m2 = _50._m1->_m0[int(gl_VertexIndex)]._m2;
    _21 _206;
    _206._m0 = _50._m2->_m0[_183]._m0;
    _206._m1[0] = _50._m2->_m0[_183]._m1[0];
    _206._m1[1] = _50._m2->_m0[_183]._m1[1];
    _206._m1[2] = _50._m2->_m0[_183]._m1[2];
    _206._m2 = _50._m2->_m0[_183]._m2;
    _206._m3 = _50._m2->_m0[_183]._m3;
    _206._m4 = _50._m2->_m0[_183]._m4;
    _206._m5 = _50._m2->_m0[_183]._m5;
    _206._m6 = _50._m2->_m0[_183]._m6;
    _206._m7 = _50._m2->_m0[_183]._m7;
    _206._m8 = _50._m2->_m0[_183]._m8;
    _206._m9 = _50._m2->_m0[_183]._m9;
    _206._m10 = _50._m2->_m0[_183]._m10;
    float4 _216 = _206._m0 * float4(_188._m0.xyz, 1.0);
    out.m_105 = _216.xyz;
    out.m_108 = float3x3(float3(_206._m1[0].xyz), float3(_206._m1[1].xyz), float3(_206._m1[2].xyz)) * _188._m1.xyz;
    out.m_115 = float4(float3x3(_206._m0[0].xyz, _206._m0[1].xyz, _206._m0[2].xyz) * _188._m2.xyz, _188._m2.w * _206._m1[0].w);
    out.m_140 = float2(_188._m0.w, _188._m1.w);
    out.m_147 = _183;
    out.m_149 = _188._m0.xyz;
    out.m_154 = uint2(2147483648u | _206._m6.z, uint(int(gl_VertexIndex)));
    out.gl_Position = _50._m0 * _216;
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

