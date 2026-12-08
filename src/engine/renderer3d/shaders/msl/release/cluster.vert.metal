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

struct _38;
struct _42;
struct _55;
struct _69;
struct _50;
struct _52;
struct _54;
struct _62;
struct _65;
struct _67;
struct _40;
struct _60;

struct _8
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _28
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

struct _35
{
    float4x4 _m0;
    device _38* _m1;
    device _42* _m2;
    device _55* _m3;
    device _69* _m4;
};

struct _38
{
    uint2 _m0[1];
};

struct _40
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

struct _42
{
    _40 _m0[1];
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
    device _52* _m12;
    device _54* _m13;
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

struct _52
{
    uint2 _m0[1];
};

struct _54
{
    uint _m0[1];
};

struct _55
{
    _47 _m0;
};

struct _59
{
    device _62* _m0;
    device _65* _m1;
    device _67* _m2;
    uint _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    float _m8;
};

struct _60
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _62
{
    _60 _m0[1];
};

struct _63
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
};

struct _65
{
    _63 _m0[1];
};

struct _67
{
    uint _m0[1];
};

struct _69
{
    _59 _m0[1];
};

constant float4 _542 = {};

struct main0_out
{
    float3 m_126 [[user(locn0)]];
    float3 m_129 [[user(locn1)]];
    float4 m_136 [[user(locn2)]];
    float2 m_161 [[user(locn3)]];
    uint m_168 [[user(locn4)]];
    float3 m_170 [[user(locn5)]];
    uint2 m_175 [[user(locn6)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _35& _71 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]], uint gl_InstanceIndex [[instance_id]])
{
    main0_out out = {};
    uint _341;
    uint _343;
    uint _365;
    bool _540;
    float4 _541;
    float4 _543;
    float4 _544;
    do
    {
        _341 = _71._m4->_m0[_71._m1->_m0[int(gl_InstanceIndex)].x]._m3;
        _343 = _71._m1->_m0[int(gl_InstanceIndex)].y;
        _365 = uint(int(gl_VertexIndex));
        if (_365 >= (_71._m4->_m0[_71._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_343]._m6 * 3u))
        {
            _544 = _542;
            _543 = _542;
            _541 = _542;
            _540 = false;
            break;
        }
        uint _380 = _71._m4->_m0[_71._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_343]._m5 + _365;
        _8 _392;
        _392._m0 = _71._m4->_m0[_71._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_71._m4->_m0[_71._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_380]]._m0;
        _392._m1 = _71._m4->_m0[_71._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_71._m4->_m0[_71._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_380]]._m1;
        _392._m2 = _71._m4->_m0[_71._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_71._m4->_m0[_71._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_380]]._m2;
        _544 = _392._m0;
        _543 = _392._m1;
        _541 = _392._m2;
        _540 = true;
        break;
    } while(false);
    if (_540)
    {
        _28 _404;
        _404._m0 = _71._m2->_m0[_341]._m0;
        _404._m1[0] = _71._m2->_m0[_341]._m1[0];
        _404._m1[1] = _71._m2->_m0[_341]._m1[1];
        _404._m1[2] = _71._m2->_m0[_341]._m1[2];
        _404._m2 = _71._m2->_m0[_341]._m2;
        _404._m3 = _71._m2->_m0[_341]._m3;
        _404._m4 = _71._m2->_m0[_341]._m4;
        _404._m5 = _71._m2->_m0[_341]._m5;
        _404._m6 = _71._m2->_m0[_341]._m6;
        _404._m7 = _71._m2->_m0[_341]._m7;
        _404._m8 = _71._m2->_m0[_341]._m8;
        _404._m9 = _71._m2->_m0[_341]._m9;
        _404._m10 = _71._m2->_m0[_341]._m10;
        float4 _414 = _404._m0 * float4(_544.xyz, 1.0);
        out.m_126 = _414.xyz;
        out.m_129 = float3x3(float3(_404._m1[0].xyz), float3(_404._m1[1].xyz), float3(_404._m1[2].xyz)) * _543.xyz;
        out.m_136 = float4(float3x3(_404._m0[0].xyz, _404._m0[1].xyz, _404._m0[2].xyz) * _541.xyz, _541.w * _404._m1[0].w);
        out.m_161 = float2(_544.w, _543.w);
        out.m_168 = _341;
        out.m_170 = _544.xyz;
        out.m_175 = uint2(2147483648u | _404._m6.z, _365);
        out.gl_Position = _71._m0 * _414;
        out.m_175 = uint2(_343, _365 / 3u);
    }
    else
    {
        out.m_168 = _341;
        out.m_175 = uint2(0u);
        out.gl_Position = float4(2.0, 2.0, 2.0, 1.0);
    }
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

