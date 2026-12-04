#pragma clang diagnostic ignored "-Wmissing-prototypes"

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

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

struct _19
{
    uint _m0;
    uint _m1;
    float2 _m2;
    uint _m3;
    uint _m4;
    uint _m5;
    float _m6;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_17 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_33 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_155 [[color(0)]];
};

struct main0_in
{
    float2 m_56 [[user(locn0)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _19& _21 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _17 {spvDescriptorSet0.m_17};
    spvDescriptorArray<sampler> _33 {spvDescriptorSet1.m_33};

    main0_out out = {};
    float _62 = -_21._m2.x;
    float _121 = -_21._m2.y;
    out.m_155 = float4((((((((_17[_21._m0].sample(_33[_21._m1], (in.m_56 + float2(_21._m2.x * (-2.0), 0.0))).xyz + (_17[_21._m0].sample(_33[_21._m1], (in.m_56 + float2(_62, _21._m2.y))).xyz * 2.0)) + _17[_21._m0].sample(_33[_21._m1], (in.m_56 + float2(0.0, _21._m2.y * 2.0))).xyz) + (_17[_21._m0].sample(_33[_21._m1], (in.m_56 + _21._m2)).xyz * 2.0)) + _17[_21._m0].sample(_33[_21._m1], (in.m_56 + float2(_21._m2.x * 2.0, 0.0))).xyz) + (_17[_21._m0].sample(_33[_21._m1], (in.m_56 + float2(_21._m2.x, _121))).xyz * 2.0)) + _17[_21._m0].sample(_33[_21._m1], (in.m_56 + float2(0.0, _21._m2.y * (-2.0)))).xyz) + (_17[_21._m0].sample(_33[_21._m1], (in.m_56 + float2(_62, _121))).xyz * 2.0)) * float3(0.083333335816860198974609375), 1.0);
    return out;
}

