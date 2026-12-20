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

struct _43
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_82 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_91 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _249 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_485 [[color(0)]];
    float4 m_487 [[color(1)]];
    float4 m_496 [[color(2)]];
};

struct main0_in
{
    float2 m_101 [[user(locn0)]];
    uint m_157 [[user(locn1)]];
    float4 m_425 [[user(locn2)]];
    uint m_33 [[user(locn3)]];
    uint m_58 [[user(locn4)]];
    float4 m_128 [[user(locn5), flat]];
    float m_225 [[user(locn6), flat]];
    float2 m_297 [[user(locn7)]];
    float m_318 [[user(locn8), flat]];
    uint m_342 [[user(locn9)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _43& _45 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _82 {spvDescriptorSet0.m_82};
    spvDescriptorArray<sampler> _91 {spvDescriptorSet1.m_91};

    spvUnsafeArray<float2, 4> _695 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _696 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _549;
    float4 _953;
    do
    {
        _549 = in.m_33;
        if ((_549 & 33554432u) != 0u)
        {
            float4 _952;
            do
            {
                int2 _605 = int2(floor(in.m_101));
                uint _607 = in.m_342;
                float _621 = floor((_82[_607].read(uint2(_605), 0).x * 255.0) + 0.5);
                bool _624 = _621 < in.m_225;
                bool _631;
                if (!_624)
                {
                    _631 = _621 > in.m_318;
                }
                else
                {
                    _631 = _624;
                }
                if (_631)
                {
                    _952 = float4(0.0);
                    break;
                }
                uint _635 = in.m_157;
                float4 _645 = _82[_635].read(uint2(_605), 0);
                float _647 = _645.w;
                float4 _951;
                if (_647 > 0.0)
                {
                    _951 = float4(_645.xyz / float3(_647), _647);
                }
                else
                {
                    _951 = float4(0.0);
                }
                _952 = _951;
                break;
            } while(false);
            _953 = _952;
            break;
        }
        if ((_549 & 1073741824u) != 0u)
        {
            _953 = in.m_425;
            break;
        }
        uint _947;
        if ((_549 & 536870912u) != 0u)
        {
            _947 = _45._m1;
        }
        else
        {
            _947 = _45._m0;
        }
        if ((_549 & 268435456u) != 0u)
        {
            _695 = _249;
            _696 = _249;
            float _950;
            do
            {
                float2 _702 = dfdx(in.m_101);
                float2 _704 = dfdy(in.m_101);
                uint _706 = in.m_157;
                uint _710 = _947;
                float2 _716 = float2(int2(_82[_706].get_width(), _82[_706].get_height()));
                float _725 = fast::max(length(_702 * _716), length(_704 * _716));
                if (_725 <= 1.0)
                {
                    float4 _739 = _82[_706].sample(_91[_710], in.m_101);
                    float _740 = _739.x;
                    float _748 = fast::max(0.5 * length(float2(dfdx(_740), dfdy(_740))), 9.9999997473787516355514526367188e-05);
                    _950 = smoothstep(0.5 - _748, 0.5 + _748, _740);
                    break;
                }
                float2 _757 = _702 * 0.5;
                float2 _759 = _704 * 0.5;
                float _764 = fast::min((0.5 * _725) / in.m_225, 1.0);
                float _949;
                _949 = 0.0;
                for (int _948 = 0; _948 < 4; )
                {
                    _949 += fast::clamp(((_82[_706].sample(_91[_710], (in.m_101 + (((_757 * _695[_948].x) + (_759 * _696[_948].y)) * 0.5)), gradient2d(_757, _759)).x - 0.5) / _764) + 0.5, 0.0, 1.0);
                    _948++;
                    continue;
                }
                _950 = 0.25 * _949;
                break;
            } while(false);
            _953 = float4(in.m_425.xyz, in.m_425.w * _950);
            break;
        }
        uint _579 = in.m_157;
        uint _583 = _947;
        _953 = _82[_579].sample(_91[_583], in.m_101) * in.m_425;
        break;
    } while(false);
    float4 _956;
    if ((_549 & 67108864u) != 0u)
    {
        float _821 = length(in.m_297 * 2.0);
        float _823 = dfdx(_821);
        float _825 = dfdy(_821);
        float _829 = fast::max(0.5 * length(float2(_823, _825)), 9.9999997473787516355514526367188e-05);
        float _836 = 1.0 - smoothstep(1.0 - _829, 1.0 + _829, _821);
        float _954;
        if (in.m_318 > 0.0)
        {
            _954 = _836 * smoothstep(in.m_318 - _829, in.m_318 + _829, _821);
        }
        else
        {
            _954 = _836;
        }
        float4 _940 = _953;
        _940.w = _953.w * _954;
        _956 = _940;
    }
    else
    {
        _956 = _953;
    }
    out.m_485 = _956;
    out.m_487 = float4(float((_549 & 134217728u) != 0u), 0.0, 0.0, _956.w);
    float4 _959;
    do
    {
        bool _861 = in.m_58 == 4294967295u;
        bool _868;
        if (!_861)
        {
            _868 = (_549 & 1342177280u) != 0u;
        }
        else
        {
            _868 = _861;
        }
        if (_868)
        {
            _959 = float4(0.5, 0.5, 0.0, _956.w);
            break;
        }
        uint _874 = in.m_58;
        uint _957;
        if ((_549 & 536870912u) != 0u)
        {
            _957 = _45._m1;
        }
        else
        {
            _957 = _45._m0;
        }
        uint _878 = _957;
        float4 _883 = _82[_874].sample(_91[_878], in.m_101);
        float2 _888 = (_883.xy * 2.0) - float2(1.0);
        float2 _958;
        if ((_549 & 2147483648u) != 0u)
        {
            _958 = float2(-_888.y, _888.x);
        }
        else
        {
            _958 = _888;
        }
        _959 = float4((((in.m_128.xy * _958.x) + (in.m_128.zw * _958.y)) * 0.5) + float2(0.5), 1.0, _956.w);
        break;
    } while(false);
    out.m_496 = _959;
    return out;
}

