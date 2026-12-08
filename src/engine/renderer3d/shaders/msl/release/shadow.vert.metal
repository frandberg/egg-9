#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct _45;
struct _50;
struct _63;
struct _57;
struct _60;
struct _62;
struct _43;

struct _8
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _42
{
    float4x4 _m0;
    device _45* _m1;
    device _50* _m2;
    device _63* _m3;
};

struct _43
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _45
{
    _43 _m0[1];
};

struct _48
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

struct _50
{
    _48 _m0[1];
};

struct _54
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _57* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _60* _m12;
    device _62* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
    uint _m19;
};

struct _55
{
    float4 _m0;
    float4 _m1;
};

struct _57
{
    _55 _m0[1];
};

struct _60
{
    uint2 _m0[1];
};

struct _62
{
    uint _m0[1];
};

struct _63
{
    _54 _m0;
};

struct main0_out
{
    float2 m_19 [[user(locn0)]];
    uint m_31 [[user(locn1)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _42& _65 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]], uint gl_InstanceIndex [[instance_id]])
{
    main0_out out = {};
    uint _99 = uint(int(gl_InstanceIndex));
    _8 _104;
    _104._m0 = _65._m1->_m0[int(gl_VertexIndex)]._m0;
    _104._m1 = _65._m1->_m0[int(gl_VertexIndex)]._m1;
    _104._m2 = _65._m1->_m0[int(gl_VertexIndex)]._m2;
    out.m_19 = float2(_104._m0.w, _104._m1.w);
    out.m_31 = _99;
    out.gl_Position = (_65._m0 * _65._m2->_m0[_99]._m0) * float4(_104._m0.xyz, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

