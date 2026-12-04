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

struct _49;
struct _47;

struct _40
{
    float2 _m0;
    float _m1;
    float _m2;
    float3 _m3;
    float _m4;
    float _m5;
};

struct _46
{
    float4x4 _m0;
    device _49* _m1;
};

struct _47
{
    float2 _m0;
    float _m1;
    float _m2;
    packed_float3 _m3;
    float _m4;
    float _m5;
    char _m0_final_padding[12];
};

struct _49
{
    _47 _m0[1];
};

constant spvUnsafeArray<uint, 6> _26 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
constant spvUnsafeArray<float2, 4> _72 = spvUnsafeArray<float2, 4>({ float2(-0.5), float2(0.5, -0.5), float2(0.5), float2(-0.5, 0.5) });

struct main0_out
{
    float2 m_81 [[user(locn0)]];
    float3 m_84 [[user(locn1)]];
    float m_95 [[user(locn2)]];
    float2 m_99 [[user(locn3)]];
    float m_104 [[user(locn4)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant _46& _51 [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    spvUnsafeArray<uint, 6> _135 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
    main0_out out = {};
    uint _133 = uint(int(gl_VertexIndex));
    uint _134 = _133 / 6u;
    _40 _61;
    _61._m0 = _51._m1->_m0[_134]._m0;
    _61._m1 = _51._m1->_m0[_134]._m1;
    _61._m2 = _51._m1->_m0[_134]._m2;
    _61._m3 = float3(_51._m1->_m0[_134]._m3);
    _61._m4 = _51._m1->_m0[_134]._m4;
    _61._m5 = _51._m1->_m0[_134]._m5;
    _135 = _26;
    float2 _79 = _72[_135[_133 % 6u]] * 2.0;
    out.m_81 = _79;
    out.m_84 = _61._m3 * _61._m2;
    out.m_95 = _61._m4;
    float2 _103 = _79 * _61._m1;
    out.m_99 = _103;
    out.m_104 = _61._m5;
    out.gl_Position = _51._m0 * float4(_61._m0 + _103, 0.0, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

