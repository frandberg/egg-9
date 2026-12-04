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

struct _26
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_24 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_40 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_105 [[color(0)]];
};

struct main0_in
{
    float2 m_12 [[user(locn0)]];
    float3 m_107 [[user(locn1), flat]];
    float m_110 [[user(locn2), flat]];
    float2 m_87 [[user(locn3)]];
    float m_91 [[user(locn4), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _26& _28 [[buffer(2)]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _24 {spvDescriptorSet0.m_24};
    spvDescriptorArray<sampler> _40 {spvDescriptorSet1.m_40};

    main0_out out = {};
    float4 _56 = _24[_28._m0].read(uint2(int2(gl_FragCoord.xy)), 0);
    float _60 = _56.z;
    float _122;
    if (_60 > 0.0)
    {
        float2 _72 = (_56.xy * 2.0) - float2(1.0);
        _122 = mix(1.0, fast::max(dot(float3(_72, sqrt(fast::max(1.0 - dot(_72, _72), 0.0))), fast::normalize(float3(-in.m_87, in.m_91))), 0.0), _60);
    }
    else
    {
        _122 = 1.0;
    }
    out.m_105 = float4((in.m_107 * powr(fast::max(1.0 - length(in.m_12), 0.0), in.m_110)) * _122, 1.0);
    return out;
}

