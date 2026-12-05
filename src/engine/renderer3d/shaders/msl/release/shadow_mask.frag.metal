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

template<typename T>
struct spvDescriptor
{
    T value;
};

template<typename T>
struct spvDescriptorArray
{
    spvDescriptorArray(const device spvDescriptor<T>* ptr) : ptr(&ptr->value)
    {
    }
    const device T& operator [] (size_t i) const
    {
        return ptr[i];
    }
    const device T* ptr;
};

struct _22;
struct _26;
struct _32;
struct _31;
struct _24;

struct _13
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

struct _19
{
    float4x4 _m0;
    device _22* _m1;
    device _26* _m2;
    device _32* _m3;
};

struct _20
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _22
{
    _20 _m0[1];
};

struct _24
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

struct _26
{
    _24 _m0[1];
};

struct _28
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _31* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
};

struct _29
{
    float4 _m0;
    float4 _m1;
};

struct _31
{
    _29 _m0[1];
};

struct _32
{
    _28 _m0;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_65 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_75 [[id(0)]][1] /* unsized array hack */;
};

struct main0_in
{
    float2 m_87 [[user(locn0)]];
    uint m_42 [[user(locn1)]];
};

fragment void main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _19& _34 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _65 {spvDescriptorSet0.m_65};
    spvDescriptorArray<sampler> _75 {spvDescriptorSet1.m_75};

    _13 _47;
    _47._m0 = _34._m2->_m0[in.m_42]._m0;
    _47._m1[0] = _34._m2->_m0[in.m_42]._m1[0];
    _47._m1[1] = _34._m2->_m0[in.m_42]._m1[1];
    _47._m1[2] = _34._m2->_m0[in.m_42]._m1[2];
    _47._m2 = _34._m2->_m0[in.m_42]._m2;
    _47._m3 = _34._m2->_m0[in.m_42]._m3;
    _47._m4 = _34._m2->_m0[in.m_42]._m4;
    _47._m5 = _34._m2->_m0[in.m_42]._m5;
    _47._m6 = _34._m2->_m0[in.m_42]._m6;
    _47._m7 = _34._m2->_m0[in.m_42]._m7;
    _47._m8 = _34._m2->_m0[in.m_42]._m8;
    float _126;
    if (_47._m5.x != 4294967295u)
    {
        uint _68 = _47._m5.x;
        uint _79 = _47._m7.x;
        _126 = _47._m2.w * _65[_68].sample(_75[_79], in.m_87).w;
    }
    else
    {
        _126 = _47._m2.w;
    }
    if (_126 < _47._m3.w)
    {
        discard_fragment();
    }
}

