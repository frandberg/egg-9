#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct _52;
struct _57;
struct _69;
struct _83;
struct _64;
struct _66;
struct _68;
struct _76;
struct _79;
struct _81;
struct _74;

struct _8
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _49
{
    float4x4 _m0;
    device _52* _m1;
    device _57* _m2;
    device _69* _m3;
    device _83* _m4;
};

struct _52
{
    uint2 _m0[1];
};

struct _55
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

struct _57
{
    _55 _m0[1];
};

struct _61
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _64* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _66* _m12;
    device _68* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
};

struct _62
{
    float4 _m0;
    float4 _m1;
};

struct _64
{
    _62 _m0[1];
};

struct _66
{
    uint2 _m0[1];
};

struct _68
{
    uint _m0[1];
};

struct _69
{
    _61 _m0;
};

struct _73
{
    device _76* _m0;
    device _79* _m1;
    device _81* _m2;
    uint _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    float _m8;
};

struct _74
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _76
{
    _74 _m0[1];
};

struct _77
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
};

struct _79
{
    _77 _m0[1];
};

struct _81
{
    uint _m0[1];
};

struct _83
{
    _73 _m0[1];
};

constant float4 _350 = {};

struct main0_out
{
    float2 m_25 [[user(locn0)]];
    uint m_37 [[user(locn1)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _49& _85 [[buffer(0)]], uint gl_InstanceIndex [[instance_id]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint _246;
    bool _348;
    float4 _351;
    float4 _352;
    do
    {
        _246 = _85._m4->_m0[_85._m1->_m0[int(gl_InstanceIndex)].x]._m3;
        uint _268 = uint(int(gl_VertexIndex));
        if (_268 >= (_85._m4->_m0[_85._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_85._m1->_m0[int(gl_InstanceIndex)].y]._m6 * 3u))
        {
            _352 = _350;
            _351 = _350;
            _348 = false;
            break;
        }
        uint _283 = _85._m4->_m0[_85._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_85._m1->_m0[int(gl_InstanceIndex)].y]._m5 + _268;
        _8 _295;
        _295._m0 = _85._m4->_m0[_85._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_85._m4->_m0[_85._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_283]]._m0;
        _295._m1 = _85._m4->_m0[_85._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_85._m4->_m0[_85._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_283]]._m1;
        _295._m2 = _85._m4->_m0[_85._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_85._m4->_m0[_85._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_283]]._m2;
        _352 = _295._m0;
        _351 = _295._m1;
        _348 = true;
        break;
    } while(false);
    if (_348)
    {
        out.m_25 = float2(_352.w, _351.w);
        out.m_37 = _246;
        out.gl_Position = (_85._m0 * _85._m2->_m0[_246]._m0) * float4(_352.xyz, 1.0);
    }
    else
    {
        out.m_37 = _246;
        out.gl_Position = float4(2.0, 2.0, 2.0, 1.0);
    }
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

