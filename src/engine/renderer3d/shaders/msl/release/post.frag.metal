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

struct _100
{
    uint _m0;
    uint _m1;
    uint _m2;
    float _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    float _m7;
};

constant float4 _298 = {};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_99 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_114 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_198 [[color(0)]];
};

struct main0_in
{
    float2 m_125 [[user(locn0)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _100& _102 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _99 {spvDescriptorSet0.m_99};
    spvDescriptorArray<sampler> _114 {spvDescriptorSet1.m_114};

    main0_out out = {};
    float4 _127 = _99[_102._m1].sample(_114[_102._m2], in.m_125);
    float4 _289;
    if (_102._m5 != 0u)
    {
        float3 _155 = _127.xyz + (_99[_102._m6].sample(_114[_102._m2], in.m_125).xyz * _102._m7);
        float4 _272;
        _272.x = _155.x;
        _272.y = _155.y;
        _272.z = _155.z;
        _289 = _272;
    }
    else
    {
        _289 = _127;
    }
    float3 _168 = _289.xyz * _102._m3;
    float3 _290;
    do
    {
        if (_102._m4 == 1u)
        {
            _290 = _168 / (float3(1.0) + _168);
            break;
        }
        if (_102._m4 == 2u)
        {
            _290 = fast::clamp((_168 * ((_168 * 2.5099999904632568359375) + float3(0.02999999932944774627685546875))) / ((_168 * ((_168 * 2.4300000667572021484375) + float3(0.589999973773956298828125))) + float3(0.14000000059604644775390625)), float3(0.0), float3(1.0));
            break;
        }
        _290 = _168;
        break;
    } while(false);
    float4 _278;
    _278.x = _290.x;
    _278.y = _290.y;
    _278.z = _290.z;
    float4 _292;
    if (_102._m0 != 0u)
    {
        float3 _270 = mix(_278.xyz * 12.9200000762939453125, (powr(fast::max(_278.xyz, float3(0.0)), float3(0.4166666567325592041015625)) * 1.05499994754791259765625) - float3(0.054999999701976776123046875), step(float3(0.003130800090730190277099609375), _278.xyz));
        float4 _284;
        _284.x = _270.x;
        _284.y = _270.y;
        _284.z = _270.z;
        _292 = _284;
    }
    else
    {
        _292 = _278;
    }
    out.m_198 = float4(_292.xyz, 1.0);
    return out;
}

