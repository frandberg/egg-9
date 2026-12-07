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
struct _1109;
struct _1113;
struct _1115;
struct _1111;
struct _1114;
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

struct _102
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

struct _1106
{
    float4x4 _m0;
    device _1109* _m1;
    device _1113* _m2;
    device _1115* _m3;
};

struct _1107
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _1109
{
    _1107 _m0[1];
};

struct _1111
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

struct _1113
{
    _1111 _m0[1];
};

struct _1114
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

struct _1115
{
    _1114 _m0;
};

struct _1395
{
    float4 _m0;
    float4 _m1;
};

constant float4 _3423 = {};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_135 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_144 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_1482 [[color(0)]];
};

struct main0_in
{
    float3 m_1220 [[user(locn0)]];
    float3 m_857 [[user(locn1)]];
    float4 m_868 [[user(locn2)]];
    float2 m_153 [[user(locn3)]];
    uint m_1122 [[user(locn4)]];
    float3 m_955 [[user(locn5)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _1106& _1117 [[buffer(2)]], bool gl_FrontFacing [[front_facing]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _135 {spvDescriptorSet0.m_135};
    spvDescriptorArray<sampler> _144 {spvDescriptorSet1.m_144};

    main0_out out = {};
    _102 _1127;
    _1127._m0 = _1117._m2->_m0[in.m_1122]._m0;
    _1127._m1[0] = _1117._m2->_m0[in.m_1122]._m1[0];
    _1127._m1[1] = _1117._m2->_m0[in.m_1122]._m1[1];
    _1127._m1[2] = _1117._m2->_m0[in.m_1122]._m1[2];
    _1127._m2 = _1117._m2->_m0[in.m_1122]._m2;
    _1127._m3 = _1117._m2->_m0[in.m_1122]._m3;
    _1127._m4 = _1117._m2->_m0[in.m_1122]._m4;
    _1127._m5 = _1117._m2->_m0[in.m_1122]._m5;
    _1127._m6 = _1117._m2->_m0[in.m_1122]._m6;
    _1127._m7 = _1117._m2->_m0[in.m_1122]._m7;
    _1127._m8 = _1117._m2->_m0[in.m_1122]._m8;
    _1127._m9 = _1117._m2->_m0[in.m_1122]._m9;
    _1127._m10 = _1117._m2->_m0[in.m_1122]._m10;
    _51 _1135;
    _1135._m0 = _1117._m3->_m0._m0;
    _1135._m1 = _1117._m3->_m0._m1;
    _1135._m2 = _1117._m3->_m0._m2;
    _1135._m3 = _1117._m3->_m0._m3;
    _1135._m5 = _1117._m3->_m0._m5;
    _1135._m6 = _1117._m3->_m0._m6;
    _1135._m7 = _1117._m3->_m0._m7;
    _1135._m8 = _1117._m3->_m0._m8;
    _1135._m9 = _1117._m3->_m0._m9;
    _1135._m10 = _1117._m3->_m0._m10;
    _1135._m11 = _1117._m3->_m0._m11;
    _1135._m14 = _1117._m3->_m0._m14;
    _1135._m15 = _1117._m3->_m0._m15;
    _1135._m16 = _1117._m3->_m0._m16;
    _1135._m17 = _1117._m3->_m0._m17;
    _1135._m18 = _1117._m3->_m0._m18;
    float3 _1530 = dfdx(in.m_955);
    float3 _1532 = dfdy(in.m_955);
    float2 _1534 = dfdx(in.m_153);
    float2 _1536 = dfdy(in.m_153);
    bool _1539 = _1127._m5.x != 4294967295u;
    uint _3345;
    if (_1539)
    {
        _3345 = _1127._m5.x;
    }
    else
    {
        _3345 = _1127._m5.z;
    }
    uint _3346;
    if (_1539)
    {
        _3346 = _1127._m7.x;
    }
    else
    {
        _3346 = _1127._m7.z;
    }
    float _1562 = fast::clamp(_1127._m10.y, 0.0, 1.0);
    float _3347;
    float _3348;
    if (_3345 != 4294967295u)
    {
        uint _1568 = _3345;
        uint _1572 = _3346;
        float2 _1578 = float2(int2(_135[_1568].get_width(), _135[_1568].get_height()));
        float _1595 = fast::max(fast::max(length(_1534 * _1578), length(_1536 * _1578)), 9.9999999392252902907785028219223e-09);
        _3348 = fast::max(length(_1530), length(_1532)) / _1595;
        _3347 = _1562 * fast::clamp(-log2(_1595), 0.0, 1.0);
    }
    else
    {
        _3348 = 0.0;
        _3347 = _1562;
    }
    float3x3 _1632 = float3x3(fast::normalize(_1127._m0[0].xyz), fast::normalize(_1127._m0[1].xyz), fast::normalize(_1127._m0[2].xyz));
    float3 _1638 = fast::normalize(in.m_857);
    float3 _1640 = abs(transpose(_1632) * _1638);
    float3 _1643 = _1640 * _1640;
    float3 _1646 = _1643 * _1643;
    float3 _1657 = _1646 / float3((_1646.x + _1646.y) + _1646.z);
    float3 _1144 = in.m_955 * _1127._m10.x;
    float4 _3349;
    do
    {
        if (_1127._m5.x == 4294967295u)
        {
            _3349 = float4(1.0);
            break;
        }
        uint _1671 = _1127._m5.x;
        uint _1675 = _1127._m7.x;
        _3349 = _135[_1671].sample(_144[_1675], in.m_153);
        break;
    } while(false);
    float4 _1157 = _1127._m2 * _3349;
    float4 _3373;
    if (_1127._m9.x != 4294967295u)
    {
        uint _1708 = _1127._m9.x;
        uint _1712 = _1127._m9.z;
        float2 _1718 = float2(int2(_135[_1708].get_width(), _135[_1708].get_height()));
        float _3350;
        do
        {
            if (_3348 == 0.0)
            {
                _3350 = 32.0;
                break;
            }
            _3350 = fast::max(log2((_3348 * _1127._m10.x) * fast::max(_1718.x, _1718.y)), 0.0);
            break;
        } while(false);
        float _1876 = _1144.z;
        float _1879 = -_1144.y;
        float2 _1880 = float2(_1876, _1879);
        float4 _1793 = _135[_1708].sample(_144[_1712], _1880);
        float _1885 = _1144.x;
        float2 _1889 = float2(_1885, -_1876);
        float4 _1805 = _135[_1708].sample(_144[_1712], _1889);
        float2 _1898 = float2(_1885, _1879);
        float4 _1817 = _135[_1708].sample(_144[_1712], _1898);
        float _1861 = _1657.x;
        float _1865 = _1657.y;
        float _1870 = _1657.z;
        float4 _3354;
        float4 _3355;
        float4 _3356;
        if (_3350 < 0.0)
        {
            _3356 = _135[_1708].sample(_144[_1712], _1898);
            _3355 = _135[_1708].sample(_144[_1712], _1889);
            _3354 = _135[_1708].sample(_144[_1712], _1880);
        }
        else
        {
            _3356 = _135[_1708].sample(_144[_1712], _1898, level(_3350));
            _3355 = _135[_1708].sample(_144[_1712], _1889, level(_3350));
            _3354 = _135[_1708].sample(_144[_1712], _1880, level(_3350));
        }
        float3 _1172 = _1157.xyz * mix(float3(1.0), (((_1793 * _1861) + (_1805 * _1865)) + (_1817 * _1870)).xyz / fast::max((((_3354 * _1861) + (_3355 * _1865)) + (_3356 * _1870)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_3347));
        float4 _3274;
        _3274.x = _1172.x;
        _3274.y = _1172.y;
        _3274.z = _1172.z;
        _3373 = _3274;
    }
    else
    {
        _3373 = _1157;
    }
    float4 _3360;
    do
    {
        if (_1127._m5.y == 4294967295u)
        {
            _3360 = float4(1.0);
            break;
        }
        uint _2097 = _1127._m5.y;
        uint _2101 = _1127._m7.y;
        _3360 = _135[_2097].sample(_144[_2101], in.m_153);
        break;
    } while(false);
    float _1195 = fast::clamp(_1127._m4.x * _3360.z, 0.0, 1.0);
    float _1203 = fast::clamp(_1127._m4.y * _3360.y, 0.04500000178813934326171875, 1.0);
    float _1207 = _1203 * _1203;
    float3 _3363;
    if (_1127._m5.z != 4294967295u)
    {
        float3 _2137 = fast::normalize(in.m_868.xyz - (_1638 * dot(_1638, in.m_868.xyz)));
        float4 _3361;
        do
        {
            if (_1127._m5.z == 4294967295u)
            {
                _3361 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2209 = _1127._m5.z;
            uint _2213 = _1127._m7.z;
            _3361 = _135[_2209].sample(_144[_2213], in.m_153);
            break;
        } while(false);
        float3 _2152 = (_3361.xyz * 2.0) - float3(1.0);
        float2 _2157 = _2152.xy * _1127._m4.z;
        _3363 = fast::normalize(((_2137 * _2157.x) + ((cross(_1638, _2137) * in.m_868.w) * _2157.y)) + (_1638 * _2152.z));
    }
    else
    {
        _3363 = _1638;
    }
    float3 _3365;
    if (_1127._m9.y != 4294967295u)
    {
        uint _2250 = _1127._m9.y;
        uint _2254 = _1127._m9.w;
        float2 _2260 = float2(int2(_135[_2250].get_width(), _135[_2250].get_height()));
        float _3364;
        do
        {
            if (_3348 == 0.0)
            {
                _3364 = 32.0;
                break;
            }
            _3364 = fast::max(log2((_3348 * _1127._m10.x) * fast::max(_2260.x, _2260.y)), 0.0);
            break;
        } while(false);
        float _2412 = _1144.z;
        float _2415 = -_1144.y;
        float2 _2416 = float2(_2412, _2415);
        float3 _2425 = (_135[_2250].sample(_144[_2254], _2416, level(_3364)).xyz * 2.0) - float3(1.0);
        float _2436 = _1144.x;
        float2 _2440 = float2(_2436, -_2412);
        float3 _2449 = (_135[_2250].sample(_144[_2254], _2440, level(_3364)).xyz * 2.0) - float3(1.0);
        float2 _2464 = float2(_2436, _2415);
        float3 _2473 = (_135[_2250].sample(_144[_2254], _2464, level(_3364)).xyz * 2.0) - float3(1.0);
        float3 _2497 = (_135[_2250].sample(_144[_2254], _2416).xyz * 2.0) - float3(1.0);
        float3 _2521 = (_135[_2250].sample(_144[_2254], _2440).xyz * 2.0) - float3(1.0);
        float2 _2336 = (_2521.xy / float2(fast::max(_2521.z, 0.001000000047497451305389404296875))) - (_2449.xy / float2(fast::max(_2449.z, 0.001000000047497451305389404296875)));
        float3 _2545 = (_135[_2250].sample(_144[_2254], _2464).xyz * 2.0) - float3(1.0);
        _3365 = fast::normalize(_3363 + ((_1632 * (((float3(0.0, ((_2497.xy / float2(fast::max(_2497.z, 0.001000000047497451305389404296875))) - (_2425.xy / float2(fast::max(_2425.z, 0.001000000047497451305389404296875)))).yx) * _1657.x) + (float3(_2336.x, 0.0, _2336.y) * _1657.y)) + (float3((_2545.xy / float2(fast::max(_2545.z, 0.001000000047497451305389404296875))) - (_2473.xy / float2(fast::max(_2473.z, 0.001000000047497451305389404296875))), 0.0) * _1657.z))) * _3347));
    }
    else
    {
        _3365 = _3363;
    }
    float3 _3366;
    if (gl_FrontFacing)
    {
        _3366 = _3365;
    }
    else
    {
        _3366 = -_3365;
    }
    float3 _1223 = fast::normalize(_1135._m1.xyz - in.m_1220);
    float4 _3367;
    do
    {
        if (_1127._m5.w == 4294967295u)
        {
            _3367 = float4(1.0);
            break;
        }
        uint _2564 = _1127._m5.w;
        uint _2568 = _1127._m7.w;
        _3367 = _135[_2564].sample(_144[_2568], in.m_153);
        break;
    } while(false);
    float3 _1247 = (_3373.xyz * _1135._m0.xyz) * (1.0 + (_1127._m4.w * (_3367.x - 1.0)));
    float3 _3402;
    if (_1135._m2.w != 0.0)
    {
        float _3381;
        do
        {
            if (_1135._m6 == 4294967295u)
            {
                _3381 = 1.0;
                break;
            }
            if (distance(in.m_1220, _1135._m1.xyz) > _1135._m9)
            {
                _3381 = 1.0;
                break;
            }
            float4 _2617 = _1135._m7 * float4(in.m_1220 + ((_1638 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1135._m8 * 1.5)), 1.0);
            float3 _2623 = _2617.xyz / float3(_2617.w);
            float2 _2628 = (_2623.xy * 0.5) + float2(0.5);
            bool _2631 = any(_2628 < float2(0.0));
            bool _2638;
            if (!_2631)
            {
                _2638 = any(_2628 > float2(1.0));
            }
            else
            {
                _2638 = _2631;
            }
            bool _2645;
            if (!_2638)
            {
                _2645 = _2623.z > 1.0;
            }
            else
            {
                _2645 = _2638;
            }
            if (_2645)
            {
                _3381 = 1.0;
                break;
            }
            float2 _2661 = float2(1.0) / float2(int2(_135[_1135._m6].get_width(), _135[_1135._m6].get_height()));
            int _3376;
            float _3377;
            _3377 = 0.0;
            _3376 = -1;
            float _3380;
            for (; _3376 <= 1; _3377 = _3380, _3376++)
            {
                _3380 = _3377;
                for (int _3378 = -1; _3378 <= 1; )
                {
                    _3380 += float(_2623.z <= _135[_1135._m6].sample(_144[_1135._m10], (_2628 + (float2(float(_3378), float(_3376)) * _2661))).x);
                    _3378++;
                    continue;
                }
            }
            _3381 = _3377 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3387;
        do
        {
            float _2732 = dot(_3366, _1135._m2.xyz);
            if (_2732 <= 0.0)
            {
                _3387 = float3(0.0);
                break;
            }
            float _2740 = fast::max(dot(_3366, _1223), 9.9999997473787516355514526367188e-05);
            float3 _2744 = fast::normalize(_1135._m2.xyz + _1223);
            float3 _2748 = mix(float3(0.039999999105930328369140625), _3373.xyz, float3(_1195));
            float3 _2797 = _2748 + ((float3(1.0) - _2748) * powr(1.0 - fast::max(dot(_1223, _2744), 0.0), 5.0));
            float _2758 = fast::max(dot(_3366, _2744), 0.0);
            float _2804 = _1207 * _1207;
            float _2811 = ((_2758 * _2758) * (_2804 - 1.0)) + 1.0;
            float _2831 = 1.0 - _2804;
            _3387 = ((((((float3(1.0) - _2797) * (1.0 - _1195)) * _3373.xyz) * float3(0.3183098733425140380859375)) + (_2797 * ((_2804 / ((3.1415927410125732421875 * _2811) * _2811)) * (0.5 / ((_2732 * sqrt(((_2740 * _2740) * _2831) + _2804)) + (_2740 * sqrt(((_2732 * _2732) * _2831) + _2804))))))) * (_1135._m3.xyz * _3381)) * _2732;
            break;
        } while(false);
        _3402 = _1247 + _3387;
    }
    else
    {
        _3402 = _1247;
    }
    uint2 _3397;
    if (_1135._m5 > 0u)
    {
        uint2 _1311 = min(uint2(gl_FragCoord.xy / _1135._m15), uint2(15u, 8u));
        float _1321 = dot(_1135._m14.xyz, in.m_1220) + _1135._m14.w;
        float _3394;
        if (_1135._m18 != 0u)
        {
            _3394 = log(fast::max(_1321, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3394 = _1321;
        }
        _3397 = _1117._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3394 * _1135._m16) - _1135._m17), 0.0, 23.0)) * 9u) + _1311.y) * 16u) + _1311.x];
    }
    else
    {
        _3397 = uint2(0u);
    }
    float3 _3400;
    _3400 = _3402;
    float3 _1463;
    for (uint _3395 = 0u; _3395 < _3397.y; _3400 = _1463, _3395++)
    {
        uint _1391 = _3397.x + _3395;
        _1395 _1407;
        _1407._m0 = _1117._m3->_m0._m4->_m0[_1117._m3->_m0._m13->_m0[_1391]]._m0;
        _1407._m1 = _1117._m3->_m0._m4->_m0[_1117._m3->_m0._m13->_m0[_1391]]._m1;
        float3 _1413 = _1407._m0.xyz - in.m_1220;
        float _1418 = fast::max(dot(_1413, _1413), 9.9999997473787516355514526367188e-05);
        float _1426 = _1418 / (_1407._m0.w * _1407._m0.w);
        float _1432 = fast::clamp(1.0 - (_1426 * _1426), 0.0, 1.0);
        float3 _1446 = _1413 * rsqrt(_1418);
        float3 _3409;
        do
        {
            float _2873 = dot(_3366, _1446);
            if (_2873 <= 0.0)
            {
                _3409 = float3(0.0);
                break;
            }
            float _2881 = fast::max(dot(_3366, _1223), 9.9999997473787516355514526367188e-05);
            float3 _2885 = fast::normalize(_1446 + _1223);
            float3 _2889 = mix(float3(0.039999999105930328369140625), _3373.xyz, float3(_1195));
            float3 _2938 = _2889 + ((float3(1.0) - _2889) * powr(1.0 - fast::max(dot(_1223, _2885), 0.0), 5.0));
            float _2899 = fast::max(dot(_3366, _2885), 0.0);
            float _2945 = _1207 * _1207;
            float _2952 = ((_2899 * _2899) * (_2945 - 1.0)) + 1.0;
            float _2972 = 1.0 - _2945;
            _3409 = ((((((float3(1.0) - _2938) * (1.0 - _1195)) * _3373.xyz) * float3(0.3183098733425140380859375)) + (_2938 * ((_2945 / ((3.1415927410125732421875 * _2952) * _2952)) * (0.5 / ((_2873 * sqrt(((_2881 * _2881) * _2972) + _2945)) + (_2881 * sqrt(((_2873 * _2873) * _2972) + _2945))))))) * (_1407._m1.xyz * ((_1432 * _1432) / _1418))) * _2873;
            break;
        } while(false);
        _1463 = _3400 + _3409;
    }
    float4 _3398;
    do
    {
        if (_1127._m6.x == 4294967295u)
        {
            _3398 = float4(1.0);
            break;
        }
        uint _3004 = _1127._m6.x;
        uint _3008 = _1127._m8.x;
        _3398 = _135[_3004].sample(_144[_3008], in.m_153);
        break;
    } while(false);
    out.m_1482 = float4(_3400 + (_1127._m3.xyz * _3398.xyz), 1.0);
    return out;
}

