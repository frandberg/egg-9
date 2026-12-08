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

struct _1369
{
    float4 _m0;
    float4 _m1;
};

constant float3x3 _3298 = {};
constant float3 _3302 = {};
constant float _3306 = {};
constant float4 _3398 = {};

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
    float4 m_1444 [[color(0)]];
};

struct main0_in
{
    float3 m_1208 [[user(locn0)]];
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
    float3x3 _3296;
    float3 _3300;
    float _3304;
    float _3308;
    float3 _3311;
    if (_1101)
    {
        float3 _1498 = dfdx(in.m_915);
        float3 _1501 = dfdy(in.m_915);
        float _1503 = fast::max(length(_1498), length(_1501));
        float2 _1505 = dfdx(in.m_161);
        float2 _1507 = dfdy(in.m_161);
        bool _1510 = _1083._m5.x != 4294967295u;
        uint _3291;
        if (_1510)
        {
            _3291 = _1083._m5.x;
        }
        else
        {
            _3291 = _1083._m5.z;
        }
        uint _3292;
        if (_1510)
        {
            _3292 = _1083._m7.x;
        }
        else
        {
            _3292 = _1083._m7.z;
        }
        float _3293;
        if (_3291 != 4294967295u)
        {
            uint _1535 = _3291;
            uint _1539 = _3292;
            float2 _1545 = float2(int2(_143[_1535].get_width(), _143[_1535].get_height()));
            _3293 = fast::max(_1503 / fast::max(fast::max(length(_1505 * _1545), length(_1507 * _1545)), 9.9999999392252902907785028219223e-09), _1503) * _1083._m10.x;
        }
        else
        {
            _3293 = 0.0;
        }
        float3x3 _1593 = float3x3(fast::normalize(_1083._m0[0].xyz), fast::normalize(_1083._m0[1].xyz), fast::normalize(_1083._m0[2].xyz));
        float3 _1601 = abs(transpose(_1593) * fast::normalize(in.m_817));
        float3 _1604 = _1601 * _1601;
        float3 _1607 = _1604 * _1604;
        _3311 = in.m_915 * _1083._m10.x;
        _3308 = _3293;
        _3304 = _1083._m10.y;
        _3300 = _1607 / float3((_1607.x + _1607.y) + _1607.z);
        _3296 = _1593;
    }
    else
    {
        _3311 = _3302;
        _3308 = _3306;
        _3304 = _3306;
        _3300 = _3302;
        _3296 = _3298;
    }
    float4 _3294;
    do
    {
        if (_1083._m5.x == 4294967295u)
        {
            _3294 = float4(1.0);
            break;
        }
        uint _1632 = _1083._m5.x;
        uint _1636 = _1083._m7.x;
        _3294 = _143[_1632].sample(_152[_1636], in.m_161);
        break;
    } while(false);
    float4 _1120 = _1083._m2 * _3294;
    float4 _3350;
    if (_1094)
    {
        float _3313;
        do
        {
            if (_3308 == 0.0)
            {
                _3313 = 32.0;
                break;
            }
            uint _1712 = _1083._m9.x;
            uint _1716 = _1083._m9.z;
            float2 _1722 = float2(int2(_143[_1712].get_width(), _143[_1712].get_height()));
            _3313 = fast::max(log2(_3308 * fast::max(_1722.x, _1722.y)), 0.0);
            break;
        } while(false);
        uint _1742 = _1083._m9.x;
        uint _1746 = _1083._m9.z;
        float _1787 = -_3311.y;
        float2 _1788 = float2(_3311.z, _1787);
        float2 _1797 = float2(_3311.x, -_3311.z);
        float2 _1806 = float2(_3311.x, _1787);
        float3 _1133 = _1120.xyz * mix(float3(1.0), (((_143[_1742].sample(_152[_1746], _1788) * _3300.x) + (_143[_1742].sample(_152[_1746], _1797) * _3300.y)) + (_143[_1742].sample(_152[_1746], _1806) * _3300.z)).xyz / fast::max((((_143[_1742].sample(_152[_1746], _1788, level(_3313)) * _3300.x) + (_143[_1742].sample(_152[_1746], _1797, level(_3313)) * _3300.y)) + (_143[_1742].sample(_152[_1746], _1806, level(_3313)) * _3300.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_3304));
        float4 _3217;
        _3217.x = _1133.x;
        _3217.y = _1133.y;
        _3217.z = _1133.z;
        _3350 = _3217;
    }
    else
    {
        _3350 = _1120;
    }
    float4 _3315;
    do
    {
        if (_1083._m5.y == 4294967295u)
        {
            _3315 = float4(1.0);
            break;
        }
        uint _1933 = _1083._m5.y;
        uint _1937 = _1083._m7.y;
        _3315 = _143[_1933].sample(_152[_1937], in.m_161);
        break;
    } while(false);
    float4 _3316;
    do
    {
        if (_1083._m5.w == 4294967295u)
        {
            _3316 = float4(1.0);
            break;
        }
        uint _1956 = _1083._m5.w;
        uint _1960 = _1083._m7.w;
        _3316 = _143[_1956].sample(_152[_1960], in.m_161);
        break;
    } while(false);
    float3 _1981 = fast::normalize(in.m_817);
    float3 _3339;
    if (_1083._m5.z != 4294967295u)
    {
        float3 _1995 = fast::normalize(in.m_828.xyz - (_1981 * dot(_1981, in.m_828.xyz)));
        float4 _3337;
        do
        {
            if (_1083._m5.z == 4294967295u)
            {
                _3337 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2066 = _1083._m5.z;
            uint _2070 = _1083._m7.z;
            _3337 = _143[_2066].sample(_152[_2070], in.m_161);
            break;
        } while(false);
        float3 _2010 = (_3337.xyz * 2.0) - float3(1.0);
        float2 _2015 = _2010.xy * _1083._m4.z;
        _3339 = fast::normalize(((_1995 * _2015.x) + ((cross(_1981, _1995) * in.m_828.w) * _2015.y)) + (_1981 * _2010.z));
    }
    else
    {
        _3339 = _1981;
    }
    float3 _3341;
    if (_1083._m9.y != 4294967295u)
    {
        float _3340;
        do
        {
            if (_3308 == 0.0)
            {
                _3340 = 32.0;
                break;
            }
            uint _2190 = _1083._m9.y;
            uint _2194 = _1083._m9.w;
            float2 _2200 = float2(int2(_143[_2190].get_width(), _143[_2190].get_height()));
            _3340 = fast::max(log2(_3308 * fast::max(_2200.x, _2200.y)), 0.0);
            break;
        } while(false);
        uint _2220 = _1083._m9.y;
        uint _2224 = _1083._m9.w;
        float _2265 = -_3311.y;
        float2 _2266 = float2(_3311.z, _2265);
        float2 _2275 = float2(_3311.x, -_3311.z);
        float2 _2284 = float2(_3311.x, _2265);
        float3 _2369 = (_143[_2220].sample(_152[_2224], _2266).xyz * 2.0) - float3(1.0);
        float3 _2384 = (_143[_2220].sample(_152[_2224], _2266, level(_3340)).xyz * 2.0) - float3(1.0);
        float3 _2399 = (_143[_2220].sample(_152[_2224], _2275).xyz * 2.0) - float3(1.0);
        float3 _2414 = (_143[_2220].sample(_152[_2224], _2275, level(_3340)).xyz * 2.0) - float3(1.0);
        float2 _2137 = (_2399.xy / float2(fast::max(_2399.z, 0.001000000047497451305389404296875))) - (_2414.xy / float2(fast::max(_2414.z, 0.001000000047497451305389404296875)));
        float3 _2429 = (_143[_2220].sample(_152[_2224], _2284).xyz * 2.0) - float3(1.0);
        float3 _2444 = (_143[_2220].sample(_152[_2224], _2284, level(_3340)).xyz * 2.0) - float3(1.0);
        _3341 = fast::normalize(_3339 + ((_3296 * (((float3(0.0, ((_2369.xy / float2(fast::max(_2369.z, 0.001000000047497451305389404296875))) - (_2384.xy / float2(fast::max(_2384.z, 0.001000000047497451305389404296875)))).yx) * _3300.x) + (float3(_2137.x, 0.0, _2137.y) * _3300.y)) + (float3((_2429.xy / float2(fast::max(_2429.z, 0.001000000047497451305389404296875))) - (_2444.xy / float2(fast::max(_2444.z, 0.001000000047497451305389404296875))), 0.0) * _3300.z))) * _3304));
    }
    else
    {
        _3341 = _3339;
    }
    float3 _3342;
    if (gl_FrontFacing)
    {
        _3342 = _3341;
    }
    else
    {
        _3342 = -_3341;
    }
    float4 _3343;
    do
    {
        if (_1083._m6.x == 4294967295u)
        {
            _3343 = float4(1.0);
            break;
        }
        uint _2463 = _1083._m6.x;
        uint _2467 = _1083._m8.x;
        _3343 = _143[_2463].sample(_152[_2467], in.m_161);
        break;
    } while(false);
    float _1191 = fast::clamp(_1083._m4.x * _3315.z, 0.0, 1.0);
    float _1199 = fast::clamp(_1083._m4.y * _3315.y, 0.04500000178813934326171875, 1.0);
    float _1203 = _1199 * _1199;
    float3 _1211 = fast::normalize(_1091._m1.xyz - in.m_1208);
    float3 _1220 = (_3350.xyz * _1091._m0.xyz) * (1.0 + (_1083._m4.w * (_3316.x - 1.0)));
    float3 _3377;
    if (_1091._m2.w != 0.0)
    {
        float _3358;
        do
        {
            if (_1091._m6 == 4294967295u)
            {
                _3358 = 1.0;
                break;
            }
            if (distance(in.m_1208, _1091._m1.xyz) > _1091._m9)
            {
                _3358 = 1.0;
                break;
            }
            float4 _2516 = _1091._m7 * float4(in.m_1208 + ((_1981 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1091._m8 * 1.5)), 1.0);
            float3 _2522 = _2516.xyz / float3(_2516.w);
            float2 _2527 = (_2522.xy * 0.5) + float2(0.5);
            bool _2530 = any(_2527 < float2(0.0));
            bool _2537;
            if (!_2530)
            {
                _2537 = any(_2527 > float2(1.0));
            }
            else
            {
                _2537 = _2530;
            }
            bool _2544;
            if (!_2537)
            {
                _2544 = _2522.z > 1.0;
            }
            else
            {
                _2544 = _2537;
            }
            if (_2544)
            {
                _3358 = 1.0;
                break;
            }
            float2 _2560 = float2(1.0) / float2(int2(_143[_1091._m6].get_width(), _143[_1091._m6].get_height()));
            int _3353;
            float _3354;
            _3354 = 0.0;
            _3353 = -1;
            float _3357;
            for (; _3353 <= 1; _3354 = _3357, _3353++)
            {
                _3357 = _3354;
                for (int _3355 = -1; _3355 <= 1; )
                {
                    _3357 += float(_2522.z <= _143[_1091._m6].sample(_152[_1091._m10], (_2527 + (float2(float(_3355), float(_3353)) * _2560))).x);
                    _3355++;
                    continue;
                }
            }
            _3358 = _3354 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3364;
        do
        {
            float _2631 = dot(_3342, _1091._m2.xyz);
            if (_2631 <= 0.0)
            {
                _3364 = float3(0.0);
                break;
            }
            float _2639 = fast::max(dot(_3342, _1211), 9.9999997473787516355514526367188e-05);
            float3 _2643 = fast::normalize(_1091._m2.xyz + _1211);
            float3 _2647 = mix(float3(0.039999999105930328369140625), _3350.xyz, float3(_1191));
            float3 _2696 = _2647 + ((float3(1.0) - _2647) * powr(1.0 - fast::max(dot(_1211, _2643), 0.0), 5.0));
            float _2657 = fast::max(dot(_3342, _2643), 0.0);
            float _2703 = _1203 * _1203;
            float _2710 = ((_2657 * _2657) * (_2703 - 1.0)) + 1.0;
            float _2730 = 1.0 - _2703;
            _3364 = ((((((float3(1.0) - _2696) * (1.0 - _1191)) * _3350.xyz) * float3(0.3183098733425140380859375)) + (_2696 * ((_2703 / ((3.1415927410125732421875 * _2710) * _2710)) * (0.5 / ((_2631 * sqrt(((_2639 * _2639) * _2730) + _2703)) + (_2639 * sqrt(((_2631 * _2631) * _2730) + _2703))))))) * (_1091._m3.xyz * _3358)) * _2631;
            break;
        } while(false);
        _3377 = _1220 + _3364;
    }
    else
    {
        _3377 = _1220;
    }
    uint2 _3374;
    if (_1091._m5 > 0u)
    {
        uint2 _1285 = min(uint2(gl_FragCoord.xy / _1091._m15), uint2(15u, 8u));
        float _1295 = dot(_1091._m14.xyz, in.m_1208) + _1091._m14.w;
        float _3371;
        if (_1091._m18 != 0u)
        {
            _3371 = log(fast::max(_1295, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3371 = _1295;
        }
        _3374 = _1073._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3371 * _1091._m16) - _1091._m17), 0.0, 23.0)) * 9u) + _1285.y) * 16u) + _1285.x];
    }
    else
    {
        _3374 = uint2(0u);
    }
    float3 _3375;
    _3375 = _3377;
    float3 _1437;
    for (uint _3372 = 0u; _3372 < _3374.y; _3375 = _1437, _3372++)
    {
        uint _1365 = _3374.x + _3372;
        _1369 _1381;
        _1381._m0 = _1073._m3->_m0._m4->_m0[_1073._m3->_m0._m13->_m0[_1365]]._m0;
        _1381._m1 = _1073._m3->_m0._m4->_m0[_1073._m3->_m0._m13->_m0[_1365]]._m1;
        float3 _1387 = _1381._m0.xyz - in.m_1208;
        float _1392 = fast::max(dot(_1387, _1387), 9.9999997473787516355514526367188e-05);
        float _1400 = _1392 / (_1381._m0.w * _1381._m0.w);
        float _1406 = fast::clamp(1.0 - (_1400 * _1400), 0.0, 1.0);
        float3 _1420 = _1387 * rsqrt(_1392);
        float3 _3384;
        do
        {
            float _2772 = dot(_3342, _1420);
            if (_2772 <= 0.0)
            {
                _3384 = float3(0.0);
                break;
            }
            float _2780 = fast::max(dot(_3342, _1211), 9.9999997473787516355514526367188e-05);
            float3 _2784 = fast::normalize(_1420 + _1211);
            float3 _2788 = mix(float3(0.039999999105930328369140625), _3350.xyz, float3(_1191));
            float3 _2837 = _2788 + ((float3(1.0) - _2788) * powr(1.0 - fast::max(dot(_1211, _2784), 0.0), 5.0));
            float _2798 = fast::max(dot(_3342, _2784), 0.0);
            float _2844 = _1203 * _1203;
            float _2851 = ((_2798 * _2798) * (_2844 - 1.0)) + 1.0;
            float _2871 = 1.0 - _2844;
            _3384 = ((((((float3(1.0) - _2837) * (1.0 - _1191)) * _3350.xyz) * float3(0.3183098733425140380859375)) + (_2837 * ((_2844 / ((3.1415927410125732421875 * _2851) * _2851)) * (0.5 / ((_2772 * sqrt(((_2780 * _2780) * _2871) + _2844)) + (_2780 * sqrt(((_2772 * _2772) * _2871) + _2844))))))) * (_1381._m1.xyz * ((_1406 * _1406) / _1392))) * _2772;
            break;
        } while(false);
        _1437 = _3375 + _3384;
    }
    out.m_1444 = float4(_3375 + (_1083._m3.xyz * _3343.xyz), 1.0);
    return out;
}

