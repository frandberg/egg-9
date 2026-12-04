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

struct _89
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
    spvDescriptor<texture2d<float>> m_49 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_57 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_142 [[color(0)]];
};

struct main0_in
{
    float2 m_144 [[user(locn0)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _89& _91 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _49 {spvDescriptorSet0.m_49};
    spvDescriptorArray<sampler> _57 {spvDescriptorSet1.m_57};

    main0_out out = {};
    float3 _234 = float3(_91._m6);
    float _156 = _91._m2.x * (-0.5);
    float _161 = _91._m2.y * (-0.5);
    float2 _163 = in.m_144 + float2(_156, _161);
    float _170 = _91._m2.x * 0.5;
    float2 _176 = in.m_144 + float2(_170, _161);
    float _187 = _91._m2.y * 0.5;
    float2 _189 = in.m_144 + float2(_156, _187);
    float2 _201 = in.m_144 + float2(_170, _187);
    float3 _207 = (((((fast::max((_49[_91._m0].sample(_57[_91._m1], in.m_144).xyz * mix(_49[_91._m4].sample(_57[_91._m1], in.m_144).xyz, float3(1.0), float3(_49[_91._m5].sample(_57[_91._m1], in.m_144).x))) - _234, float3(0.0)) * 4.0) + fast::max((_49[_91._m0].sample(_57[_91._m1], _163).xyz * mix(_49[_91._m4].sample(_57[_91._m1], _163).xyz, float3(1.0), float3(_49[_91._m5].sample(_57[_91._m1], _163).x))) - _234, float3(0.0))) + fast::max((_49[_91._m0].sample(_57[_91._m1], _176).xyz * mix(_49[_91._m4].sample(_57[_91._m1], _176).xyz, float3(1.0), float3(_49[_91._m5].sample(_57[_91._m1], _176).x))) - _234, float3(0.0))) + fast::max((_49[_91._m0].sample(_57[_91._m1], _189).xyz * mix(_49[_91._m4].sample(_57[_91._m1], _189).xyz, float3(1.0), float3(_49[_91._m5].sample(_57[_91._m1], _189).x))) - _234, float3(0.0))) + fast::max((_49[_91._m0].sample(_57[_91._m1], _201).xyz * mix(_49[_91._m4].sample(_57[_91._m1], _201).xyz, float3(1.0), float3(_49[_91._m5].sample(_57[_91._m1], _201).x))) - _234, float3(0.0))) * float3(0.125);
    out.m_142 = float4(_207, 1.0);
    return out;
}

