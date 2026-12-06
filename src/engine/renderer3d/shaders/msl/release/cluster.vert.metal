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

struct _37;
struct _41;
struct _54;
struct _68;
struct _49;
struct _51;
struct _53;
struct _61;
struct _64;
struct _66;
struct _39;
struct _59;

struct _8
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _27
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

struct _34
{
    float4x4 _m0;
    device _37* _m1;
    device _41* _m2;
    device _54* _m3;
    device _68* _m4;
};

struct _37
{
    uint2 _m0[1];
};

struct _39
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

struct _41
{
    _39 _m0[1];
};

struct _46
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _49* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _51* _m12;
    device _53* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
};

struct _47
{
    float4 _m0;
    float4 _m1;
};

struct _49
{
    _47 _m0[1];
};

struct _51
{
    uint2 _m0[1];
};

struct _53
{
    uint _m0[1];
};

struct _54
{
    _46 _m0;
};

struct _58
{
    device _61* _m0;
    device _64* _m1;
    device _66* _m2;
    uint _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    float _m8;
};

struct _59
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _61
{
    _59 _m0[1];
};

struct _62
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
};

struct _64
{
    _62 _m0[1];
};

struct _66
{
    uint _m0[1];
};

struct _68
{
    _58 _m0[1];
};

constant float4 _499 = {};

struct main0_out
{
    float3 m_125 [[user(locn0)]];
    float3 m_128 [[user(locn1)]];
    float4 m_135 [[user(locn2)]];
    float2 m_160 [[user(locn3)]];
    uint m_167 [[user(locn4)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _34& _70 [[buffer(0)]], uint gl_InstanceIndex [[instance_id]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint _315;
    bool _497;
    float4 _498;
    float4 _500;
    float4 _501;
    do
    {
        _315 = _70._m4->_m0[_70._m1->_m0[int(gl_InstanceIndex)].x]._m3;
        uint _337 = uint(int(gl_VertexIndex));
        if (_337 >= (_70._m4->_m0[_70._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_70._m1->_m0[int(gl_InstanceIndex)].y]._m6 * 3u))
        {
            _501 = _499;
            _500 = _499;
            _498 = _499;
            _497 = false;
            break;
        }
        uint _352 = _70._m4->_m0[_70._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_70._m1->_m0[int(gl_InstanceIndex)].y]._m5 + _337;
        _8 _364;
        _364._m0 = _70._m4->_m0[_70._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_70._m4->_m0[_70._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_352]]._m0;
        _364._m1 = _70._m4->_m0[_70._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_70._m4->_m0[_70._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_352]]._m1;
        _364._m2 = _70._m4->_m0[_70._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_70._m4->_m0[_70._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_352]]._m2;
        _501 = _364._m0;
        _500 = _364._m1;
        _498 = _364._m2;
        _497 = true;
        break;
    } while(false);
    if (_497)
    {
        _27 _376;
        _376._m0 = _70._m2->_m0[_315]._m0;
        _376._m1[0] = _70._m2->_m0[_315]._m1[0];
        _376._m1[1] = _70._m2->_m0[_315]._m1[1];
        _376._m1[2] = _70._m2->_m0[_315]._m1[2];
        _376._m2 = _70._m2->_m0[_315]._m2;
        _376._m3 = _70._m2->_m0[_315]._m3;
        _376._m4 = _70._m2->_m0[_315]._m4;
        _376._m5 = _70._m2->_m0[_315]._m5;
        _376._m6 = _70._m2->_m0[_315]._m6;
        _376._m7 = _70._m2->_m0[_315]._m7;
        _376._m8 = _70._m2->_m0[_315]._m8;
        float4 _386 = _376._m0 * float4(_501.xyz, 1.0);
        out.m_125 = _386.xyz;
        out.m_128 = float3x3(float3(_376._m1[0].xyz), float3(_376._m1[1].xyz), float3(_376._m1[2].xyz)) * _500.xyz;
        out.m_135 = float4(float3x3(_376._m0[0].xyz, _376._m0[1].xyz, _376._m0[2].xyz) * _498.xyz, _498.w * _376._m1[0].w);
        out.m_160 = float2(_501.w, _500.w);
        out.m_167 = _315;
        out.gl_Position = _70._m0 * _386;
    }
    else
    {
        out.m_167 = _315;
        out.gl_Position = float4(2.0, 2.0, 2.0, 1.0);
    }
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

