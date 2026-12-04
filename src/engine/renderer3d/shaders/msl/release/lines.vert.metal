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

struct _18;
struct _16;

struct _8
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _15
{
    float4x4 _m0;
    device _18* _m1;
    float2 _m2;
    uint _m3;
};

struct _16
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _18
{
    _16 _m0[1];
};

constant spvUnsafeArray<uint, 6> _44 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 1u, 3u });

struct main0_out
{
    float4 m_99 [[user(locn0)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _15& _20 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    do
    {
        int _31 = int(gl_VertexIndex) / 6;
        _8 _35;
        _35._m0 = _20._m1->_m0[_31]._m0;
        _35._m1 = _20._m1->_m0[_31]._m1;
        _35._m2 = _20._m1->_m0[_31]._m2;
        int _46 = int(gl_VertexIndex) % 6;
        float4 _65 = _20._m0 * float4(_35._m0.xyz, 1.0);
        float4 _76 = _20._m0 * float4(_35._m1.xyz, 1.0);
        float _80 = _65.z;
        bool _82 = _80 < 0.0;
        bool _88;
        if (_82)
        {
            _88 = _76.z < 0.0;
        }
        else
        {
            _88 = _82;
        }
        if (_88)
        {
            out.gl_Position = float4(2.0, 2.0, 2.0, 1.0);
            out.m_99 = float4(0.0);
            break;
        }
        float4 _286;
        if (_82)
        {
            _286 = mix(_65, _76, float4(_80 / (_80 - _76.z)));
        }
        else
        {
            _286 = _65;
        }
        float _120 = _76.z;
        float4 _288;
        if (_120 < 0.0)
        {
            _288 = mix(_76, _286, float4(_120 / (_120 - _286.z)));
        }
        else
        {
            _288 = _76;
        }
        float2 _143 = _20._m2 * 0.5;
        float2 _165 = ((_288.xy / float2(_288.w)) * _143) - ((_286.xy / float2(_286.w)) * _143);
        float _168 = length(_165);
        float2 _289;
        if (_168 > 9.9999999747524270787835121154785e-07)
        {
            _289 = _165 / float2(_168);
        }
        else
        {
            _289 = float2(1.0, 0.0);
        }
        float _192 = _35._m0.w * 0.5;
        bool _196 = _44[_46] >= 2u;
        float4 _201 = _196 ? _288 : _286;
        float _292;
        if ((_44[_46] % 2u) == 0u)
        {
            _292 = _35._m0.w * (-0.5);
        }
        else
        {
            _292 = _192;
        }
        float _294;
        if (_196)
        {
            _294 = _192;
        }
        else
        {
            _294 = _35._m0.w * (-0.5);
        }
        float _234 = _201.w;
        out.gl_Position = float4(_201.xy + ((((float2(-_289.y, _289.x) * _292) + (_289 * _294)) / _143) * _234), _201.z - (9.9999997473787516355514526367188e-05 * _234), _234);
        out.m_99 = _35._m2;
        break;
    } while(false);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

