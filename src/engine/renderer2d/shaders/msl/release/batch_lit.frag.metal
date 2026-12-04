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

struct _41
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_80 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_89 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _247 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_402 [[color(0)]];
    float4 m_404 [[color(1)]];
    float4 m_413 [[color(2)]];
};

struct main0_in
{
    float2 m_99 [[user(locn0)]];
    uint m_155 [[user(locn1)]];
    float4 m_340 [[user(locn2)]];
    uint m_31 [[user(locn3)]];
    uint m_56 [[user(locn4)]];
    float4 m_126 [[user(locn5), flat]];
    float m_223 [[user(locn6), flat]];
    float2 m_295 [[user(locn7)]];
    float m_316 [[user(locn8), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _41& _43 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _80 {spvDescriptorSet0.m_80};
    spvDescriptorArray<sampler> _89 {spvDescriptorSet1.m_89};

    spvUnsafeArray<float2, 4> _528 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _529 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _461;
    float4 _781;
    do
    {
        _461 = in.m_31;
        if ((_461 & 1073741824u) != 0u)
        {
            _781 = in.m_340;
            break;
        }
        uint _777;
        if ((_461 & 536870912u) != 0u)
        {
            _777 = _43._m1;
        }
        else
        {
            _777 = _43._m0;
        }
        if ((_461 & 268435456u) != 0u)
        {
            _528 = _247;
            _529 = _247;
            float _780;
            do
            {
                float2 _535 = dfdx(in.m_99);
                float2 _537 = dfdy(in.m_99);
                uint _539 = in.m_155;
                uint _543 = _777;
                float2 _549 = float2(int2(_80[_539].get_width(), _80[_539].get_height()));
                float _558 = fast::max(length(_535 * _549), length(_537 * _549));
                if (_558 <= 1.0)
                {
                    float4 _572 = _80[_539].sample(_89[_543], in.m_99);
                    float _573 = _572.x;
                    float _581 = fast::max(0.5 * length(float2(dfdx(_573), dfdy(_573))), 9.9999997473787516355514526367188e-05);
                    _780 = smoothstep(0.5 - _581, 0.5 + _581, _573);
                    break;
                }
                float2 _590 = _535 * 0.5;
                float2 _592 = _537 * 0.5;
                float _597 = fast::min((0.5 * _558) / in.m_223, 1.0);
                float _779;
                _779 = 0.0;
                for (int _778 = 0; _778 < 4; )
                {
                    _779 += fast::clamp(((_80[_539].sample(_89[_543], (in.m_99 + (((_590 * _528[_778].x) + (_592 * _529[_778].y)) * 0.5)), gradient2d(_590, _592)).x - 0.5) / _597) + 0.5, 0.0, 1.0);
                    _778++;
                    continue;
                }
                _780 = 0.25 * _779;
                break;
            } while(false);
            _781 = float4(in.m_340.xyz, in.m_340.w * _780);
            break;
        }
        uint _485 = in.m_155;
        uint _489 = _777;
        _781 = _80[_485].sample(_89[_489], in.m_99) * in.m_340;
        break;
    } while(false);
    float4 _784;
    if ((_461 & 67108864u) != 0u)
    {
        float _654 = length(in.m_295 * 2.0);
        float _656 = dfdx(_654);
        float _658 = dfdy(_654);
        float _662 = fast::max(0.5 * length(float2(_656, _658)), 9.9999997473787516355514526367188e-05);
        float _669 = 1.0 - smoothstep(1.0 - _662, 1.0 + _662, _654);
        float _782;
        if (in.m_316 > 0.0)
        {
            _782 = _669 * smoothstep(in.m_316 - _662, in.m_316 + _662, _654);
        }
        else
        {
            _782 = _669;
        }
        float4 _770 = _781;
        _770.w = _781.w * _782;
        _784 = _770;
    }
    else
    {
        _784 = _781;
    }
    out.m_402 = _784;
    out.m_404 = float4(float((_461 & 134217728u) != 0u), 0.0, 0.0, _784.w);
    float4 _787;
    do
    {
        bool _694 = in.m_56 == 4294967295u;
        bool _701;
        if (!_694)
        {
            _701 = (_461 & 1342177280u) != 0u;
        }
        else
        {
            _701 = _694;
        }
        if (_701)
        {
            _787 = float4(0.5, 0.5, 0.0, _784.w);
            break;
        }
        uint _707 = in.m_56;
        uint _785;
        if ((_461 & 536870912u) != 0u)
        {
            _785 = _43._m1;
        }
        else
        {
            _785 = _43._m0;
        }
        uint _711 = _785;
        float4 _716 = _80[_707].sample(_89[_711], in.m_99);
        float2 _721 = (_716.xy * 2.0) - float2(1.0);
        float2 _786;
        if ((_461 & 2147483648u) != 0u)
        {
            _786 = float2(-_721.y, _721.x);
        }
        else
        {
            _786 = _721;
        }
        _787 = float4((((in.m_126.xy * _786.x) + (in.m_126.zw * _786.y)) * 0.5) + float2(0.5), 1.0, _784.w);
        break;
    } while(false);
    out.m_413 = _787;
    return out;
}

