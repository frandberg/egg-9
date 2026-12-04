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

struct _165
{
    uint _m0;
    uint _m1;
    uint _m2;
    float _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
    uint _m9;
    float _m10;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_123 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_131 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_282 [[color(0)]];
};

struct main0_in
{
    float2 m_182 [[user(locn0)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _165& _167 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _123 {spvDescriptorSet0.m_123};
    spvDescriptorArray<sampler> _131 {spvDescriptorSet1.m_131};

    main0_out out = {};
    float4 _184 = _123[_167._m1].sample(_131[_167._m2], in.m_182);
    float4 _413;
    if (_167._m5 != 0u)
    {
        float3 _330 = _184.xyz * mix(_123[_167._m6].sample(_131[_167._m2], in.m_182).xyz, float3(1.0), float3(_123[_167._m7].sample(_131[_167._m2], in.m_182).x));
        float4 _390 = _184;
        _390.x = _330.x;
        _390.y = _330.y;
        _390.z = _330.z;
        _413 = _390;
    }
    else
    {
        _413 = _184;
    }
    float4 _414;
    if (_167._m8 != 0u)
    {
        float3 _240 = _413.xyz + (_123[_167._m9].sample(_131[_167._m2], in.m_182).xyz * _167._m10);
        float4 _396 = _413;
        _396.x = _240.x;
        _396.y = _240.y;
        _396.z = _240.z;
        _414 = _396;
    }
    else
    {
        _414 = _413;
    }
    float3 _252 = _414.xyz * _167._m3;
    float3 _415;
    do
    {
        if (_167._m4 == 1u)
        {
            _415 = _252 / (float3(1.0) + _252);
            break;
        }
        if (_167._m4 == 2u)
        {
            _415 = fast::clamp((_252 * ((_252 * 2.5099999904632568359375) + float3(0.02999999932944774627685546875))) / ((_252 * ((_252 * 2.4300000667572021484375) + float3(0.589999973773956298828125))) + float3(0.14000000059604644775390625)), float3(0.0), float3(1.0));
            break;
        }
        _415 = _252;
        break;
    } while(false);
    float4 _402 = _414;
    _402.x = _415.x;
    _402.y = _415.y;
    _402.z = _415.z;
    float4 _417;
    if (_167._m0 != 0u)
    {
        float3 _388 = mix(_402.xyz * 12.9200000762939453125, (powr(fast::max(_402.xyz, float3(0.0)), float3(0.4166666567325592041015625)) * 1.05499994754791259765625) - float3(0.054999999701976776123046875), step(float3(0.003130800090730190277099609375), _402.xyz));
        float4 _408 = _402;
        _408.x = _388.x;
        _408.y = _388.y;
        _408.z = _388.z;
        _417 = _408;
    }
    else
    {
        _417 = _402;
    }
    out.m_282 = _417;
    return out;
}

