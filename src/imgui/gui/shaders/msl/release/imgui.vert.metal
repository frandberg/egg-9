#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct _49;

struct _47
{
    float2 _m0;
    float2 _m1;
    device _49* _m2;
    device _49* _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
};

struct _49
{
    uint _m0[1];
};

struct main0_out
{
    float2 m_147 [[user(locn0)]];
    float4 m_150 [[user(locn1)]];
    uint m_153 [[user(locn2)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _47& _51 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint _43 = uint(int(gl_VertexIndex));
    uint _81 = (_51._m4 + ((_51._m3->_m0[_43 >> uint(1)] >> ((_43 & 1u) * 16u)) & 65535u)) * 5u;
    float4 _127 = unpack_unorm4x8_to_float(_51._m2->_m0[_81 + 4u]);
    float4 _195;
    if (_51._m6 != 0u)
    {
        float3 _137 = _127.xyz;
        float3 _188 = select(_137 * float3(0.077399380505084991455078125), powr((_137 + float3(0.054999999701976776123046875)) * float3(0.947867333889007568359375), float3(2.400000095367431640625)), _137 > float3(0.040449999272823333740234375));
        float4 _190 = _127;
        _190.x = _188.x;
        _190.y = _188.y;
        _190.z = _188.z;
        _195 = _190;
    }
    else
    {
        _195 = _127;
    }
    out.m_147 = float2(as_type<float>(_51._m2->_m0[_81 + 2u]), as_type<float>(_51._m2->_m0[_81 + 3u]));
    out.m_150 = _195;
    out.m_153 = _51._m5;
    out.gl_Position = float4((float2(as_type<float>(_51._m2->_m0[_81]), as_type<float>(_51._m2->_m0[_81 + 1u])) * _51._m0) + _51._m1, 0.0, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

