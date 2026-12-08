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
struct _1065;
struct _1069;
struct _1071;
struct _1067;
struct _1070;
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

struct _113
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

struct _1062
{
    float4x4 _m0;
    device _1065* _m1;
    device _1069* _m2;
    device _1071* _m3;
};

struct _1063
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _1065
{
    _1063 _m0[1];
};

struct _1067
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

struct _1069
{
    _1067 _m0[1];
};

struct _1070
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
};

struct _1071
{
    _1070 _m0;
};

struct _1402
{
    float4 _m0;
    float4 _m1;
};

constant float3x3 _3336 = {};
constant float3 _3340 = {};
constant float _3344 = {};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_143 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_152 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_1477 [[color(0)]];
};

struct main0_in
{
    float3 m_1241 [[user(locn0)]];
    float3 m_817 [[user(locn1)]];
    float4 m_828 [[user(locn2)]];
    float2 m_161 [[user(locn3)]];
    uint m_1078 [[user(locn4)]];
    float3 m_915 [[user(locn5)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _1062& _1073 [[buffer(2)]], bool gl_FrontFacing [[front_facing]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _143 {spvDescriptorSet0.m_143};
    spvDescriptorArray<sampler> _152 {spvDescriptorSet1.m_152};

    main0_out out = {};
    _113 _1083;
    _1083._m0 = _1073._m2->_m0[in.m_1078]._m0;
    _1083._m1[0] = _1073._m2->_m0[in.m_1078]._m1[0];
    _1083._m1[1] = _1073._m2->_m0[in.m_1078]._m1[1];
    _1083._m1[2] = _1073._m2->_m0[in.m_1078]._m1[2];
    _1083._m2 = _1073._m2->_m0[in.m_1078]._m2;
    _1083._m3 = _1073._m2->_m0[in.m_1078]._m3;
    _1083._m4 = _1073._m2->_m0[in.m_1078]._m4;
    _1083._m5 = _1073._m2->_m0[in.m_1078]._m5;
    _1083._m6 = _1073._m2->_m0[in.m_1078]._m6;
    _1083._m7 = _1073._m2->_m0[in.m_1078]._m7;
    _1083._m8 = _1073._m2->_m0[in.m_1078]._m8;
    _1083._m9 = _1073._m2->_m0[in.m_1078]._m9;
    _1083._m10 = _1073._m2->_m0[in.m_1078]._m10;
    _51 _1091;
    _1091._m0 = _1073._m3->_m0._m0;
    _1091._m1 = _1073._m3->_m0._m1;
    _1091._m2 = _1073._m3->_m0._m2;
    _1091._m3 = _1073._m3->_m0._m3;
    _1091._m5 = _1073._m3->_m0._m5;
    _1091._m6 = _1073._m3->_m0._m6;
    _1091._m7 = _1073._m3->_m0._m7;
    _1091._m8 = _1073._m3->_m0._m8;
    _1091._m9 = _1073._m3->_m0._m9;
    _1091._m10 = _1073._m3->_m0._m10;
    _1091._m11 = _1073._m3->_m0._m11;
    _1091._m14 = _1073._m3->_m0._m14;
    _1091._m15 = _1073._m3->_m0._m15;
    _1091._m16 = _1073._m3->_m0._m16;
    _1091._m17 = _1073._m3->_m0._m17;
    _1091._m18 = _1073._m3->_m0._m18;
    bool _1094 = _1083._m9.x != 4294967295u;
    bool _1101;
    if (!_1094)
    {
        _1101 = _1083._m9.y != 4294967295u;
    }
    else
    {
        _1101 = _1094;
    }
    float3x3 _3334;
    float3 _3338;
    float _3342;
    float _3346;
    float3 _3349;
    if (_1101)
    {
        float3 _1531 = dfdx(in.m_915);
        float3 _1534 = dfdy(in.m_915);
        float _1536 = fast::max(length(_1531), length(_1534));
        float2 _1538 = dfdx(in.m_161);
        float2 _1540 = dfdy(in.m_161);
        bool _1543 = _1083._m5.x != 4294967295u;
        uint _3329;
        if (_1543)
        {
            _3329 = _1083._m5.x;
        }
        else
        {
            _3329 = _1083._m5.z;
        }
        uint _3330;
        if (_1543)
        {
            _3330 = _1083._m7.x;
        }
        else
        {
            _3330 = _1083._m7.z;
        }
        float _3331;
        if (_3329 != 4294967295u)
        {
            uint _1568 = _3329;
            uint _1572 = _3330;
            float2 _1578 = float2(int2(_143[_1568].get_width(), _143[_1568].get_height()));
            _3331 = fast::max(_1536 / fast::max(fast::max(length(_1538 * _1578), length(_1540 * _1578)), 9.9999999392252902907785028219223e-09), _1536) * _1083._m10.x;
        }
        else
        {
            _3331 = 0.0;
        }
        float3x3 _1626 = float3x3(fast::normalize(_1083._m0[0].xyz), fast::normalize(_1083._m0[1].xyz), fast::normalize(_1083._m0[2].xyz));
        float3 _1634 = abs(transpose(_1626) * fast::normalize(in.m_817));
        float3 _1637 = _1634 * _1634;
        float3 _1640 = _1637 * _1637;
        _3349 = in.m_915 * _1083._m10.x;
        _3346 = _3331;
        _3342 = _1083._m10.y;
        _3338 = _1640 / float3((_1640.x + _1640.y) + _1640.z);
        _3334 = _1626;
    }
    else
    {
        _3349 = _3340;
        _3346 = _3344;
        _3342 = _3344;
        _3338 = _3340;
        _3334 = _3336;
    }
    float4 _3332;
    do
    {
        if (_1083._m5.x == 4294967295u)
        {
            _3332 = float4(1.0);
            break;
        }
        uint _1665 = _1083._m5.x;
        uint _1669 = _1083._m7.x;
        _3332 = _143[_1665].sample(_152[_1669], in.m_161);
        break;
    } while(false);
    float4 _1120 = _1083._m2 * _3332;
    float4 _3388;
    if (_1094)
    {
        float _3351;
        do
        {
            if (_3346 == 0.0)
            {
                _3351 = 32.0;
                break;
            }
            uint _1745 = _1083._m9.x;
            uint _1749 = _1083._m9.z;
            float2 _1755 = float2(int2(_143[_1745].get_width(), _143[_1745].get_height()));
            _3351 = fast::max(log2(_3346 * fast::max(_1755.x, _1755.y)), 0.0);
            break;
        } while(false);
        uint _1775 = _1083._m9.x;
        uint _1779 = _1083._m9.z;
        float _1820 = -_3349.y;
        float2 _1821 = float2(_3349.z, _1820);
        float2 _1830 = float2(_3349.x, -_3349.z);
        float2 _1839 = float2(_3349.x, _1820);
        float3 _1133 = _1120.xyz * mix(float3(1.0), (((_143[_1775].sample(_152[_1779], _1821) * _3338.x) + (_143[_1775].sample(_152[_1779], _1830) * _3338.y)) + (_143[_1775].sample(_152[_1779], _1839) * _3338.z)).xyz / fast::max((((_143[_1775].sample(_152[_1779], _1821, level(_3351)) * _3338.x) + (_143[_1775].sample(_152[_1779], _1830, level(_3351)) * _3338.y)) + (_143[_1775].sample(_152[_1779], _1839, level(_3351)) * _3338.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_3342));
        float4 _3251 = _1120;
        _3251.x = _1133.x;
        _3251.y = _1133.y;
        _3251.z = _1133.z;
        _3388 = _3251;
    }
    else
    {
        _3388 = _1120;
    }
    float4 _3353;
    do
    {
        if (_1083._m5.y == 4294967295u)
        {
            _3353 = float4(1.0);
            break;
        }
        uint _1966 = _1083._m5.y;
        uint _1970 = _1083._m7.y;
        _3353 = _143[_1966].sample(_152[_1970], in.m_161);
        break;
    } while(false);
    float4 _3354;
    do
    {
        if (_1083._m5.w == 4294967295u)
        {
            _3354 = float4(1.0);
            break;
        }
        uint _1989 = _1083._m5.w;
        uint _1993 = _1083._m7.w;
        _3354 = _143[_1989].sample(_152[_1993], in.m_161);
        break;
    } while(false);
    float3 _2014 = fast::normalize(in.m_817);
    float3 _3377;
    if (_1083._m5.z != 4294967295u)
    {
        float3 _2028 = fast::normalize(in.m_828.xyz - (_2014 * dot(_2014, in.m_828.xyz)));
        float4 _3375;
        do
        {
            if (_1083._m5.z == 4294967295u)
            {
                _3375 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2099 = _1083._m5.z;
            uint _2103 = _1083._m7.z;
            _3375 = _143[_2099].sample(_152[_2103], in.m_161);
            break;
        } while(false);
        float3 _2043 = (_3375.xyz * 2.0) - float3(1.0);
        float2 _2048 = _2043.xy * _1083._m4.z;
        _3377 = fast::normalize(((_2028 * _2048.x) + ((cross(_2014, _2028) * in.m_828.w) * _2048.y)) + (_2014 * _2043.z));
    }
    else
    {
        _3377 = _2014;
    }
    float3 _3379;
    if (_1083._m9.y != 4294967295u)
    {
        float _3378;
        do
        {
            if (_3346 == 0.0)
            {
                _3378 = 32.0;
                break;
            }
            uint _2223 = _1083._m9.y;
            uint _2227 = _1083._m9.w;
            float2 _2233 = float2(int2(_143[_2223].get_width(), _143[_2223].get_height()));
            _3378 = fast::max(log2(_3346 * fast::max(_2233.x, _2233.y)), 0.0);
            break;
        } while(false);
        uint _2253 = _1083._m9.y;
        uint _2257 = _1083._m9.w;
        float _2298 = -_3349.y;
        float2 _2299 = float2(_3349.z, _2298);
        float2 _2308 = float2(_3349.x, -_3349.z);
        float2 _2317 = float2(_3349.x, _2298);
        float3 _2402 = (_143[_2253].sample(_152[_2257], _2299).xyz * 2.0) - float3(1.0);
        float3 _2417 = (_143[_2253].sample(_152[_2257], _2299, level(_3378)).xyz * 2.0) - float3(1.0);
        float3 _2432 = (_143[_2253].sample(_152[_2257], _2308).xyz * 2.0) - float3(1.0);
        float3 _2447 = (_143[_2253].sample(_152[_2257], _2308, level(_3378)).xyz * 2.0) - float3(1.0);
        float2 _2170 = (_2432.xy / float2(fast::max(_2432.z, 0.001000000047497451305389404296875))) - (_2447.xy / float2(fast::max(_2447.z, 0.001000000047497451305389404296875)));
        float3 _2462 = (_143[_2253].sample(_152[_2257], _2317).xyz * 2.0) - float3(1.0);
        float3 _2477 = (_143[_2253].sample(_152[_2257], _2317, level(_3378)).xyz * 2.0) - float3(1.0);
        _3379 = fast::normalize(_3377 + ((_3334 * (((float3(0.0, ((_2402.xy / float2(fast::max(_2402.z, 0.001000000047497451305389404296875))) - (_2417.xy / float2(fast::max(_2417.z, 0.001000000047497451305389404296875)))).yx) * _3338.x) + (float3(_2170.x, 0.0, _2170.y) * _3338.y)) + (float3((_2462.xy / float2(fast::max(_2462.z, 0.001000000047497451305389404296875))) - (_2477.xy / float2(fast::max(_2477.z, 0.001000000047497451305389404296875))), 0.0) * _3338.z))) * _3342));
    }
    else
    {
        _3379 = _3377;
    }
    float3 _3380;
    if (gl_FrontFacing)
    {
        _3380 = _3379;
    }
    else
    {
        _3380 = -_3379;
    }
    float4 _3381;
    do
    {
        if (_1083._m6.x == 4294967295u)
        {
            _3381 = float4(1.0);
            break;
        }
        uint _2496 = _1083._m6.x;
        uint _2500 = _1083._m8.x;
        _3381 = _143[_2496].sample(_152[_2500], in.m_161);
        break;
    } while(false);
    float _3421;
    if (_1091._m11 != 0u)
    {
        float _1200 = fwidth(_3388.w);
        float _1204 = fast::clamp(((_3388.w - _1083._m3.w) / fast::max(_1200, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
        if (_1204 <= 0.0)
        {
            discard_fragment();
        }
        _3421 = _1204;
    }
    else
    {
        if (_3388.w < _1083._m3.w)
        {
            discard_fragment();
        }
        _3421 = 1.0;
    }
    float _1224 = fast::clamp(_1083._m4.x * _3353.z, 0.0, 1.0);
    float _1232 = fast::clamp(_1083._m4.y * _3353.y, 0.04500000178813934326171875, 1.0);
    float _1236 = _1232 * _1232;
    float3 _1244 = fast::normalize(_1091._m1.xyz - in.m_1241);
    float3 _1253 = (_3388.xyz * _1091._m0.xyz) * (1.0 + (_1083._m4.w * (_3354.x - 1.0)));
    float3 _3416;
    if (_1091._m2.w != 0.0)
    {
        float _3397;
        do
        {
            if (_1091._m6 == 4294967295u)
            {
                _3397 = 1.0;
                break;
            }
            if (distance(in.m_1241, _1091._m1.xyz) > _1091._m9)
            {
                _3397 = 1.0;
                break;
            }
            float4 _2549 = _1091._m7 * float4(in.m_1241 + ((_2014 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1091._m8 * 1.5)), 1.0);
            float3 _2555 = _2549.xyz / float3(_2549.w);
            float2 _2560 = (_2555.xy * 0.5) + float2(0.5);
            bool _2563 = any(_2560 < float2(0.0));
            bool _2570;
            if (!_2563)
            {
                _2570 = any(_2560 > float2(1.0));
            }
            else
            {
                _2570 = _2563;
            }
            bool _2577;
            if (!_2570)
            {
                _2577 = _2555.z > 1.0;
            }
            else
            {
                _2577 = _2570;
            }
            if (_2577)
            {
                _3397 = 1.0;
                break;
            }
            float2 _2593 = float2(1.0) / float2(int2(_143[_1091._m6].get_width(), _143[_1091._m6].get_height()));
            int _3392;
            float _3393;
            _3393 = 0.0;
            _3392 = -1;
            float _3396;
            for (; _3392 <= 1; _3393 = _3396, _3392++)
            {
                _3396 = _3393;
                for (int _3394 = -1; _3394 <= 1; )
                {
                    _3396 += float(_2555.z <= _143[_1091._m6].sample(_152[_1091._m10], (_2560 + (float2(float(_3394), float(_3392)) * _2593))).x);
                    _3394++;
                    continue;
                }
            }
            _3397 = _3393 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3403;
        do
        {
            float _2664 = dot(_3380, _1091._m2.xyz);
            if (_2664 <= 0.0)
            {
                _3403 = float3(0.0);
                break;
            }
            float _2672 = fast::max(dot(_3380, _1244), 9.9999997473787516355514526367188e-05);
            float3 _2676 = fast::normalize(_1091._m2.xyz + _1244);
            float3 _2680 = mix(float3(0.039999999105930328369140625), _3388.xyz, float3(_1224));
            float3 _2729 = _2680 + ((float3(1.0) - _2680) * powr(1.0 - fast::max(dot(_1244, _2676), 0.0), 5.0));
            float _2690 = fast::max(dot(_3380, _2676), 0.0);
            float _2736 = _1236 * _1236;
            float _2743 = ((_2690 * _2690) * (_2736 - 1.0)) + 1.0;
            float _2763 = 1.0 - _2736;
            _3403 = ((((((float3(1.0) - _2729) * (1.0 - _1224)) * _3388.xyz) * float3(0.3183098733425140380859375)) + (_2729 * ((_2736 / ((3.1415927410125732421875 * _2743) * _2743)) * (0.5 / ((_2664 * sqrt(((_2672 * _2672) * _2763) + _2736)) + (_2672 * sqrt(((_2664 * _2664) * _2763) + _2736))))))) * (_1091._m3.xyz * _3397)) * _2664;
            break;
        } while(false);
        _3416 = _1253 + _3403;
    }
    else
    {
        _3416 = _1253;
    }
    uint2 _3413;
    if (_1091._m5 > 0u)
    {
        uint2 _1318 = min(uint2(gl_FragCoord.xy / _1091._m15), uint2(15u, 8u));
        float _1328 = dot(_1091._m14.xyz, in.m_1241) + _1091._m14.w;
        float _3410;
        if (_1091._m18 != 0u)
        {
            _3410 = log(fast::max(_1328, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3410 = _1328;
        }
        _3413 = _1073._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3410 * _1091._m16) - _1091._m17), 0.0, 23.0)) * 9u) + _1318.y) * 16u) + _1318.x];
    }
    else
    {
        _3413 = uint2(0u);
    }
    float3 _3414;
    _3414 = _3416;
    float3 _1470;
    for (uint _3411 = 0u; _3411 < _3413.y; _3414 = _1470, _3411++)
    {
        uint _1398 = _3413.x + _3411;
        _1402 _1414;
        _1414._m0 = _1073._m3->_m0._m4->_m0[_1073._m3->_m0._m13->_m0[_1398]]._m0;
        _1414._m1 = _1073._m3->_m0._m4->_m0[_1073._m3->_m0._m13->_m0[_1398]]._m1;
        float3 _1420 = _1414._m0.xyz - in.m_1241;
        float _1425 = fast::max(dot(_1420, _1420), 9.9999997473787516355514526367188e-05);
        float _1433 = _1425 / (_1414._m0.w * _1414._m0.w);
        float _1439 = fast::clamp(1.0 - (_1433 * _1433), 0.0, 1.0);
        float3 _1453 = _1420 * rsqrt(_1425);
        float3 _3434;
        do
        {
            float _2805 = dot(_3380, _1453);
            if (_2805 <= 0.0)
            {
                _3434 = float3(0.0);
                break;
            }
            float _2813 = fast::max(dot(_3380, _1244), 9.9999997473787516355514526367188e-05);
            float3 _2817 = fast::normalize(_1453 + _1244);
            float3 _2821 = mix(float3(0.039999999105930328369140625), _3388.xyz, float3(_1224));
            float3 _2870 = _2821 + ((float3(1.0) - _2821) * powr(1.0 - fast::max(dot(_1244, _2817), 0.0), 5.0));
            float _2831 = fast::max(dot(_3380, _2817), 0.0);
            float _2877 = _1236 * _1236;
            float _2884 = ((_2831 * _2831) * (_2877 - 1.0)) + 1.0;
            float _2904 = 1.0 - _2877;
            _3434 = ((((((float3(1.0) - _2870) * (1.0 - _1224)) * _3388.xyz) * float3(0.3183098733425140380859375)) + (_2870 * ((_2877 / ((3.1415927410125732421875 * _2884) * _2884)) * (0.5 / ((_2805 * sqrt(((_2813 * _2813) * _2904) + _2877)) + (_2813 * sqrt(((_2805 * _2805) * _2904) + _2877))))))) * (_1414._m1.xyz * ((_1439 * _1439) / _1425))) * _2805;
            break;
        } while(false);
        _1470 = _3414 + _3434;
    }
    out.m_1477 = float4(_3414 + (_1083._m3.xyz * _3381.xyz), _3421);
    return out;
}

