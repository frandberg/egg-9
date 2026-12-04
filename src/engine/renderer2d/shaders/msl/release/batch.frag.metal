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

struct _64
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_126 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_136 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _228 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_382 [[color(0)]];
};

struct main0_in
{
    float2 m_116 [[user(locn0)]];
    uint m_127 [[user(locn1)]];
    float4 m_323 [[user(locn2)]];
    uint m_94 [[user(locn3)]];
    float m_204 [[user(locn6), flat]];
    float2 m_277 [[user(locn7)]];
    float m_298 [[user(locn8), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _64& _66 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _126 {spvDescriptorSet0.m_126};
    spvDescriptorArray<sampler> _136 {spvDescriptorSet1.m_136};

    spvUnsafeArray<float2, 4> _495 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _496 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _428;
    float4 _702;
    do
    {
        _428 = in.m_94;
        if ((_428 & 1073741824u) != 0u)
        {
            _702 = in.m_323;
            break;
        }
        uint _698;
        if ((_428 & 536870912u) != 0u)
        {
            _698 = _66._m1;
        }
        else
        {
            _698 = _66._m0;
        }
        if ((_428 & 268435456u) != 0u)
        {
            _495 = _228;
            _496 = _228;
            float _701;
            do
            {
                float2 _502 = dfdx(in.m_116);
                float2 _504 = dfdy(in.m_116);
                uint _506 = in.m_127;
                uint _510 = _698;
                float2 _516 = float2(int2(_126[_506].get_width(), _126[_506].get_height()));
                float _525 = fast::max(length(_502 * _516), length(_504 * _516));
                if (_525 <= 1.0)
                {
                    float4 _539 = _126[_506].sample(_136[_510], in.m_116);
                    float _540 = _539.x;
                    float _548 = fast::max(0.5 * length(float2(dfdx(_540), dfdy(_540))), 9.9999997473787516355514526367188e-05);
                    _701 = smoothstep(0.5 - _548, 0.5 + _548, _540);
                    break;
                }
                float2 _557 = _502 * 0.5;
                float2 _559 = _504 * 0.5;
                float _564 = fast::min((0.5 * _525) / in.m_204, 1.0);
                float _700;
                _700 = 0.0;
                for (int _699 = 0; _699 < 4; )
                {
                    _700 += fast::clamp(((_126[_506].sample(_136[_510], (in.m_116 + (((_557 * _495[_699].x) + (_559 * _496[_699].y)) * 0.5)), gradient2d(_557, _559)).x - 0.5) / _564) + 0.5, 0.0, 1.0);
                    _699++;
                    continue;
                }
                _701 = 0.25 * _700;
                break;
            } while(false);
            _702 = float4(in.m_323.xyz, in.m_323.w * _701);
            break;
        }
        uint _452 = in.m_127;
        uint _456 = _698;
        _702 = _126[_452].sample(_136[_456], in.m_116) * in.m_323;
        break;
    } while(false);
    float4 _705;
    if ((_428 & 67108864u) != 0u)
    {
        float _621 = length(in.m_277 * 2.0);
        float _623 = dfdx(_621);
        float _625 = dfdy(_621);
        float _629 = fast::max(0.5 * length(float2(_623, _625)), 9.9999997473787516355514526367188e-05);
        float _636 = 1.0 - smoothstep(1.0 - _629, 1.0 + _629, _621);
        float _703;
        if (in.m_298 > 0.0)
        {
            _703 = _636 * smoothstep(in.m_298 - _629, in.m_298 + _629, _621);
        }
        else
        {
            _703 = _636;
        }
        float4 _691 = _702;
        _691.w = _702.w * _703;
        _705 = _691;
    }
    else
    {
        _705 = _702;
    }
    float4 _706;
    if (_66._m2 != 0u)
    {
        float3 _688 = mix(_705.xyz * 12.9200000762939453125, (powr(fast::max(_705.xyz, float3(0.0)), float3(0.4166666567325592041015625)) * 1.05499994754791259765625) - float3(0.054999999701976776123046875), step(float3(0.003130800090730190277099609375), _705.xyz));
        float4 _693 = _705;
        _693.x = _688.x;
        _693.y = _688.y;
        _693.z = _688.z;
        _706 = _693;
    }
    else
    {
        _706 = _705;
    }
    out.m_382 = _706;
    return out;
}

