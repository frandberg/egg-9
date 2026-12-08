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

struct _1520
{
    float4 _m0;
    float4 _m1;
};

constant float3x3 _3616 = {};
constant float3 _3620 = {};
constant float _3624 = {};
constant float4 _3727 = {};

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
    float4 m_1332 [[color(0)]];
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
        float3x3 _3614;
        float3 _3618;
        float _3622;
        float _3626;
        float3 _3629;
        if (_1230)
        {
            float3 _1654 = dfdx(in.m_1025);
            float3 _1656 = dfdy(in.m_1025);
            float _1661 = fast::max(length(_1654), length(_1656));
            float2 _1663 = dfdx(in.m_169);
            float2 _1665 = dfdy(in.m_169);
            bool _1668 = _1212._m5.x != 4294967295u;
            uint _3607;
            if (_1668)
            {
                _3607 = _1212._m5.x;
            }
            else
            {
                _3607 = _1212._m5.z;
            }
            uint _3608;
            if (_1668)
            {
                _3608 = _1212._m7.x;
            }
            else
            {
                _3608 = _1212._m7.z;
            }
            float _3611;
            if (_3607 != 4294967295u)
            {
                uint _1693 = _3607;
                uint _1697 = _3608;
                float2 _1703 = float2(int2(_151[_1693].get_width(), _151[_1693].get_height()));
                _3611 = fast::max(_1661 / fast::max(fast::max(length(_1663 * _1703), length(_1665 * _1703)), 9.9999999392252902907785028219223e-09), _1661) * _1212._m10.x;
            }
            else
            {
                _3611 = 0.0;
            }
            float3x3 _1751 = float3x3(fast::normalize(_1212._m0[0].xyz), fast::normalize(_1212._m0[1].xyz), fast::normalize(_1212._m0[2].xyz));
            float3 _1755 = cross(_1654, _1656);
            float3 _3609;
            if (dot(_1755, _1755) > 0.0)
            {
                _3609 = abs(fast::normalize(_1755));
            }
            else
            {
                _3609 = abs(transpose(_1751) * fast::normalize(in.m_927));
            }
            float3 _1776 = _3609 * _3609;
            float3 _1779 = _1776 * _1776;
            _3629 = in.m_1025 * _1212._m10.x;
            _3626 = _3611;
            _3622 = _1212._m10.y;
            _3618 = _1779 / float3((_1779.x + _1779.y) + _1779.z);
            _3614 = _1751;
        }
        else
        {
            _3629 = _3620;
            _3626 = _3624;
            _3622 = _3624;
            _3618 = _3620;
            _3614 = _3616;
        }
        float4 _3612;
        do
        {
            if (_1212._m5.x == 4294967295u)
            {
                _3612 = float4(1.0);
                break;
            }
            uint _1804 = _1212._m5.x;
            uint _1808 = _1212._m7.x;
            _3612 = _151[_1804].sample(_160[_1808], in.m_169);
            break;
        } while(false);
        float4 _1249 = _1212._m2 * _3612;
        float4 _3674;
        if (_1223)
        {
            float _3631;
            do
            {
                if (_3626 == 0.0)
                {
                    _3631 = 32.0;
                    break;
                }
                uint _1884 = _1212._m9.x;
                uint _1888 = _1212._m9.z;
                float2 _1894 = float2(int2(_151[_1884].get_width(), _151[_1884].get_height()));
                _3631 = fast::max(log2(_3626 * fast::max(_1894.x, _1894.y)), 0.0);
                break;
            } while(false);
            uint _1914 = _1212._m9.x;
            uint _1918 = _1212._m9.z;
            float _1959 = -_3629.y;
            float2 _1960 = float2(_3629.z, _1959);
            float2 _1969 = float2(_3629.x, -_3629.z);
            float2 _1978 = float2(_3629.x, _1959);
            float3 _1262 = _1249.xyz * mix(float3(1.0), (((_151[_1914].sample(_160[_1918], _1960) * _3618.x) + (_151[_1914].sample(_160[_1918], _1969) * _3618.y)) + (_151[_1914].sample(_160[_1918], _1978) * _3618.z)).xyz / fast::max((((_151[_1914].sample(_160[_1918], _1960, level(_3631)) * _3618.x) + (_151[_1914].sample(_160[_1918], _1969, level(_3631)) * _3618.y)) + (_151[_1914].sample(_160[_1918], _1978, level(_3631)) * _3618.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_3622));
            float4 _3533;
            _3533.x = _1262.x;
            _3533.y = _1262.y;
            _3533.z = _1262.z;
            _3674 = _3533;
        }
        else
        {
            _3674 = _1249;
        }
        float4 _3633;
        do
        {
            if (_1212._m5.y == 4294967295u)
            {
                _3633 = float4(1.0);
                break;
            }
            uint _2105 = _1212._m5.y;
            uint _2109 = _1212._m7.y;
            _3633 = _151[_2105].sample(_160[_2109], in.m_169);
            break;
        } while(false);
        float4 _3634;
        do
        {
            if (_1212._m5.w == 4294967295u)
            {
                _3634 = float4(1.0);
                break;
            }
            uint _2128 = _1212._m5.w;
            uint _2132 = _1212._m7.w;
            _3634 = _151[_2128].sample(_160[_2132], in.m_169);
            break;
        } while(false);
        float3 _2153 = fast::normalize(in.m_927);
        float3 _3657;
        if (_1212._m5.z != 4294967295u)
        {
            float3 _2167 = fast::normalize(in.m_938.xyz - (_2153 * dot(_2153, in.m_938.xyz)));
            float4 _3655;
            do
            {
                if (_1212._m5.z == 4294967295u)
                {
                    _3655 = float4(0.5, 0.5, 1.0, 1.0);
                    break;
                }
                uint _2238 = _1212._m5.z;
                uint _2242 = _1212._m7.z;
                _3655 = _151[_2238].sample(_160[_2242], in.m_169);
                break;
            } while(false);
            float3 _2182 = (_3655.xyz * 2.0) - float3(1.0);
            float2 _2187 = _2182.xy * _1212._m4.z;
            _3657 = fast::normalize(((_2167 * _2187.x) + ((cross(_2153, _2167) * in.m_938.w) * _2187.y)) + (_2153 * _2182.z));
        }
        else
        {
            _3657 = _2153;
        }
        float3 _3659;
        if (_1212._m9.y != 4294967295u)
        {
            float _3658;
            do
            {
                if (_3626 == 0.0)
                {
                    _3658 = 32.0;
                    break;
                }
                uint _2362 = _1212._m9.y;
                uint _2366 = _1212._m9.w;
                float2 _2372 = float2(int2(_151[_2362].get_width(), _151[_2362].get_height()));
                _3658 = fast::max(log2(_3626 * fast::max(_2372.x, _2372.y)), 0.0);
                break;
            } while(false);
            uint _2392 = _1212._m9.y;
            uint _2396 = _1212._m9.w;
            float _2437 = -_3629.y;
            float2 _2438 = float2(_3629.z, _2437);
            float2 _2447 = float2(_3629.x, -_3629.z);
            float2 _2456 = float2(_3629.x, _2437);
            float3 _2541 = (_151[_2392].sample(_160[_2396], _2438).xyz * 2.0) - float3(1.0);
            float3 _2556 = (_151[_2392].sample(_160[_2396], _2438, level(_3658)).xyz * 2.0) - float3(1.0);
            float3 _2571 = (_151[_2392].sample(_160[_2396], _2447).xyz * 2.0) - float3(1.0);
            float3 _2586 = (_151[_2392].sample(_160[_2396], _2447, level(_3658)).xyz * 2.0) - float3(1.0);
            float2 _2309 = (_2571.xy / float2(fast::max(_2571.z, 0.001000000047497451305389404296875))) - (_2586.xy / float2(fast::max(_2586.z, 0.001000000047497451305389404296875)));
            float3 _2601 = (_151[_2392].sample(_160[_2396], _2456).xyz * 2.0) - float3(1.0);
            float3 _2616 = (_151[_2392].sample(_160[_2396], _2456, level(_3658)).xyz * 2.0) - float3(1.0);
            _3659 = fast::normalize(_3657 + ((_3614 * (((float3(0.0, ((_2541.xy / float2(fast::max(_2541.z, 0.001000000047497451305389404296875))) - (_2556.xy / float2(fast::max(_2556.z, 0.001000000047497451305389404296875)))).yx) * _3618.x) + (float3(_2309.x, 0.0, _2309.y) * _3618.y)) + (float3((_2601.xy / float2(fast::max(_2601.z, 0.001000000047497451305389404296875))) - (_2616.xy / float2(fast::max(_2616.z, 0.001000000047497451305389404296875))), 0.0) * _3618.z))) * _3622));
        }
        else
        {
            _3659 = _3657;
        }
        float3 _3660;
        if (gl_FrontFacing)
        {
            _3660 = _3659;
        }
        else
        {
            _3660 = -_3659;
        }
        float4 _3661;
        do
        {
            if (_1212._m6.x == 4294967295u)
            {
                _3661 = float4(1.0);
                break;
            }
            uint _2635 = _1212._m6.x;
            uint _2639 = _1212._m8.x;
            _3661 = _151[_2635].sample(_160[_2639], in.m_169);
            break;
        } while(false);
        bool _1316 = _1220._m19 != 0u;
        float3 _3664;
        if (_1316)
        {
            uint _2715 = (in.m_500.x * 747796405u) + 2891336453u;
            uint _2723 = ((_2715 >> ((_2715 >> 28u) + 4u)) ^ _2715) * 277803737u;
            uint _2727 = (_2723 >> 22u) ^ _2723;
            uint _3662;
            if (_1220._m19 == 1u)
            {
                uint _2734 = ((_2727 + in.m_500.y) * 747796405u) + 2891336453u;
                uint _2742 = ((_2734 >> ((_2734 >> 28u) + 4u)) ^ _2734) * 277803737u;
                _3662 = (_2742 >> 22u) ^ _2742;
            }
            else
            {
                _3662 = _2727;
            }
            float3 _2684 = dfdx(in.m_543);
            float3 _2686 = dfdy(in.m_543);
            float3 _2687 = cross(_2684, _2686);
            float _3663;
            if (dot(_2687, _2687) > 0.0)
            {
                _3663 = abs(dot(fast::normalize(_2687), fast::normalize(_1220._m14.xyz)));
            }
            else
            {
                _3663 = 0.0;
            }
            _3664 = (float3(0.20000000298023223876953125) + ((float3(uint3(_3662, _3662 >> 8u, _3662 >> 16u) & uint3(255u)) * 0.800000011920928955078125) * float3(0.0039215688593685626983642578125))) * (0.300000011920928955078125 + (0.699999988079071044921875 * _3663));
        }
        else
        {
            _3664 = float3(0.0);
        }
        if (_1316)
        {
            out.m_1332 = float4(_3664, 1.0);
            break;
        }
        float _1346 = fast::clamp(_1212._m4.x * _3633.z, 0.0, 1.0);
        float _1354 = fast::clamp(_1212._m4.y * _3633.y, 0.04500000178813934326171875, 1.0);
        float _1358 = _1354 * _1354;
        float3 _1365 = fast::normalize(_1220._m1.xyz - in.m_543);
        float3 _1374 = (_3674.xyz * _1220._m0.xyz) * (1.0 + (_1212._m4.w * (_3634.x - 1.0)));
        float3 _3701;
        if (_1220._m2.w != 0.0)
        {
            float _3682;
            do
            {
                if (_1220._m6 == 4294967295u)
                {
                    _3682 = 1.0;
                    break;
                }
                if (distance(in.m_543, _1220._m1.xyz) > _1220._m9)
                {
                    _3682 = 1.0;
                    break;
                }
                float4 _2788 = _1220._m7 * float4(in.m_543 + ((_2153 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1220._m8 * 1.5)), 1.0);
                float3 _2794 = _2788.xyz / float3(_2788.w);
                float2 _2799 = (_2794.xy * 0.5) + float2(0.5);
                bool _2802 = any(_2799 < float2(0.0));
                bool _2809;
                if (!_2802)
                {
                    _2809 = any(_2799 > float2(1.0));
                }
                else
                {
                    _2809 = _2802;
                }
                bool _2816;
                if (!_2809)
                {
                    _2816 = _2794.z > 1.0;
                }
                else
                {
                    _2816 = _2809;
                }
                if (_2816)
                {
                    _3682 = 1.0;
                    break;
                }
                float2 _2832 = float2(1.0) / float2(int2(_151[_1220._m6].get_width(), _151[_1220._m6].get_height()));
                int _3677;
                float _3678;
                _3678 = 0.0;
                _3677 = -1;
                float _3681;
                for (; _3677 <= 1; _3678 = _3681, _3677++)
                {
                    _3681 = _3678;
                    for (int _3679 = -1; _3679 <= 1; )
                    {
                        _3681 += float(_2794.z <= _151[_1220._m6].sample(_160[_1220._m10], (_2799 + (float2(float(_3679), float(_3677)) * _2832))).x);
                        _3679++;
                        continue;
                    }
                }
                _3682 = _3678 * 0.111111111938953399658203125;
                break;
            } while(false);
            float3 _3688;
            do
            {
                float _2903 = dot(_3660, _1220._m2.xyz);
                if (_2903 <= 0.0)
                {
                    _3688 = float3(0.0);
                    break;
                }
                float _2911 = fast::max(dot(_3660, _1365), 9.9999997473787516355514526367188e-05);
                float3 _2915 = fast::normalize(_1220._m2.xyz + _1365);
                float3 _2919 = mix(float3(0.039999999105930328369140625), _3674.xyz, float3(_1346));
                float3 _2968 = _2919 + ((float3(1.0) - _2919) * powr(1.0 - fast::max(dot(_1365, _2915), 0.0), 5.0));
                float _2929 = fast::max(dot(_3660, _2915), 0.0);
                float _2975 = _1358 * _1358;
                float _2982 = ((_2929 * _2929) * (_2975 - 1.0)) + 1.0;
                float _3002 = 1.0 - _2975;
                _3688 = ((((((float3(1.0) - _2968) * (1.0 - _1346)) * _3674.xyz) * float3(0.3183098733425140380859375)) + (_2968 * ((_2975 / ((3.1415927410125732421875 * _2982) * _2982)) * (0.5 / ((_2903 * sqrt(((_2911 * _2911) * _3002) + _2975)) + (_2911 * sqrt(((_2903 * _2903) * _3002) + _2975))))))) * (_1220._m3.xyz * _3682)) * _2903;
                break;
            } while(false);
            _3701 = _1374 + _3688;
        }
        else
        {
            _3701 = _1374;
        }
        uint2 _3698;
        if (_1220._m5 > 0u)
        {
            uint2 _1438 = min(uint2(gl_FragCoord.xy / _1220._m15), uint2(15u, 8u));
            float _1447 = dot(_1220._m14.xyz, in.m_543) + _1220._m14.w;
            float _3695;
            if (_1220._m18 != 0u)
            {
                _3695 = log(fast::max(_1447, 9.9999999747524270787835121154785e-07));
            }
            else
            {
                _3695 = _1447;
            }
            _3698 = _1203._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3695 * _1220._m16) - _1220._m17), 0.0, 23.0)) * 9u) + _1438.y) * 16u) + _1438.x];
        }
        else
        {
            _3698 = uint2(0u);
        }
        float3 _3699;
        _3699 = _3701;
        float3 _1588;
        for (uint _3696 = 0u; _3696 < _3698.y; _3699 = _1588, _3696++)
        {
            uint _1516 = _3698.x + _3696;
            _1520 _1532;
            _1532._m0 = _1203._m3->_m0._m4->_m0[_1203._m3->_m0._m13->_m0[_1516]]._m0;
            _1532._m1 = _1203._m3->_m0._m4->_m0[_1203._m3->_m0._m13->_m0[_1516]]._m1;
            float3 _1538 = _1532._m0.xyz - in.m_543;
            float _1543 = fast::max(dot(_1538, _1538), 9.9999997473787516355514526367188e-05);
            float _1551 = _1543 / (_1532._m0.w * _1532._m0.w);
            float _1557 = fast::clamp(1.0 - (_1551 * _1551), 0.0, 1.0);
            float3 _1571 = _1538 * rsqrt(_1543);
            float3 _3708;
            do
            {
                float _3044 = dot(_3660, _1571);
                if (_3044 <= 0.0)
                {
                    _3708 = float3(0.0);
                    break;
                }
                float _3052 = fast::max(dot(_3660, _1365), 9.9999997473787516355514526367188e-05);
                float3 _3056 = fast::normalize(_1571 + _1365);
                float3 _3060 = mix(float3(0.039999999105930328369140625), _3674.xyz, float3(_1346));
                float3 _3109 = _3060 + ((float3(1.0) - _3060) * powr(1.0 - fast::max(dot(_1365, _3056), 0.0), 5.0));
                float _3070 = fast::max(dot(_3660, _3056), 0.0);
                float _3116 = _1358 * _1358;
                float _3123 = ((_3070 * _3070) * (_3116 - 1.0)) + 1.0;
                float _3143 = 1.0 - _3116;
                _3708 = ((((((float3(1.0) - _3109) * (1.0 - _1346)) * _3674.xyz) * float3(0.3183098733425140380859375)) + (_3109 * ((_3116 / ((3.1415927410125732421875 * _3123) * _3123)) * (0.5 / ((_3044 * sqrt(((_3052 * _3052) * _3143) + _3116)) + (_3052 * sqrt(((_3044 * _3044) * _3143) + _3116))))))) * (_1532._m1.xyz * ((_1557 * _1557) / _1543))) * _3044;
                break;
            } while(false);
            _1588 = _3699 + _3708;
        }
        out.m_1332 = float4(_3699 + (_1212._m3.xyz * _3661.xyz), 1.0);
        break;
    } while(false);
    return out;
}

