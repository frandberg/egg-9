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

struct _22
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
    spvDescriptor<texture2d<float>> m_20 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_36 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_81 [[color(0)]];
};

struct main0_in
{
    float2 m_83 [[user(locn0)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _22& _24 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _20 {spvDescriptorSet0.m_20};
    spvDescriptorArray<sampler> _36 {spvDescriptorSet1.m_36};

    main0_out out = {};
    float4 _185 = _20[_24._m0].sample(_36[_24._m1], in.m_83);
    float3 _186 = _185.xyz;
    bool _161 = _24._m3 != 0u;
    float3 _327;
    if (_161)
    {
        _327 = fast::max(_186 - float3(_24._m6), float3(0.0));
    }
    else
    {
        _327 = _186;
    }
    float _95 = _24._m2.x * (-0.5);
    float _100 = _24._m2.y * (-0.5);
    float4 _220 = _20[_24._m0].sample(_36[_24._m1], (in.m_83 + float2(_95, _100)));
    float3 _221 = _220.xyz;
    float3 _328;
    if (_161)
    {
        _328 = fast::max(_221 - float3(_24._m6), float3(0.0));
    }
    else
    {
        _328 = _221;
    }
    float _109 = _24._m2.x * 0.5;
    float4 _255 = _20[_24._m0].sample(_36[_24._m1], (in.m_83 + float2(_109, _100)));
    float3 _256 = _255.xyz;
    float3 _329;
    if (_161)
    {
        _329 = fast::max(_256 - float3(_24._m6), float3(0.0));
    }
    else
    {
        _329 = _256;
    }
    float _126 = _24._m2.y * 0.5;
    float4 _290 = _20[_24._m0].sample(_36[_24._m1], (in.m_83 + float2(_95, _126)));
    float3 _291 = _290.xyz;
    float3 _330;
    if (_161)
    {
        _330 = fast::max(_291 - float3(_24._m6), float3(0.0));
    }
    else
    {
        _330 = _291;
    }
    float4 _325 = _20[_24._m0].sample(_36[_24._m1], (in.m_83 + float2(_109, _126)));
    float3 _326 = _325.xyz;
    float3 _331;
    if (_161)
    {
        _331 = fast::max(_326 - float3(_24._m6), float3(0.0));
    }
    else
    {
        _331 = _326;
    }
    out.m_81 = float4((((((_327 * 4.0) + _328) + _329) + _330) + _331) * float3(0.125), 1.0);
    return out;
}

