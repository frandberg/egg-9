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
    float4 m_475 [[color(1)]];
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

    spvUnsafeArray<float2, 4> _685 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _686 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _539;
    float4 _899;
    do
    {
        _539 = in.m_71;
        if ((_539 & 33554432u) != 0u)
        {
            float4 _898;
            do
            {
                int2 _595 = int2(floor(in.m_97));
                uint _597 = in.m_302;
                float _611 = floor((_107[_597].read(uint2(_595), 0).x * 255.0) + 0.5);
                bool _614 = _611 < in.m_184;
                bool _621;
                if (!_614)
                {
                    _621 = _611 > in.m_278;
                }
                else
                {
                    _621 = _614;
                }
                if (_621)
                {
                    _898 = float4(0.0);
                    break;
                }
                uint _625 = in.m_108;
                float4 _635 = _107[_625].read(uint2(_595), 0);
                float _637 = _635.w;
                float4 _897;
                if (_637 > 0.0)
                {
                    _897 = float4(_635.xyz / float3(_637), _637);
                }
                else
                {
                    _897 = float4(0.0);
                }
                _898 = _897;
                break;
            } while(false);
            _899 = _898;
            break;
        }
        if ((_539 & 1073741824u) != 0u)
        {
            _899 = in.m_387;
            break;
        }
        uint _893;
        if ((_539 & 536870912u) != 0u)
        {
            _893 = _85._m1;
        }
        else
        {
            _893 = _85._m0;
        }
        if ((_539 & 268435456u) != 0u)
        {
            _685 = _208;
            _686 = _208;
            float _896;
            do
            {
                float2 _692 = dfdx(in.m_97);
                float2 _694 = dfdy(in.m_97);
                uint _696 = in.m_108;
                uint _700 = _893;
                float2 _706 = float2(int2(_107[_696].get_width(), _107[_696].get_height()));
                float _715 = fast::max(length(_692 * _706), length(_694 * _706));
                if (_715 <= 1.0)
                {
                    float4 _729 = _107[_696].sample(_117[_700], in.m_97);
                    float _730 = _729.x;
                    float _738 = fast::max(0.5 * length(float2(dfdx(_730), dfdy(_730))), 9.9999997473787516355514526367188e-05);
                    _896 = smoothstep(0.5 - _738, 0.5 + _738, _730);
                    break;
                }
                float2 _747 = _692 * 0.5;
                float2 _749 = _694 * 0.5;
                float _754 = fast::min((0.5 * _715) / in.m_184, 1.0);
                float _895;
                _895 = 0.0;
                for (int _894 = 0; _894 < 4; )
                {
                    _895 += fast::clamp(((_107[_696].sample(_117[_700], (in.m_97 + (((_747 * _685[_894].x) + (_749 * _686[_894].y)) * 0.5)), gradient2d(_747, _749)).x - 0.5) / _754) + 0.5, 0.0, 1.0);
                    _894++;
                    continue;
                }
                _896 = 0.25 * _895;
                break;
            } while(false);
            _899 = float4(in.m_387.xyz, in.m_387.w * _896);
            break;
        }
        uint _569 = in.m_108;
        uint _573 = _893;
        _899 = _107[_569].sample(_117[_573], in.m_97) * in.m_387;
        break;
    } while(false);
    float4 _902;
    if ((_539 & 67108864u) != 0u)
    {
        float _811 = length(in.m_257 * 2.0);
        float _813 = dfdx(_811);
        float _815 = dfdy(_811);
        float _819 = fast::max(0.5 * length(float2(_813, _815)), 9.9999997473787516355514526367188e-05);
        float _826 = 1.0 - smoothstep(1.0 - _819, 1.0 + _819, _811);
        float _900;
        if (in.m_278 > 0.0)
        {
            _900 = _826 * smoothstep(in.m_278 - _819, in.m_278 + _819, _811);
        }
        else
        {
            _900 = _826;
        }
        float4 _885 = _899;
        _885.w = _899.w * _900;
        _902 = _885;
    }
    else
    {
        _902 = _899;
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
    float _903;
    do
    {
        if ((_457._m8 & 1u) == 0u)
        {
            _903 = _457._m1;
            break;
        }
        _903 = mix(1.0, _457._m1, fast::clamp(length(gl_FragCoord.xy - _457._m0) / _457._m2, 0.0, 1.0));
        break;
    } while(false);
    float3 _464 = _902.xyz * _903;
    float4 _887 = _902;
    _887.x = _464.x;
    _887.y = _464.y;
    _887.z = _464.z;
    out.m_473 = _887;
    out.m_475 = float4(float(in.m_302 & 255u) * 0.0039215688593685626983642578125, 0.0, 0.0, float(_902.w >= 0.0039215688593685626983642578125));
    return out;
}

