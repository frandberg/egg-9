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
struct _1085;
struct _1089;
struct _1091;
struct _1087;
struct _1090;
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

struct _1082
{
    float4x4 _m0;
    device _1085* _m1;
    device _1089* _m2;
    device _1091* _m3;
};

struct _1083
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _1085
{
    _1083 _m0[1];
};

struct _1087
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

struct _1089
{
    _1087 _m0[1];
};

struct _1090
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

struct _1091
{
    _1090 _m0;
};

struct _1389
{
    float4 _m0;
    float4 _m1;
};

constant float3x3 _3340 = {};
constant float3 _3344 = {};
constant float _3348 = {};
constant float4 _3440 = {};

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
    float4 m_1464 [[color(0)]];
};

struct main0_in
{
    float3 m_1228 [[user(locn0)]];
    float3 m_817 [[user(locn1)]];
    float4 m_828 [[user(locn2)]];
    float2 m_161 [[user(locn3)]];
    uint m_1098 [[user(locn4)]];
    float3 m_915 [[user(locn5)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _1082& _1093 [[buffer(2)]], bool gl_FrontFacing [[front_facing]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _143 {spvDescriptorSet0.m_143};
    spvDescriptorArray<sampler> _152 {spvDescriptorSet1.m_152};

    main0_out out = {};
    _113 _1103;
    _1103._m0 = _1093._m2->_m0[in.m_1098]._m0;
    _1103._m1[0] = _1093._m2->_m0[in.m_1098]._m1[0];
    _1103._m1[1] = _1093._m2->_m0[in.m_1098]._m1[1];
    _1103._m1[2] = _1093._m2->_m0[in.m_1098]._m1[2];
    _1103._m2 = _1093._m2->_m0[in.m_1098]._m2;
    _1103._m3 = _1093._m2->_m0[in.m_1098]._m3;
    _1103._m4 = _1093._m2->_m0[in.m_1098]._m4;
    _1103._m5 = _1093._m2->_m0[in.m_1098]._m5;
    _1103._m6 = _1093._m2->_m0[in.m_1098]._m6;
    _1103._m7 = _1093._m2->_m0[in.m_1098]._m7;
    _1103._m8 = _1093._m2->_m0[in.m_1098]._m8;
    _1103._m9 = _1093._m2->_m0[in.m_1098]._m9;
    _1103._m10 = _1093._m2->_m0[in.m_1098]._m10;
    _51 _1111;
    _1111._m0 = _1093._m3->_m0._m0;
    _1111._m1 = _1093._m3->_m0._m1;
    _1111._m2 = _1093._m3->_m0._m2;
    _1111._m3 = _1093._m3->_m0._m3;
    _1111._m5 = _1093._m3->_m0._m5;
    _1111._m6 = _1093._m3->_m0._m6;
    _1111._m7 = _1093._m3->_m0._m7;
    _1111._m8 = _1093._m3->_m0._m8;
    _1111._m9 = _1093._m3->_m0._m9;
    _1111._m10 = _1093._m3->_m0._m10;
    _1111._m11 = _1093._m3->_m0._m11;
    _1111._m14 = _1093._m3->_m0._m14;
    _1111._m15 = _1093._m3->_m0._m15;
    _1111._m16 = _1093._m3->_m0._m16;
    _1111._m17 = _1093._m3->_m0._m17;
    _1111._m18 = _1093._m3->_m0._m18;
    bool _1114 = _1103._m9.x != 4294967295u;
    bool _1121;
    if (!_1114)
    {
        _1121 = _1103._m9.y != 4294967295u;
    }
    else
    {
        _1121 = _1114;
    }
    float3x3 _3338;
    float3 _3342;
    float _3346;
    float _3350;
    float3 _3353;
    if (_1121)
    {
        float3 _1522 = dfdx(in.m_915);
        float3 _1524 = dfdy(in.m_915);
        float _1529 = fast::max(length(_1522), length(_1524));
        float2 _1531 = dfdx(in.m_161);
        float2 _1533 = dfdy(in.m_161);
        bool _1536 = _1103._m5.x != 4294967295u;
        uint _3331;
        if (_1536)
        {
            _3331 = _1103._m5.x;
        }
        else
        {
            _3331 = _1103._m5.z;
        }
        uint _3332;
        if (_1536)
        {
            _3332 = _1103._m7.x;
        }
        else
        {
            _3332 = _1103._m7.z;
        }
        float _3335;
        if (_3331 != 4294967295u)
        {
            uint _1561 = _3331;
            uint _1565 = _3332;
            float2 _1571 = float2(int2(_143[_1561].get_width(), _143[_1561].get_height()));
            _3335 = fast::max(_1529 / fast::max(fast::max(length(_1531 * _1571), length(_1533 * _1571)), 9.9999999392252902907785028219223e-09), _1529) * _1103._m10.x;
        }
        else
        {
            _3335 = 0.0;
        }
        float3x3 _1619 = float3x3(fast::normalize(_1103._m0[0].xyz), fast::normalize(_1103._m0[1].xyz), fast::normalize(_1103._m0[2].xyz));
        float3 _1623 = cross(_1522, _1524);
        float3 _3333;
        if (dot(_1623, _1623) > 0.0)
        {
            _3333 = abs(fast::normalize(_1623));
        }
        else
        {
            _3333 = abs(transpose(_1619) * fast::normalize(in.m_817));
        }
        float3 _1644 = _3333 * _3333;
        float3 _1647 = _1644 * _1644;
        _3353 = in.m_915 * _1103._m10.x;
        _3350 = _3335;
        _3346 = _1103._m10.y;
        _3342 = _1647 / float3((_1647.x + _1647.y) + _1647.z);
        _3338 = _1619;
    }
    else
    {
        _3353 = _3344;
        _3350 = _3348;
        _3346 = _3348;
        _3342 = _3344;
        _3338 = _3340;
    }
    float4 _3336;
    do
    {
        if (_1103._m5.x == 4294967295u)
        {
            _3336 = float4(1.0);
            break;
        }
        uint _1672 = _1103._m5.x;
        uint _1676 = _1103._m7.x;
        _3336 = _143[_1672].sample(_152[_1676], in.m_161);
        break;
    } while(false);
    float4 _1140 = _1103._m2 * _3336;
    float4 _3392;
    if (_1114)
    {
        float _3355;
        do
        {
            if (_3350 == 0.0)
            {
                _3355 = 32.0;
                break;
            }
            uint _1752 = _1103._m9.x;
            uint _1756 = _1103._m9.z;
            float2 _1762 = float2(int2(_143[_1752].get_width(), _143[_1752].get_height()));
            _3355 = fast::max(log2(_3350 * fast::max(_1762.x, _1762.y)), 0.0);
            break;
        } while(false);
        uint _1782 = _1103._m9.x;
        uint _1786 = _1103._m9.z;
        float _1827 = -_3353.y;
        float2 _1828 = float2(_3353.z, _1827);
        float2 _1837 = float2(_3353.x, -_3353.z);
        float2 _1846 = float2(_3353.x, _1827);
        float3 _1153 = _1140.xyz * mix(float3(1.0), (((_143[_1782].sample(_152[_1786], _1828) * _3342.x) + (_143[_1782].sample(_152[_1786], _1837) * _3342.y)) + (_143[_1782].sample(_152[_1786], _1846) * _3342.z)).xyz / fast::max((((_143[_1782].sample(_152[_1786], _1828, level(_3355)) * _3342.x) + (_143[_1782].sample(_152[_1786], _1837, level(_3355)) * _3342.y)) + (_143[_1782].sample(_152[_1786], _1846, level(_3355)) * _3342.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_3346));
        float4 _3257;
        _3257.x = _1153.x;
        _3257.y = _1153.y;
        _3257.z = _1153.z;
        _3392 = _3257;
    }
    else
    {
        _3392 = _1140;
    }
    float4 _3357;
    do
    {
        if (_1103._m5.y == 4294967295u)
        {
            _3357 = float4(1.0);
            break;
        }
        uint _1973 = _1103._m5.y;
        uint _1977 = _1103._m7.y;
        _3357 = _143[_1973].sample(_152[_1977], in.m_161);
        break;
    } while(false);
    float4 _3358;
    do
    {
        if (_1103._m5.w == 4294967295u)
        {
            _3358 = float4(1.0);
            break;
        }
        uint _1996 = _1103._m5.w;
        uint _2000 = _1103._m7.w;
        _3358 = _143[_1996].sample(_152[_2000], in.m_161);
        break;
    } while(false);
    float3 _2021 = fast::normalize(in.m_817);
    float3 _3381;
    if (_1103._m5.z != 4294967295u)
    {
        float3 _2035 = fast::normalize(in.m_828.xyz - (_2021 * dot(_2021, in.m_828.xyz)));
        float4 _3379;
        do
        {
            if (_1103._m5.z == 4294967295u)
            {
                _3379 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2106 = _1103._m5.z;
            uint _2110 = _1103._m7.z;
            _3379 = _143[_2106].sample(_152[_2110], in.m_161);
            break;
        } while(false);
        float3 _2050 = (_3379.xyz * 2.0) - float3(1.0);
        float2 _2055 = _2050.xy * _1103._m4.z;
        _3381 = fast::normalize(((_2035 * _2055.x) + ((cross(_2021, _2035) * in.m_828.w) * _2055.y)) + (_2021 * _2050.z));
    }
    else
    {
        _3381 = _2021;
    }
    float3 _3383;
    if (_1103._m9.y != 4294967295u)
    {
        float _3382;
        do
        {
            if (_3350 == 0.0)
            {
                _3382 = 32.0;
                break;
            }
            uint _2230 = _1103._m9.y;
            uint _2234 = _1103._m9.w;
            float2 _2240 = float2(int2(_143[_2230].get_width(), _143[_2230].get_height()));
            _3382 = fast::max(log2(_3350 * fast::max(_2240.x, _2240.y)), 0.0);
            break;
        } while(false);
        uint _2260 = _1103._m9.y;
        uint _2264 = _1103._m9.w;
        float _2305 = -_3353.y;
        float2 _2306 = float2(_3353.z, _2305);
        float2 _2315 = float2(_3353.x, -_3353.z);
        float2 _2324 = float2(_3353.x, _2305);
        float3 _2409 = (_143[_2260].sample(_152[_2264], _2306).xyz * 2.0) - float3(1.0);
        float3 _2424 = (_143[_2260].sample(_152[_2264], _2306, level(_3382)).xyz * 2.0) - float3(1.0);
        float3 _2439 = (_143[_2260].sample(_152[_2264], _2315).xyz * 2.0) - float3(1.0);
        float3 _2454 = (_143[_2260].sample(_152[_2264], _2315, level(_3382)).xyz * 2.0) - float3(1.0);
        float2 _2177 = (_2439.xy / float2(fast::max(_2439.z, 0.001000000047497451305389404296875))) - (_2454.xy / float2(fast::max(_2454.z, 0.001000000047497451305389404296875)));
        float3 _2469 = (_143[_2260].sample(_152[_2264], _2324).xyz * 2.0) - float3(1.0);
        float3 _2484 = (_143[_2260].sample(_152[_2264], _2324, level(_3382)).xyz * 2.0) - float3(1.0);
        _3383 = fast::normalize(_3381 + ((_3338 * (((float3(0.0, ((_2409.xy / float2(fast::max(_2409.z, 0.001000000047497451305389404296875))) - (_2424.xy / float2(fast::max(_2424.z, 0.001000000047497451305389404296875)))).yx) * _3342.x) + (float3(_2177.x, 0.0, _2177.y) * _3342.y)) + (float3((_2469.xy / float2(fast::max(_2469.z, 0.001000000047497451305389404296875))) - (_2484.xy / float2(fast::max(_2484.z, 0.001000000047497451305389404296875))), 0.0) * _3342.z))) * _3346));
    }
    else
    {
        _3383 = _3381;
    }
    float3 _3384;
    if (gl_FrontFacing)
    {
        _3384 = _3383;
    }
    else
    {
        _3384 = -_3383;
    }
    float4 _3385;
    do
    {
        if (_1103._m6.x == 4294967295u)
        {
            _3385 = float4(1.0);
            break;
        }
        uint _2503 = _1103._m6.x;
        uint _2507 = _1103._m8.x;
        _3385 = _143[_2503].sample(_152[_2507], in.m_161);
        break;
    } while(false);
    float _1211 = fast::clamp(_1103._m4.x * _3357.z, 0.0, 1.0);
    float _1219 = fast::clamp(_1103._m4.y * _3357.y, 0.04500000178813934326171875, 1.0);
    float _1223 = _1219 * _1219;
    float3 _1231 = fast::normalize(_1111._m1.xyz - in.m_1228);
    float3 _1240 = (_3392.xyz * _1111._m0.xyz) * (1.0 + (_1103._m4.w * (_3358.x - 1.0)));
    float3 _3419;
    if (_1111._m2.w != 0.0)
    {
        float _3400;
        do
        {
            if (_1111._m6 == 4294967295u)
            {
                _3400 = 1.0;
                break;
            }
            if (distance(in.m_1228, _1111._m1.xyz) > _1111._m9)
            {
                _3400 = 1.0;
                break;
            }
            float4 _2556 = _1111._m7 * float4(in.m_1228 + ((_2021 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1111._m8 * 1.5)), 1.0);
            float3 _2562 = _2556.xyz / float3(_2556.w);
            float2 _2567 = (_2562.xy * 0.5) + float2(0.5);
            bool _2570 = any(_2567 < float2(0.0));
            bool _2577;
            if (!_2570)
            {
                _2577 = any(_2567 > float2(1.0));
            }
            else
            {
                _2577 = _2570;
            }
            bool _2584;
            if (!_2577)
            {
                _2584 = _2562.z > 1.0;
            }
            else
            {
                _2584 = _2577;
            }
            if (_2584)
            {
                _3400 = 1.0;
                break;
            }
            float2 _2600 = float2(1.0) / float2(int2(_143[_1111._m6].get_width(), _143[_1111._m6].get_height()));
            int _3395;
            float _3396;
            _3396 = 0.0;
            _3395 = -1;
            float _3399;
            for (; _3395 <= 1; _3396 = _3399, _3395++)
            {
                _3399 = _3396;
                for (int _3397 = -1; _3397 <= 1; )
                {
                    _3399 += float(_2562.z <= _143[_1111._m6].sample(_152[_1111._m10], (_2567 + (float2(float(_3397), float(_3395)) * _2600))).x);
                    _3397++;
                    continue;
                }
            }
            _3400 = _3396 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3406;
        do
        {
            float _2671 = dot(_3384, _1111._m2.xyz);
            if (_2671 <= 0.0)
            {
                _3406 = float3(0.0);
                break;
            }
            float _2679 = fast::max(dot(_3384, _1231), 9.9999997473787516355514526367188e-05);
            float3 _2683 = fast::normalize(_1111._m2.xyz + _1231);
            float3 _2687 = mix(float3(0.039999999105930328369140625), _3392.xyz, float3(_1211));
            float3 _2736 = _2687 + ((float3(1.0) - _2687) * powr(1.0 - fast::max(dot(_1231, _2683), 0.0), 5.0));
            float _2697 = fast::max(dot(_3384, _2683), 0.0);
            float _2743 = _1223 * _1223;
            float _2750 = ((_2697 * _2697) * (_2743 - 1.0)) + 1.0;
            float _2770 = 1.0 - _2743;
            _3406 = ((((((float3(1.0) - _2736) * (1.0 - _1211)) * _3392.xyz) * float3(0.3183098733425140380859375)) + (_2736 * ((_2743 / ((3.1415927410125732421875 * _2750) * _2750)) * (0.5 / ((_2671 * sqrt(((_2679 * _2679) * _2770) + _2743)) + (_2679 * sqrt(((_2671 * _2671) * _2770) + _2743))))))) * (_1111._m3.xyz * _3400)) * _2671;
            break;
        } while(false);
        _3419 = _1240 + _3406;
    }
    else
    {
        _3419 = _1240;
    }
    uint2 _3416;
    if (_1111._m5 > 0u)
    {
        uint2 _1305 = min(uint2(gl_FragCoord.xy / _1111._m15), uint2(15u, 8u));
        float _1315 = dot(_1111._m14.xyz, in.m_1228) + _1111._m14.w;
        float _3413;
        if (_1111._m18 != 0u)
        {
            _3413 = log(fast::max(_1315, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3413 = _1315;
        }
        _3416 = _1093._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3413 * _1111._m16) - _1111._m17), 0.0, 23.0)) * 9u) + _1305.y) * 16u) + _1305.x];
    }
    else
    {
        _3416 = uint2(0u);
    }
    float3 _3417;
    _3417 = _3419;
    float3 _1457;
    for (uint _3414 = 0u; _3414 < _3416.y; _3417 = _1457, _3414++)
    {
        uint _1385 = _3416.x + _3414;
        _1389 _1401;
        _1401._m0 = _1093._m3->_m0._m4->_m0[_1093._m3->_m0._m13->_m0[_1385]]._m0;
        _1401._m1 = _1093._m3->_m0._m4->_m0[_1093._m3->_m0._m13->_m0[_1385]]._m1;
        float3 _1407 = _1401._m0.xyz - in.m_1228;
        float _1412 = fast::max(dot(_1407, _1407), 9.9999997473787516355514526367188e-05);
        float _1420 = _1412 / (_1401._m0.w * _1401._m0.w);
        float _1426 = fast::clamp(1.0 - (_1420 * _1420), 0.0, 1.0);
        float3 _1440 = _1407 * rsqrt(_1412);
        float3 _3426;
        do
        {
            float _2812 = dot(_3384, _1440);
            if (_2812 <= 0.0)
            {
                _3426 = float3(0.0);
                break;
            }
            float _2820 = fast::max(dot(_3384, _1231), 9.9999997473787516355514526367188e-05);
            float3 _2824 = fast::normalize(_1440 + _1231);
            float3 _2828 = mix(float3(0.039999999105930328369140625), _3392.xyz, float3(_1211));
            float3 _2877 = _2828 + ((float3(1.0) - _2828) * powr(1.0 - fast::max(dot(_1231, _2824), 0.0), 5.0));
            float _2838 = fast::max(dot(_3384, _2824), 0.0);
            float _2884 = _1223 * _1223;
            float _2891 = ((_2838 * _2838) * (_2884 - 1.0)) + 1.0;
            float _2911 = 1.0 - _2884;
            _3426 = ((((((float3(1.0) - _2877) * (1.0 - _1211)) * _3392.xyz) * float3(0.3183098733425140380859375)) + (_2877 * ((_2884 / ((3.1415927410125732421875 * _2891) * _2891)) * (0.5 / ((_2812 * sqrt(((_2820 * _2820) * _2911) + _2884)) + (_2820 * sqrt(((_2812 * _2812) * _2911) + _2884))))))) * (_1401._m1.xyz * ((_1426 * _1426) / _1412))) * _2812;
            break;
        } while(false);
        _1457 = _3417 + _3426;
    }
    out.m_1464 = float4(_3417 + (_1103._m3.xyz * _3385.xyz), 1.0);
    return out;
}

