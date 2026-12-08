#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct _53;
struct _58;
struct _70;
struct _84;
struct _65;
struct _67;
struct _69;
struct _77;
struct _80;
struct _82;
struct _75;

struct _8
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _50
{
    float4x4 _m0;
    device _53* _m1;
    device _58* _m2;
    device _70* _m3;
    device _84* _m4;
};

struct _53
{
    uint2 _m0[1];
};

struct _56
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

struct _58
{
    _56 _m0[1];
};

struct _62
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _65* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _67* _m12;
    device _69* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
    uint _m19;
};

struct _63
{
    float4 _m0;
    float4 _m1;
};

struct _65
{
    _63 _m0[1];
};

struct _67
{
    uint2 _m0[1];
};

struct _69
{
    uint _m0[1];
};

struct _70
{
    _62 _m0;
};

struct _74
{
    device _77* _m0;
    device _80* _m1;
    device _82* _m2;
    uint _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    float _m8;
};

struct _75
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _77
{
    _75 _m0[1];
};

struct _78
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
};

struct _80
{
    _78 _m0[1];
};

struct _82
{
    uint _m0[1];
};

struct _84
{
    _74 _m0[1];
};

constant float4 _359 = {};

struct main0_out
{
    float2 m_26 [[user(locn0)]];
    uint m_38 [[user(locn1)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _50& _86 [[buffer(0)]], uint gl_InstanceIndex [[instance_id]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint _253;
    bool _357;
    float4 _360;
    float4 _361;
    do
    {
        _253 = _86._m4->_m0[_86._m1->_m0[int(gl_InstanceIndex)].x]._m3;
        uint _277 = uint(int(gl_VertexIndex));
        if (_277 >= (_86._m4->_m0[_86._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_86._m1->_m0[int(gl_InstanceIndex)].y]._m6 * 3u))
        {
            _361 = _359;
            _360 = _359;
            _357 = false;
            break;
        }
        uint _292 = _86._m4->_m0[_86._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_86._m1->_m0[int(gl_InstanceIndex)].y]._m5 + _277;
        _8 _304;
        _304._m0 = _86._m4->_m0[_86._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_86._m4->_m0[_86._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_292]]._m0;
        _304._m1 = _86._m4->_m0[_86._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_86._m4->_m0[_86._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_292]]._m1;
        _304._m2 = _86._m4->_m0[_86._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_86._m4->_m0[_86._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_292]]._m2;
        _361 = _304._m0;
        _360 = _304._m1;
        _357 = true;
        break;
    } while(false);
    if (_357)
    {
        out.m_26 = float2(_361.w, _360.w);
        out.m_38 = _253;
        out.gl_Position = (_86._m0 * _86._m2->_m0[_253]._m0) * float4(_361.xyz, 1.0);
    }
    else
    {
        out.m_38 = _253;
        out.gl_Position = float4(2.0, 2.0, 2.0, 1.0);
    }
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

