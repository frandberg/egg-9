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

struct _38
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_67 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_77 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _171 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_411 [[color(0)]];
    float4 m_413 [[color(1)]];
};

struct main0_in
{
    float2 m_57 [[user(locn0)]];
    uint m_68 [[user(locn1)]];
    float4 m_351 [[user(locn2)]];
    uint m_28 [[user(locn3)]];
    float m_146 [[user(locn6), flat]];
    float2 m_221 [[user(locn7)]];
    float m_242 [[user(locn8), flat]];
    uint m_266 [[user(locn9)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _38& _40 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _67 {spvDescriptorSet0.m_67};
    spvDescriptorArray<sampler> _77 {spvDescriptorSet1.m_77};

    spvUnsafeArray<float2, 4> _617 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _618 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _471;
    float4 _787;
    do
    {
        _471 = in.m_28;
        if ((_471 & 33554432u) != 0u)
        {
            float4 _786;
            do
            {
                int2 _527 = int2(floor(in.m_57));
                uint _529 = in.m_266;
                float _543 = floor((_67[_529].read(uint2(_527), 0).x * 255.0) + 0.5);
                bool _546 = _543 < in.m_146;
                bool _553;
                if (!_546)
                {
                    _553 = _543 > in.m_242;
                }
                else
                {
                    _553 = _546;
                }
                if (_553)
                {
                    _786 = float4(0.0);
                    break;
                }
                uint _557 = in.m_68;
                float4 _567 = _67[_557].read(uint2(_527), 0);
                float _569 = _567.w;
                float4 _785;
                if (_569 > 0.0)
                {
                    _785 = float4(_567.xyz / float3(_569), _569);
                }
                else
                {
                    _785 = float4(0.0);
                }
                _786 = _785;
                break;
            } while(false);
            _787 = _786;
            break;
        }
        if ((_471 & 1073741824u) != 0u)
        {
            _787 = in.m_351;
            break;
        }
        uint _781;
        if ((_471 & 536870912u) != 0u)
        {
            _781 = _40._m1;
        }
        else
        {
            _781 = _40._m0;
        }
        if ((_471 & 268435456u) != 0u)
        {
            _617 = _171;
            _618 = _171;
            float _784;
            do
            {
                float2 _624 = dfdx(in.m_57);
                float2 _626 = dfdy(in.m_57);
                uint _628 = in.m_68;
                uint _632 = _781;
                float2 _638 = float2(int2(_67[_628].get_width(), _67[_628].get_height()));
                float _647 = fast::max(length(_624 * _638), length(_626 * _638));
                if (_647 <= 1.0)
                {
                    float4 _661 = _67[_628].sample(_77[_632], in.m_57);
                    float _662 = _661.x;
                    float _670 = fast::max(0.5 * length(float2(dfdx(_662), dfdy(_662))), 9.9999997473787516355514526367188e-05);
                    _784 = smoothstep(0.5 - _670, 0.5 + _670, _662);
                    break;
                }
                float2 _679 = _624 * 0.5;
                float2 _681 = _626 * 0.5;
                float _686 = fast::min((0.5 * _647) / in.m_146, 1.0);
                float _783;
                _783 = 0.0;
                for (int _782 = 0; _782 < 4; )
                {
                    _783 += fast::clamp(((_67[_628].sample(_77[_632], (in.m_57 + (((_679 * _617[_782].x) + (_681 * _618[_782].y)) * 0.5)), gradient2d(_679, _681)).x - 0.5) / _686) + 0.5, 0.0, 1.0);
                    _782++;
                    continue;
                }
                _784 = 0.25 * _783;
                break;
            } while(false);
            _787 = float4(in.m_351.xyz, in.m_351.w * _784);
            break;
        }
        uint _501 = in.m_68;
        uint _505 = _781;
        _787 = _67[_501].sample(_77[_505], in.m_57) * in.m_351;
        break;
    } while(false);
    float4 _790;
    if ((_471 & 67108864u) != 0u)
    {
        float _743 = length(in.m_221 * 2.0);
        float _745 = dfdx(_743);
        float _747 = dfdy(_743);
        float _751 = fast::max(0.5 * length(float2(_745, _747)), 9.9999997473787516355514526367188e-05);
        float _758 = 1.0 - smoothstep(1.0 - _751, 1.0 + _751, _743);
        float _788;
        if (in.m_242 > 0.0)
        {
            _788 = _758 * smoothstep(in.m_242 - _751, in.m_242 + _751, _743);
        }
        else
        {
            _788 = _758;
        }
        float4 _779 = _787;
        _779.w = _787.w * _788;
        _790 = _779;
    }
    else
    {
        _790 = _787;
    }
    out.m_411 = _790;
    out.m_413 = float4(float(in.m_266) * 0.0039215688593685626983642578125, 0.0, 0.0, float(_790.w >= 0.0039215688593685626983642578125));
    return out;
}

