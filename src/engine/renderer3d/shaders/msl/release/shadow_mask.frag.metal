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
struct _40;
struct _34;
struct _37;
struct _39;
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
    uint4 _m9;
    float4 _m10;
};

struct _19
{
    float4x4 _m0;
    device _22* _m1;
    device _26* _m2;
    device _40* _m3;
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
    uint4 _m9;
    float4 _m10;
};

struct _26
{
    _24 _m0[1];
};

struct _31
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _34* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _37* _m12;
    device _39* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
    uint _m19;
};

struct _32
{
    float4 _m0;
    float4 _m1;
};

struct _34
{
    _32 _m0[1];
};

struct _37
{
    uint2 _m0[1];
};

struct _39
{
    uint _m0[1];
};

struct _40
{
    _31 _m0;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_73 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_83 [[id(0)]][1] /* unsized array hack */;
};

struct main0_in
{
    float2 m_94 [[user(locn0)]];
    uint m_50 [[user(locn1)]];
};

fragment void main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _19& _42 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _73 {spvDescriptorSet0.m_73};
    spvDescriptorArray<sampler> _83 {spvDescriptorSet1.m_83};

    _13 _55;
    _55._m0 = _42._m2->_m0[in.m_50]._m0;
    _55._m1[0] = _42._m2->_m0[in.m_50]._m1[0];
    _55._m1[1] = _42._m2->_m0[in.m_50]._m1[1];
    _55._m1[2] = _42._m2->_m0[in.m_50]._m1[2];
    _55._m2 = _42._m2->_m0[in.m_50]._m2;
    _55._m3 = _42._m2->_m0[in.m_50]._m3;
    _55._m4 = _42._m2->_m0[in.m_50]._m4;
    _55._m5 = _42._m2->_m0[in.m_50]._m5;
    _55._m6 = _42._m2->_m0[in.m_50]._m6;
    _55._m7 = _42._m2->_m0[in.m_50]._m7;
    _55._m8 = _42._m2->_m0[in.m_50]._m8;
    _55._m9 = _42._m2->_m0[in.m_50]._m9;
    _55._m10 = _42._m2->_m0[in.m_50]._m10;
    float _137;
    if (_55._m5.x != 4294967295u)
    {
        uint _76 = _55._m5.x;
        uint _87 = _55._m7.x;
        _137 = _55._m2.w * _73[_76].sample(_83[_87], in.m_94).w;
    }
    else
    {
        _137 = _55._m2.w;
    }
    if (_137 < _55._m3.w)
    {
        discard_fragment();
    }
}

