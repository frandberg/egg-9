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

struct _83;
struct _81;

struct _9
{
    float2 _m0;
    float _m1;
    float _m2;
    float2 _m3;
    float _m4;
    float _m5;
    float _m6;
    float _m7;
    uint _m8;
    uint _m9;
};

struct _80
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
    device _83* _m3;
};

struct _81
{
    float2 _m0;
    float _m1;
    float _m2;
    float2 _m3;
    float _m4;
    float _m5;
    float _m6;
    float _m7;
    uint _m8;
    uint _m9;
};

struct _83
{
    _81 _m0[1];
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_107 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_117 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _208 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_473 [[color(0)]];
    float4 m_495 [[color(1)]];
    float4 m_503 [[color(2)]];
};

struct main0_in
{
    float2 m_97 [[user(locn0)]];
    uint m_108 [[user(locn1)]];
    float4 m_387 [[user(locn2)]];
    uint m_71 [[user(locn3)]];
    float m_184 [[user(locn6), flat]];
    float2 m_257 [[user(locn7)]];
    float m_278 [[user(locn8), flat]];
    uint m_302 [[user(locn9)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _80& _85 [[buffer(2)]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _107 {spvDescriptorSet0.m_107};
    spvDescriptorArray<sampler> _117 {spvDescriptorSet1.m_117};

    spvUnsafeArray<float2, 4> _711 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _712 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _565;
    float4 _927;
    do
    {
        _565 = in.m_71;
        if ((_565 & 33554432u) != 0u)
        {
            float4 _926;
            do
            {
                int2 _621 = int2(floor(in.m_97));
                uint _623 = in.m_302;
                float _637 = floor((_107[_623].read(uint2(_621), 0).x * 255.0) + 0.5);
                bool _640 = _637 < in.m_184;
                bool _647;
                if (!_640)
                {
                    _647 = _637 > in.m_278;
                }
                else
                {
                    _647 = _640;
                }
                if (_647)
                {
                    _926 = float4(0.0);
                    break;
                }
                uint _651 = in.m_108;
                float4 _661 = _107[_651].read(uint2(_621), 0);
                float _663 = _661.w;
                float4 _925;
                if (_663 > 0.0)
                {
                    _925 = float4(_661.xyz / float3(_663), _663);
                }
                else
                {
                    _925 = float4(0.0);
                }
                _926 = _925;
                break;
            } while(false);
            _927 = _926;
            break;
        }
        if ((_565 & 1073741824u) != 0u)
        {
            _927 = in.m_387;
            break;
        }
        uint _921;
        if ((_565 & 536870912u) != 0u)
        {
            _921 = _85._m1;
        }
        else
        {
            _921 = _85._m0;
        }
        if ((_565 & 268435456u) != 0u)
        {
            _711 = _208;
            _712 = _208;
            float _924;
            do
            {
                float2 _718 = dfdx(in.m_97);
                float2 _720 = dfdy(in.m_97);
                uint _722 = in.m_108;
                uint _726 = _921;
                float2 _732 = float2(int2(_107[_722].get_width(), _107[_722].get_height()));
                float _741 = fast::max(length(_718 * _732), length(_720 * _732));
                if (_741 <= 1.0)
                {
                    float4 _755 = _107[_722].sample(_117[_726], in.m_97);
                    float _756 = _755.x;
                    float _764 = fast::max(0.5 * length(float2(dfdx(_756), dfdy(_756))), 9.9999997473787516355514526367188e-05);
                    _924 = smoothstep(0.5 - _764, 0.5 + _764, _756);
                    break;
                }
                float2 _773 = _718 * 0.5;
                float2 _775 = _720 * 0.5;
                float _780 = fast::min((0.5 * _741) / in.m_184, 1.0);
                float _923;
                _923 = 0.0;
                for (int _922 = 0; _922 < 4; )
                {
                    _923 += fast::clamp(((_107[_722].sample(_117[_726], (in.m_97 + (((_773 * _711[_922].x) + (_775 * _712[_922].y)) * 0.5)), gradient2d(_773, _775)).x - 0.5) / _780) + 0.5, 0.0, 1.0);
                    _922++;
                    continue;
                }
                _924 = 0.25 * _923;
                break;
            } while(false);
            _927 = float4(in.m_387.xyz, in.m_387.w * _924);
            break;
        }
        uint _595 = in.m_108;
        uint _599 = _921;
        _927 = _107[_595].sample(_117[_599], in.m_97) * in.m_387;
        break;
    } while(false);
    float4 _930;
    if ((_565 & 67108864u) != 0u)
    {
        float _837 = length(in.m_257 * 2.0);
        float _839 = dfdx(_837);
        float _841 = dfdy(_837);
        float _845 = fast::max(0.5 * length(float2(_839, _841)), 9.9999997473787516355514526367188e-05);
        float _852 = 1.0 - smoothstep(1.0 - _845, 1.0 + _845, _837);
        float _928;
        if (in.m_278 > 0.0)
        {
            _928 = _852 * smoothstep(in.m_278 - _845, in.m_278 + _845, _837);
        }
        else
        {
            _928 = _852;
        }
        float4 _911 = _927;
        _911.w = _927.w * _928;
        _930 = _911;
    }
    else
    {
        _930 = _927;
    }
    uint _451 = in.m_302 >> uint(8);
    _9 _457;
    _457._m0 = _85._m3->_m0[_451]._m0;
    _457._m1 = _85._m3->_m0[_451]._m1;
    _457._m2 = _85._m3->_m0[_451]._m2;
    _457._m3 = _85._m3->_m0[_451]._m3;
    _457._m4 = _85._m3->_m0[_451]._m4;
    _457._m5 = _85._m3->_m0[_451]._m5;
    _457._m6 = _85._m3->_m0[_451]._m6;
    _457._m7 = _85._m3->_m0[_451]._m7;
    _457._m8 = _85._m3->_m0[_451]._m8;
    _457._m9 = _85._m3->_m0[_451]._m9;
    float _931;
    do
    {
        if ((_457._m8 & 1u) == 0u)
        {
            _931 = _457._m1;
            break;
        }
        _931 = mix(1.0, _457._m1, fast::clamp(length(gl_FragCoord.xy - _457._m0) / _457._m2, 0.0, 1.0));
        break;
    } while(false);
    float3 _464 = _930.xyz * _931;
    float4 _913 = _930;
    _913.x = _464.x;
    _913.y = _464.y;
    _913.z = _464.z;
    out.m_473 = _913;
    float _480 = float(in.m_302 & 255u) * 0.0039215688593685626983642578125;
    float _933;
    if (in.m_387.w > 0.0)
    {
        _933 = _930.w / in.m_387.w;
    }
    else
    {
        _933 = 0.0;
    }
    out.m_495 = float4(_480, 0.0, 0.0, float(_930.w >= 0.0039215688593685626983642578125));
    out.m_503 = float4(_480, 0.0, 0.0, float((_930.w > 0.0) && (_933 >= 0.5)));
    return out;
}

