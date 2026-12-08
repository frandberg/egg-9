#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct _53;
struct _58;
struct _70;
struct _87;
struct _65;
struct _67;
struct _69;
struct _78;
struct _81;
struct _83;
struct _85;
struct _76;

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
    device _87* _m4;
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

struct _75
{
    device _78* _m0;
    device _81* _m1;
    device _83* _m2;
    device _85* _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
    float _m9;
};

struct _76
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _78
{
    _76 _m0[1];
};

struct _79
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
    char _m0_final_padding[8];
};

struct _81
{
    _79 _m0[1];
};

struct _83
{
    uint _m0[1];
};

struct _85
{
    uint _m0[1];
};

struct _87
{
    _75 _m0[1];
};

constant float4 _433 = {};

struct main0_out
{
    float2 m_26 [[user(locn0)]];
    uint m_38 [[user(locn1)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _50& _89 [[buffer(0)]], uint gl_InstanceIndex [[instance_id]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint _295;
    bool _431;
    float4 _434;
    float4 _435;
    do
    {
        _295 = _89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m4;
        uint _309 = uint(int(gl_VertexIndex));
        if (_309 >= (_89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_89._m1->_m0[int(gl_InstanceIndex)].y]._m8 * 3u))
        {
            _435 = _433;
            _434 = _433;
            _431 = false;
            break;
        }
        uint _363 = _89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_89._m1->_m0[int(gl_InstanceIndex)].y]._m5 + ((_89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m3->_m0[_89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_89._m1->_m0[int(gl_InstanceIndex)].y]._m7 + (_309 / 3u)] >> (8u * (_309 % 3u))) & 255u);
        _8 _375;
        _375._m0 = _89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_363]]._m0;
        _375._m1 = _89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_363]]._m1;
        _375._m2 = _89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_89._m4->_m0[_89._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_363]]._m2;
        _435 = _375._m0;
        _434 = _375._m1;
        _431 = true;
        break;
    } while(false);
    if (_431)
    {
        out.m_26 = float2(_435.w, _434.w);
        out.m_38 = _295;
        out.gl_Position = (_89._m0 * _89._m2->_m0[_295]._m0) * float4(_435.xyz, 1.0);
    }
    else
    {
        out.m_38 = _295;
        out.gl_Position = float4(2.0, 2.0, 2.0, 1.0);
    }
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

