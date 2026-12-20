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

struct _66
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_128 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_138 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _230 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_465 [[color(0)]];
};

struct main0_in
{
    float2 m_118 [[user(locn0)]];
    uint m_129 [[user(locn1)]];
    float4 m_407 [[user(locn2)]];
    uint m_96 [[user(locn3)]];
    float m_206 [[user(locn6), flat]];
    float2 m_279 [[user(locn7)]];
    float m_300 [[user(locn8), flat]];
    uint m_324 [[user(locn9)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _66& _68 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _128 {spvDescriptorSet0.m_128};
    spvDescriptorArray<sampler> _138 {spvDescriptorSet1.m_138};

    spvUnsafeArray<float2, 4> _662 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _663 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _516;
    float4 _874;
    do
    {
        _516 = in.m_96;
        if ((_516 & 33554432u) != 0u)
        {
            float4 _873;
            do
            {
                int2 _572 = int2(floor(in.m_118));
                uint _574 = in.m_324;
                float _588 = floor((_128[_574].read(uint2(_572), 0).x * 255.0) + 0.5);
                bool _591 = _588 < in.m_206;
                bool _598;
                if (!_591)
                {
                    _598 = _588 > in.m_300;
                }
                else
                {
                    _598 = _591;
                }
                if (_598)
                {
                    _873 = float4(0.0);
                    break;
                }
                uint _602 = in.m_129;
                float4 _612 = _128[_602].read(uint2(_572), 0);
                float _614 = _612.w;
                float4 _872;
                if (_614 > 0.0)
                {
                    _872 = float4(_612.xyz / float3(_614), _614);
                }
                else
                {
                    _872 = float4(0.0);
                }
                _873 = _872;
                break;
            } while(false);
            _874 = _873;
            break;
        }
        if ((_516 & 1073741824u) != 0u)
        {
            _874 = in.m_407;
            break;
        }
        uint _868;
        if ((_516 & 536870912u) != 0u)
        {
            _868 = _68._m1;
        }
        else
        {
            _868 = _68._m0;
        }
        if ((_516 & 268435456u) != 0u)
        {
            _662 = _230;
            _663 = _230;
            float _871;
            do
            {
                float2 _669 = dfdx(in.m_118);
                float2 _671 = dfdy(in.m_118);
                uint _673 = in.m_129;
                uint _677 = _868;
                float2 _683 = float2(int2(_128[_673].get_width(), _128[_673].get_height()));
                float _692 = fast::max(length(_669 * _683), length(_671 * _683));
                if (_692 <= 1.0)
                {
                    float4 _706 = _128[_673].sample(_138[_677], in.m_118);
                    float _707 = _706.x;
                    float _715 = fast::max(0.5 * length(float2(dfdx(_707), dfdy(_707))), 9.9999997473787516355514526367188e-05);
                    _871 = smoothstep(0.5 - _715, 0.5 + _715, _707);
                    break;
                }
                float2 _724 = _669 * 0.5;
                float2 _726 = _671 * 0.5;
                float _731 = fast::min((0.5 * _692) / in.m_206, 1.0);
                float _870;
                _870 = 0.0;
                for (int _869 = 0; _869 < 4; )
                {
                    _870 += fast::clamp(((_128[_673].sample(_138[_677], (in.m_118 + (((_724 * _662[_869].x) + (_726 * _663[_869].y)) * 0.5)), gradient2d(_724, _726)).x - 0.5) / _731) + 0.5, 0.0, 1.0);
                    _869++;
                    continue;
                }
                _871 = 0.25 * _870;
                break;
            } while(false);
            _874 = float4(in.m_407.xyz, in.m_407.w * _871);
            break;
        }
        uint _546 = in.m_129;
        uint _550 = _868;
        _874 = _128[_546].sample(_138[_550], in.m_118) * in.m_407;
        break;
    } while(false);
    float4 _877;
    if ((_516 & 67108864u) != 0u)
    {
        float _788 = length(in.m_279 * 2.0);
        float _790 = dfdx(_788);
        float _792 = dfdy(_788);
        float _796 = fast::max(0.5 * length(float2(_790, _792)), 9.9999997473787516355514526367188e-05);
        float _803 = 1.0 - smoothstep(1.0 - _796, 1.0 + _796, _788);
        float _875;
        if (in.m_300 > 0.0)
        {
            _875 = _803 * smoothstep(in.m_300 - _796, in.m_300 + _796, _788);
        }
        else
        {
            _875 = _803;
        }
        float4 _861 = _874;
        _861.w = _874.w * _875;
        _877 = _861;
    }
    else
    {
        _877 = _874;
    }
    float4 _878;
    if (_68._m2 != 0u)
    {
        float3 _855 = mix(_877.xyz * 12.9200000762939453125, (powr(fast::max(_877.xyz, float3(0.0)), float3(0.4166666567325592041015625)) * 1.05499994754791259765625) - float3(0.054999999701976776123046875), step(float3(0.003130800090730190277099609375), _877.xyz));
        float4 _863 = _877;
        _863.x = _855.x;
        _863.y = _855.y;
        _863.z = _855.z;
        _878 = _863;
    }
    else
    {
        _878 = _877;
    }
    out.m_465 = _878;
    return out;
}

