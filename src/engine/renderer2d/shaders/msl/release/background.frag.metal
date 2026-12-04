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

struct _21
{
    float2 _m0;
    float2 _m1;
    float2 _m2;
    float2 _m3;
    float2 _m4;
    float2 _m5;
    float4 _m6;
    uint _m7;
    uint _m8;
    uint _m9;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_77 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_88 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_123 [[color(0)]];
};

struct main0_in
{
    float2 m_11 [[user(locn0)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _21& _23 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _77 {spvDescriptorSet0.m_77};
    spvDescriptorArray<sampler> _88 {spvDescriptorSet1.m_88};

    main0_out out = {};
    float2 _17 = (in.m_11 * 2.0) - float2(1.0);
    float2 _64 = ((((_23._m2 + (_23._m0 * _17.x)) + (_23._m1 * _17.y)) - (_23._m2 * (float2(1.0) - _23._m5))) - _23._m3) / _23._m4;
    float _69 = _64.y;
    float4 _98 = _77[_23._m7].sample(_88[_23._m9], float2(_64.x, 1.0 - _69));
    bool _104 = (_23._m8 & 1u) == 0u;
    bool _118;
    if (_104)
    {
        bool _110 = _69 < 0.0;
        bool _117;
        if (!_110)
        {
            _117 = _69 >= 1.0;
        }
        else
        {
            _117 = _110;
        }
        _118 = _117;
    }
    else
    {
        _118 = _104;
    }
    if (_118)
    {
        discard_fragment();
    }
    out.m_123 = _98 * _23._m6;
    return out;
}

