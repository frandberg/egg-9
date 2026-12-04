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

struct _29
{
    char _m0_pad[44];
    uint _m0;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_16 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_28 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_9 [[color(0)]];
};

struct main0_in
{
    float2 m_44 [[user(locn0)]];
    float4 m_11 [[user(locn1)]];
    uint m_19 [[user(locn2)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _29& _31 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _16 {spvDescriptorSet0.m_16};
    spvDescriptorArray<sampler> _28 {spvDescriptorSet1.m_28};

    main0_out out = {};
    uint _21 = in.m_19;
    out.m_9 = in.m_11 * _16[_21].sample(_28[_31._m0], in.m_44);
    return out;
}

