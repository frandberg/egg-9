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
struct _72;
struct _50;
struct _52;
struct _54;
struct _63;
struct _66;
struct _68;
struct _70;
struct _40;
struct _61;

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
    device _72* _m4;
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

struct _60
{
    device _63* _m0;
    device _66* _m1;
    device _68* _m2;
    device _70* _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
    float _m9;
};

struct _61
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _63
{
    _61 _m0[1];
};

struct _64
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

struct _66
{
    _64 _m0[1];
};

struct _68
{
    uint _m0[1];
};

struct _70
{
    uint _m0[1];
};

struct _72
{
    _60 _m0[1];
};

constant float4 _617 = {};

struct main0_out
{
    float3 m_129 [[user(locn0)]];
    float3 m_132 [[user(locn1)]];
    float4 m_139 [[user(locn2)]];
    float2 m_164 [[user(locn3)]];
    uint m_171 [[user(locn4)]];
    float3 m_173 [[user(locn5)]];
    uint2 m_178 [[user(locn6)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _35& _74 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]], uint gl_InstanceIndex [[instance_id]])
{
    main0_out out = {};
    uint _384;
    uint _386;
    uint _398;
    bool _615;
    float4 _616;
    float4 _618;
    float4 _619;
    do
    {
        _384 = _74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m4;
        _386 = _74._m1->_m0[int(gl_InstanceIndex)].y;
        _398 = uint(int(gl_VertexIndex));
        if (_398 >= (_74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_386]._m8 * 3u))
        {
            _619 = _617;
            _618 = _617;
            _616 = _617;
            _615 = false;
            break;
        }
        uint _452 = _74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_386]._m5 + ((_74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m3->_m0[_74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m1->_m0[_386]._m7 + (_398 / 3u)] >> (8u * (_398 % 3u))) & 255u);
        _8 _464;
        _464._m0 = _74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_452]]._m0;
        _464._m1 = _74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_452]]._m1;
        _464._m2 = _74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m0->_m0[_74._m4->_m0[_74._m1->_m0[int(gl_InstanceIndex)].x]._m2->_m0[_452]]._m2;
        _619 = _464._m0;
        _618 = _464._m1;
        _616 = _464._m2;
        _615 = true;
        break;
    } while(false);
    if (_615)
    {
        _28 _476;
        _476._m0 = _74._m2->_m0[_384]._m0;
        _476._m1[0] = _74._m2->_m0[_384]._m1[0];
        _476._m1[1] = _74._m2->_m0[_384]._m1[1];
        _476._m1[2] = _74._m2->_m0[_384]._m1[2];
        _476._m2 = _74._m2->_m0[_384]._m2;
        _476._m3 = _74._m2->_m0[_384]._m3;
        _476._m4 = _74._m2->_m0[_384]._m4;
        _476._m5 = _74._m2->_m0[_384]._m5;
        _476._m6 = _74._m2->_m0[_384]._m6;
        _476._m7 = _74._m2->_m0[_384]._m7;
        _476._m8 = _74._m2->_m0[_384]._m8;
        _476._m9 = _74._m2->_m0[_384]._m9;
        _476._m10 = _74._m2->_m0[_384]._m10;
        float4 _486 = _476._m0 * float4(_619.xyz, 1.0);
        out.m_129 = _486.xyz;
        out.m_132 = float3x3(float3(_476._m1[0].xyz), float3(_476._m1[1].xyz), float3(_476._m1[2].xyz)) * _618.xyz;
        out.m_139 = float4(float3x3(_476._m0[0].xyz, _476._m0[1].xyz, _476._m0[2].xyz) * _616.xyz, _616.w * _476._m1[0].w);
        out.m_164 = float2(_619.w, _618.w);
        out.m_171 = _384;
        out.m_173 = _619.xyz;
        out.m_178 = uint2(2147483648u | _476._m6.z, _398);
        out.gl_Position = _74._m0 * _486;
        out.m_178 = uint2(_386, _398 / 3u);
    }
    else
    {
        out.m_171 = _384;
        out.m_178 = uint2(0u);
        out.gl_Position = float4(2.0, 2.0, 2.0, 1.0);
    }
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

