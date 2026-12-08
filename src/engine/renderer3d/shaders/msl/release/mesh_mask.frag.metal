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

struct _54;
struct _57;
struct _59;
struct _1195;
struct _1199;
struct _1201;
struct _1197;
struct _1200;
struct _52;

struct _51
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _54* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _57* _m12;
    device _59* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
    uint _m19;
};

struct _52
{
    float4 _m0;
    float4 _m1;
};

struct _54
{
    _52 _m0[1];
};

struct _57
{
    uint2 _m0[1];
};

struct _59
{
    uint _m0[1];
};

struct _121
{
    float4x4 _m0;
    spvUnsafeArray<float4, 3> _m1;
    float4 _m2;
    float4 _m3;
    float4 _m4;
    uint4 _m5;
    uint4 _m6;
    uint4 _m7;
    uint4 _m8;
    uint4 _m9;
    float4 _m10;
};

struct _1192
{
    float4x4 _m0;
    device _1195* _m1;
    device _1199* _m2;
    device _1201* _m3;
};

struct _1193
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _1195
{
    _1193 _m0[1];
};

struct _1197
{
    float4x4 _m0;
    float4 _m1[3];
    float4 _m2;
    float4 _m3;
    float4 _m4;
    uint4 _m5;
    uint4 _m6;
    uint4 _m7;
    uint4 _m8;
    uint4 _m9;
    float4 _m10;
};

struct _1199
{
    _1197 _m0[1];
};

struct _1200
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _54* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _57* _m12;
    device _59* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
    uint _m19;
};

struct _1201
{
    _1200 _m0;
};

struct _1553
{
    float4 _m0;
    float4 _m1;
};

constant float3x3 _3654 = {};
constant float3 _3658 = {};
constant float _3662 = {};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_151 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_160 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_1365 [[color(0)]];
};

struct main0_in
{
    float3 m_543 [[user(locn0)]];
    float3 m_927 [[user(locn1)]];
    float4 m_938 [[user(locn2)]];
    float2 m_169 [[user(locn3)]];
    uint m_1207 [[user(locn4)]];
    float3 m_1025 [[user(locn5)]];
    uint2 m_500 [[user(locn6)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _1192& _1203 [[buffer(2)]], bool gl_FrontFacing [[front_facing]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _151 {spvDescriptorSet0.m_151};
    spvDescriptorArray<sampler> _160 {spvDescriptorSet1.m_160};

    main0_out out = {};
    do
    {
        _121 _1212;
        _1212._m0 = _1203._m2->_m0[in.m_1207]._m0;
        _1212._m1[0] = _1203._m2->_m0[in.m_1207]._m1[0];
        _1212._m1[1] = _1203._m2->_m0[in.m_1207]._m1[1];
        _1212._m1[2] = _1203._m2->_m0[in.m_1207]._m1[2];
        _1212._m2 = _1203._m2->_m0[in.m_1207]._m2;
        _1212._m3 = _1203._m2->_m0[in.m_1207]._m3;
        _1212._m4 = _1203._m2->_m0[in.m_1207]._m4;
        _1212._m5 = _1203._m2->_m0[in.m_1207]._m5;
        _1212._m6 = _1203._m2->_m0[in.m_1207]._m6;
        _1212._m7 = _1203._m2->_m0[in.m_1207]._m7;
        _1212._m8 = _1203._m2->_m0[in.m_1207]._m8;
        _1212._m9 = _1203._m2->_m0[in.m_1207]._m9;
        _1212._m10 = _1203._m2->_m0[in.m_1207]._m10;
        _51 _1220;
        _1220._m0 = _1203._m3->_m0._m0;
        _1220._m1 = _1203._m3->_m0._m1;
        _1220._m2 = _1203._m3->_m0._m2;
        _1220._m3 = _1203._m3->_m0._m3;
        _1220._m5 = _1203._m3->_m0._m5;
        _1220._m6 = _1203._m3->_m0._m6;
        _1220._m7 = _1203._m3->_m0._m7;
        _1220._m8 = _1203._m3->_m0._m8;
        _1220._m9 = _1203._m3->_m0._m9;
        _1220._m10 = _1203._m3->_m0._m10;
        _1220._m11 = _1203._m3->_m0._m11;
        _1220._m14 = _1203._m3->_m0._m14;
        _1220._m15 = _1203._m3->_m0._m15;
        _1220._m16 = _1203._m3->_m0._m16;
        _1220._m17 = _1203._m3->_m0._m17;
        _1220._m18 = _1203._m3->_m0._m18;
        _1220._m19 = _1203._m3->_m0._m19;
        bool _1223 = _1212._m9.x != 4294967295u;
        bool _1230;
        if (!_1223)
        {
            _1230 = _1212._m9.y != 4294967295u;
        }
        else
        {
            _1230 = _1223;
        }
        float3x3 _3652;
        float3 _3656;
        float _3660;
        float _3664;
        float3 _3667;
        if (_1230)
        {
            float3 _1687 = dfdx(in.m_1025);
            float3 _1689 = dfdy(in.m_1025);
            float _1694 = fast::max(length(_1687), length(_1689));
            float2 _1696 = dfdx(in.m_169);
            float2 _1698 = dfdy(in.m_169);
            bool _1701 = _1212._m5.x != 4294967295u;
            uint _3645;
            if (_1701)
            {
                _3645 = _1212._m5.x;
            }
            else
            {
                _3645 = _1212._m5.z;
            }
            uint _3646;
            if (_1701)
            {
                _3646 = _1212._m7.x;
            }
            else
            {
                _3646 = _1212._m7.z;
            }
            float _3649;
            if (_3645 != 4294967295u)
            {
                uint _1726 = _3645;
                uint _1730 = _3646;
                float2 _1736 = float2(int2(_151[_1726].get_width(), _151[_1726].get_height()));
                _3649 = fast::max(_1694 / fast::max(fast::max(length(_1696 * _1736), length(_1698 * _1736)), 9.9999999392252902907785028219223e-09), _1694) * _1212._m10.x;
            }
            else
            {
                _3649 = 0.0;
            }
            float3x3 _1784 = float3x3(fast::normalize(_1212._m0[0].xyz), fast::normalize(_1212._m0[1].xyz), fast::normalize(_1212._m0[2].xyz));
            float3 _1788 = cross(_1687, _1689);
            float3 _3647;
            if (dot(_1788, _1788) > 0.0)
            {
                _3647 = abs(fast::normalize(_1788));
            }
            else
            {
                _3647 = abs(transpose(_1784) * fast::normalize(in.m_927));
            }
            float3 _1809 = _3647 * _3647;
            float3 _1812 = _1809 * _1809;
            _3667 = in.m_1025 * _1212._m10.x;
            _3664 = _3649;
            _3660 = _1212._m10.y;
            _3656 = _1812 / float3((_1812.x + _1812.y) + _1812.z);
            _3652 = _1784;
        }
        else
        {
            _3667 = _3658;
            _3664 = _3662;
            _3660 = _3662;
            _3656 = _3658;
            _3652 = _3654;
        }
        float4 _3650;
        do
        {
            if (_1212._m5.x == 4294967295u)
            {
                _3650 = float4(1.0);
                break;
            }
            uint _1837 = _1212._m5.x;
            uint _1841 = _1212._m7.x;
            _3650 = _151[_1837].sample(_160[_1841], in.m_169);
            break;
        } while(false);
        float4 _1249 = _1212._m2 * _3650;
        float4 _3712;
        if (_1223)
        {
            float _3669;
            do
            {
                if (_3664 == 0.0)
                {
                    _3669 = 32.0;
                    break;
                }
                uint _1917 = _1212._m9.x;
                uint _1921 = _1212._m9.z;
                float2 _1927 = float2(int2(_151[_1917].get_width(), _151[_1917].get_height()));
                _3669 = fast::max(log2(_3664 * fast::max(_1927.x, _1927.y)), 0.0);
                break;
            } while(false);
            uint _1947 = _1212._m9.x;
            uint _1951 = _1212._m9.z;
            float _1992 = -_3667.y;
            float2 _1993 = float2(_3667.z, _1992);
            float2 _2002 = float2(_3667.x, -_3667.z);
            float2 _2011 = float2(_3667.x, _1992);
            float3 _1262 = _1249.xyz * mix(float3(1.0), (((_151[_1947].sample(_160[_1951], _1993) * _3656.x) + (_151[_1947].sample(_160[_1951], _2002) * _3656.y)) + (_151[_1947].sample(_160[_1951], _2011) * _3656.z)).xyz / fast::max((((_151[_1947].sample(_160[_1951], _1993, level(_3669)) * _3656.x) + (_151[_1947].sample(_160[_1951], _2002, level(_3669)) * _3656.y)) + (_151[_1947].sample(_160[_1951], _2011, level(_3669)) * _3656.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_3660));
            float4 _3567 = _1249;
            _3567.x = _1262.x;
            _3567.y = _1262.y;
            _3567.z = _1262.z;
            _3712 = _3567;
        }
        else
        {
            _3712 = _1249;
        }
        float4 _3671;
        do
        {
            if (_1212._m5.y == 4294967295u)
            {
                _3671 = float4(1.0);
                break;
            }
            uint _2138 = _1212._m5.y;
            uint _2142 = _1212._m7.y;
            _3671 = _151[_2138].sample(_160[_2142], in.m_169);
            break;
        } while(false);
        float4 _3672;
        do
        {
            if (_1212._m5.w == 4294967295u)
            {
                _3672 = float4(1.0);
                break;
            }
            uint _2161 = _1212._m5.w;
            uint _2165 = _1212._m7.w;
            _3672 = _151[_2161].sample(_160[_2165], in.m_169);
            break;
        } while(false);
        float3 _2186 = fast::normalize(in.m_927);
        float3 _3695;
        if (_1212._m5.z != 4294967295u)
        {
            float3 _2200 = fast::normalize(in.m_938.xyz - (_2186 * dot(_2186, in.m_938.xyz)));
            float4 _3693;
            do
            {
                if (_1212._m5.z == 4294967295u)
                {
                    _3693 = float4(0.5, 0.5, 1.0, 1.0);
                    break;
                }
                uint _2271 = _1212._m5.z;
                uint _2275 = _1212._m7.z;
                _3693 = _151[_2271].sample(_160[_2275], in.m_169);
                break;
            } while(false);
            float3 _2215 = (_3693.xyz * 2.0) - float3(1.0);
            float2 _2220 = _2215.xy * _1212._m4.z;
            _3695 = fast::normalize(((_2200 * _2220.x) + ((cross(_2186, _2200) * in.m_938.w) * _2220.y)) + (_2186 * _2215.z));
        }
        else
        {
            _3695 = _2186;
        }
        float3 _3697;
        if (_1212._m9.y != 4294967295u)
        {
            float _3696;
            do
            {
                if (_3664 == 0.0)
                {
                    _3696 = 32.0;
                    break;
                }
                uint _2395 = _1212._m9.y;
                uint _2399 = _1212._m9.w;
                float2 _2405 = float2(int2(_151[_2395].get_width(), _151[_2395].get_height()));
                _3696 = fast::max(log2(_3664 * fast::max(_2405.x, _2405.y)), 0.0);
                break;
            } while(false);
            uint _2425 = _1212._m9.y;
            uint _2429 = _1212._m9.w;
            float _2470 = -_3667.y;
            float2 _2471 = float2(_3667.z, _2470);
            float2 _2480 = float2(_3667.x, -_3667.z);
            float2 _2489 = float2(_3667.x, _2470);
            float3 _2574 = (_151[_2425].sample(_160[_2429], _2471).xyz * 2.0) - float3(1.0);
            float3 _2589 = (_151[_2425].sample(_160[_2429], _2471, level(_3696)).xyz * 2.0) - float3(1.0);
            float3 _2604 = (_151[_2425].sample(_160[_2429], _2480).xyz * 2.0) - float3(1.0);
            float3 _2619 = (_151[_2425].sample(_160[_2429], _2480, level(_3696)).xyz * 2.0) - float3(1.0);
            float2 _2342 = (_2604.xy / float2(fast::max(_2604.z, 0.001000000047497451305389404296875))) - (_2619.xy / float2(fast::max(_2619.z, 0.001000000047497451305389404296875)));
            float3 _2634 = (_151[_2425].sample(_160[_2429], _2489).xyz * 2.0) - float3(1.0);
            float3 _2649 = (_151[_2425].sample(_160[_2429], _2489, level(_3696)).xyz * 2.0) - float3(1.0);
            _3697 = fast::normalize(_3695 + ((_3652 * (((float3(0.0, ((_2574.xy / float2(fast::max(_2574.z, 0.001000000047497451305389404296875))) - (_2589.xy / float2(fast::max(_2589.z, 0.001000000047497451305389404296875)))).yx) * _3656.x) + (float3(_2342.x, 0.0, _2342.y) * _3656.y)) + (float3((_2634.xy / float2(fast::max(_2634.z, 0.001000000047497451305389404296875))) - (_2649.xy / float2(fast::max(_2649.z, 0.001000000047497451305389404296875))), 0.0) * _3656.z))) * _3660));
        }
        else
        {
            _3697 = _3695;
        }
        float3 _3698;
        if (gl_FrontFacing)
        {
            _3698 = _3697;
        }
        else
        {
            _3698 = -_3697;
        }
        float4 _3699;
        do
        {
            if (_1212._m6.x == 4294967295u)
            {
                _3699 = float4(1.0);
                break;
            }
            uint _2668 = _1212._m6.x;
            uint _2672 = _1212._m8.x;
            _3699 = _151[_2668].sample(_160[_2672], in.m_169);
            break;
        } while(false);
        bool _1316 = _1220._m19 != 0u;
        float3 _3702;
        if (_1316)
        {
            uint _2748 = (in.m_500.x * 747796405u) + 2891336453u;
            uint _2756 = ((_2748 >> ((_2748 >> 28u) + 4u)) ^ _2748) * 277803737u;
            uint _2760 = (_2756 >> 22u) ^ _2756;
            uint _3700;
            if (_1220._m19 == 1u)
            {
                uint _2767 = ((_2760 + in.m_500.y) * 747796405u) + 2891336453u;
                uint _2775 = ((_2767 >> ((_2767 >> 28u) + 4u)) ^ _2767) * 277803737u;
                _3700 = (_2775 >> 22u) ^ _2775;
            }
            else
            {
                _3700 = _2760;
            }
            float3 _2717 = dfdx(in.m_543);
            float3 _2719 = dfdy(in.m_543);
            float3 _2720 = cross(_2717, _2719);
            float _3701;
            if (dot(_2720, _2720) > 0.0)
            {
                _3701 = abs(dot(fast::normalize(_2720), fast::normalize(_1220._m14.xyz)));
            }
            else
            {
                _3701 = 0.0;
            }
            _3702 = (float3(0.20000000298023223876953125) + ((float3(uint3(_3700, _3700 >> 8u, _3700 >> 16u) & uint3(255u)) * 0.800000011920928955078125) * float3(0.0039215688593685626983642578125))) * (0.300000011920928955078125 + (0.699999988079071044921875 * _3701));
        }
        else
        {
            _3702 = float3(0.0);
        }
        float _3745;
        if (_1220._m11 != 0u)
        {
            float _1341 = fwidth(_3712.w);
            float _1345 = fast::clamp(((_3712.w - _1212._m3.w) / fast::max(_1341, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
            if (_1345 <= 0.0)
            {
                discard_fragment();
            }
            _3745 = _1345;
        }
        else
        {
            if (_3712.w < _1212._m3.w)
            {
                discard_fragment();
            }
            _3745 = 1.0;
        }
        if (_1316)
        {
            out.m_1365 = float4(_3702, _3745);
            break;
        }
        float _1379 = fast::clamp(_1212._m4.x * _3671.z, 0.0, 1.0);
        float _1387 = fast::clamp(_1212._m4.y * _3671.y, 0.04500000178813934326171875, 1.0);
        float _1391 = _1387 * _1387;
        float3 _1398 = fast::normalize(_1220._m1.xyz - in.m_543);
        float3 _1407 = (_3712.xyz * _1220._m0.xyz) * (1.0 + (_1212._m4.w * (_3672.x - 1.0)));
        float3 _3740;
        if (_1220._m2.w != 0.0)
        {
            float _3721;
            do
            {
                if (_1220._m6 == 4294967295u)
                {
                    _3721 = 1.0;
                    break;
                }
                if (distance(in.m_543, _1220._m1.xyz) > _1220._m9)
                {
                    _3721 = 1.0;
                    break;
                }
                float4 _2821 = _1220._m7 * float4(in.m_543 + ((_2186 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1220._m8 * 1.5)), 1.0);
                float3 _2827 = _2821.xyz / float3(_2821.w);
                float2 _2832 = (_2827.xy * 0.5) + float2(0.5);
                bool _2835 = any(_2832 < float2(0.0));
                bool _2842;
                if (!_2835)
                {
                    _2842 = any(_2832 > float2(1.0));
                }
                else
                {
                    _2842 = _2835;
                }
                bool _2849;
                if (!_2842)
                {
                    _2849 = _2827.z > 1.0;
                }
                else
                {
                    _2849 = _2842;
                }
                if (_2849)
                {
                    _3721 = 1.0;
                    break;
                }
                float2 _2865 = float2(1.0) / float2(int2(_151[_1220._m6].get_width(), _151[_1220._m6].get_height()));
                int _3716;
                float _3717;
                _3717 = 0.0;
                _3716 = -1;
                float _3720;
                for (; _3716 <= 1; _3717 = _3720, _3716++)
                {
                    _3720 = _3717;
                    for (int _3718 = -1; _3718 <= 1; )
                    {
                        _3720 += float(_2827.z <= _151[_1220._m6].sample(_160[_1220._m10], (_2832 + (float2(float(_3718), float(_3716)) * _2865))).x);
                        _3718++;
                        continue;
                    }
                }
                _3721 = _3717 * 0.111111111938953399658203125;
                break;
            } while(false);
            float3 _3727;
            do
            {
                float _2936 = dot(_3698, _1220._m2.xyz);
                if (_2936 <= 0.0)
                {
                    _3727 = float3(0.0);
                    break;
                }
                float _2944 = fast::max(dot(_3698, _1398), 9.9999997473787516355514526367188e-05);
                float3 _2948 = fast::normalize(_1220._m2.xyz + _1398);
                float3 _2952 = mix(float3(0.039999999105930328369140625), _3712.xyz, float3(_1379));
                float3 _3001 = _2952 + ((float3(1.0) - _2952) * powr(1.0 - fast::max(dot(_1398, _2948), 0.0), 5.0));
                float _2962 = fast::max(dot(_3698, _2948), 0.0);
                float _3008 = _1391 * _1391;
                float _3015 = ((_2962 * _2962) * (_3008 - 1.0)) + 1.0;
                float _3035 = 1.0 - _3008;
                _3727 = ((((((float3(1.0) - _3001) * (1.0 - _1379)) * _3712.xyz) * float3(0.3183098733425140380859375)) + (_3001 * ((_3008 / ((3.1415927410125732421875 * _3015) * _3015)) * (0.5 / ((_2936 * sqrt(((_2944 * _2944) * _3035) + _3008)) + (_2944 * sqrt(((_2936 * _2936) * _3035) + _3008))))))) * (_1220._m3.xyz * _3721)) * _2936;
                break;
            } while(false);
            _3740 = _1407 + _3727;
        }
        else
        {
            _3740 = _1407;
        }
        uint2 _3737;
        if (_1220._m5 > 0u)
        {
            uint2 _1471 = min(uint2(gl_FragCoord.xy / _1220._m15), uint2(15u, 8u));
            float _1480 = dot(_1220._m14.xyz, in.m_543) + _1220._m14.w;
            float _3734;
            if (_1220._m18 != 0u)
            {
                _3734 = log(fast::max(_1480, 9.9999999747524270787835121154785e-07));
            }
            else
            {
                _3734 = _1480;
            }
            _3737 = _1203._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3734 * _1220._m16) - _1220._m17), 0.0, 23.0)) * 9u) + _1471.y) * 16u) + _1471.x];
        }
        else
        {
            _3737 = uint2(0u);
        }
        float3 _3738;
        _3738 = _3740;
        float3 _1621;
        for (uint _3735 = 0u; _3735 < _3737.y; _3738 = _1621, _3735++)
        {
            uint _1549 = _3737.x + _3735;
            _1553 _1565;
            _1565._m0 = _1203._m3->_m0._m4->_m0[_1203._m3->_m0._m13->_m0[_1549]]._m0;
            _1565._m1 = _1203._m3->_m0._m4->_m0[_1203._m3->_m0._m13->_m0[_1549]]._m1;
            float3 _1571 = _1565._m0.xyz - in.m_543;
            float _1576 = fast::max(dot(_1571, _1571), 9.9999997473787516355514526367188e-05);
            float _1584 = _1576 / (_1565._m0.w * _1565._m0.w);
            float _1590 = fast::clamp(1.0 - (_1584 * _1584), 0.0, 1.0);
            float3 _1604 = _1571 * rsqrt(_1576);
            float3 _3758;
            do
            {
                float _3077 = dot(_3698, _1604);
                if (_3077 <= 0.0)
                {
                    _3758 = float3(0.0);
                    break;
                }
                float _3085 = fast::max(dot(_3698, _1398), 9.9999997473787516355514526367188e-05);
                float3 _3089 = fast::normalize(_1604 + _1398);
                float3 _3093 = mix(float3(0.039999999105930328369140625), _3712.xyz, float3(_1379));
                float3 _3142 = _3093 + ((float3(1.0) - _3093) * powr(1.0 - fast::max(dot(_1398, _3089), 0.0), 5.0));
                float _3103 = fast::max(dot(_3698, _3089), 0.0);
                float _3149 = _1391 * _1391;
                float _3156 = ((_3103 * _3103) * (_3149 - 1.0)) + 1.0;
                float _3176 = 1.0 - _3149;
                _3758 = ((((((float3(1.0) - _3142) * (1.0 - _1379)) * _3712.xyz) * float3(0.3183098733425140380859375)) + (_3142 * ((_3149 / ((3.1415927410125732421875 * _3156) * _3156)) * (0.5 / ((_3077 * sqrt(((_3085 * _3085) * _3176) + _3149)) + (_3085 * sqrt(((_3077 * _3077) * _3176) + _3149))))))) * (_1565._m1.xyz * ((_1590 * _1590) / _1576))) * _3077;
                break;
            } while(false);
            _1621 = _3738 + _3758;
        }
        out.m_1365 = float4(_3738 + (_1212._m3.xyz * _3699.xyz), _3745);
        break;
    } while(false);
    return out;
}

