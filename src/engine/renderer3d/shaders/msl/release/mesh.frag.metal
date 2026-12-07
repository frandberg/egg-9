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
struct _1104;
struct _1108;
struct _1110;
struct _1106;
struct _1109;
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

struct _1101
{
    float4x4 _m0;
    device _1104* _m1;
    device _1108* _m2;
    device _1110* _m3;
};

struct _1102
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _1104
{
    _1102 _m0[1];
};

struct _1106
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

struct _1108
{
    _1106 _m0[1];
};

struct _1109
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

struct _1110
{
    _1109 _m0;
};

struct _1390
{
    float4 _m0;
    float4 _m1;
};

constant float4 _3421 = {};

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
    float4 m_1477 [[color(0)]];
};

struct main0_in
{
    float3 m_1215 [[user(locn0)]];
    float3 m_861 [[user(locn1)]];
    float4 m_872 [[user(locn2)]];
    float2 m_153 [[user(locn3)]];
    uint m_1117 [[user(locn4)]];
    float3 m_958 [[user(locn5)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _1101& _1112 [[buffer(2)]], bool gl_FrontFacing [[front_facing]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _135 {spvDescriptorSet0.m_135};
    spvDescriptorArray<sampler> _144 {spvDescriptorSet1.m_144};

    main0_out out = {};
    _102 _1122;
    _1122._m0 = _1112._m2->_m0[in.m_1117]._m0;
    _1122._m1[0] = _1112._m2->_m0[in.m_1117]._m1[0];
    _1122._m1[1] = _1112._m2->_m0[in.m_1117]._m1[1];
    _1122._m1[2] = _1112._m2->_m0[in.m_1117]._m1[2];
    _1122._m2 = _1112._m2->_m0[in.m_1117]._m2;
    _1122._m3 = _1112._m2->_m0[in.m_1117]._m3;
    _1122._m4 = _1112._m2->_m0[in.m_1117]._m4;
    _1122._m5 = _1112._m2->_m0[in.m_1117]._m5;
    _1122._m6 = _1112._m2->_m0[in.m_1117]._m6;
    _1122._m7 = _1112._m2->_m0[in.m_1117]._m7;
    _1122._m8 = _1112._m2->_m0[in.m_1117]._m8;
    _1122._m9 = _1112._m2->_m0[in.m_1117]._m9;
    _1122._m10 = _1112._m2->_m0[in.m_1117]._m10;
    _51 _1130;
    _1130._m0 = _1112._m3->_m0._m0;
    _1130._m1 = _1112._m3->_m0._m1;
    _1130._m2 = _1112._m3->_m0._m2;
    _1130._m3 = _1112._m3->_m0._m3;
    _1130._m5 = _1112._m3->_m0._m5;
    _1130._m6 = _1112._m3->_m0._m6;
    _1130._m7 = _1112._m3->_m0._m7;
    _1130._m8 = _1112._m3->_m0._m8;
    _1130._m9 = _1112._m3->_m0._m9;
    _1130._m10 = _1112._m3->_m0._m10;
    _1130._m11 = _1112._m3->_m0._m11;
    _1130._m14 = _1112._m3->_m0._m14;
    _1130._m15 = _1112._m3->_m0._m15;
    _1130._m16 = _1112._m3->_m0._m16;
    _1130._m17 = _1112._m3->_m0._m17;
    _1130._m18 = _1112._m3->_m0._m18;
    float3 _1524 = dfdx(in.m_958);
    float3 _1526 = dfdy(in.m_958);
    float2 _1528 = dfdx(in.m_153);
    float2 _1530 = dfdy(in.m_153);
    bool _1533 = _1122._m5.x != 4294967295u;
    uint _3344;
    if (_1533)
    {
        _3344 = _1122._m5.x;
    }
    else
    {
        _3344 = _1122._m5.z;
    }
    uint _3345;
    if (_1533)
    {
        _3345 = _1122._m7.x;
    }
    else
    {
        _3345 = _1122._m7.z;
    }
    float _1558 = fast::max(length(_1524), length(_1526));
    float _1562 = fast::clamp(_1122._m10.y, 0.0, 1.0);
    float _3346;
    if (_3344 != 4294967295u)
    {
        uint _1568 = _3344;
        uint _1572 = _3345;
        float2 _1578 = float2(int2(_135[_1568].get_width(), _135[_1568].get_height()));
        _3346 = _1558 / fast::max(fast::max(length(_1528 * _1578), length(_1530 * _1578)), 9.9999999392252902907785028219223e-09);
    }
    else
    {
        _3346 = 0.0;
    }
    float3x3 _1619 = float3x3(fast::normalize(_1122._m0[0].xyz), fast::normalize(_1122._m0[1].xyz), fast::normalize(_1122._m0[2].xyz));
    float3 _1625 = fast::normalize(in.m_861);
    float3 _1627 = abs(transpose(_1619) * _1625);
    float3 _1630 = _1627 * _1627;
    float3 _1633 = _1630 * _1630;
    float3 _1644 = _1633 / float3((_1633.x + _1633.y) + _1633.z);
    float3 _1139 = in.m_958 * _1122._m10.x;
    float4 _3347;
    do
    {
        if (_1122._m5.x == 4294967295u)
        {
            _3347 = float4(1.0);
            break;
        }
        uint _1658 = _1122._m5.x;
        uint _1662 = _1122._m7.x;
        _3347 = _135[_1658].sample(_144[_1662], in.m_153);
        break;
    } while(false);
    float4 _1152 = _1122._m2 * _3347;
    float4 _3371;
    if (_1122._m9.x != 4294967295u)
    {
        uint _1695 = _1122._m9.x;
        uint _1699 = _1122._m9.z;
        float2 _1705 = float2(int2(_135[_1695].get_width(), _135[_1695].get_height()));
        float _3348;
        do
        {
            if (_3346 == 0.0)
            {
                _3348 = 32.0;
                break;
            }
            _3348 = fast::max(log2((fast::max(_3346, _1558) * _1122._m10.x) * fast::max(_1705.x, _1705.y)), 0.0);
            break;
        } while(false);
        float _1866 = _1139.z;
        float _1869 = -_1139.y;
        float2 _1870 = float2(_1866, _1869);
        float4 _1783 = _135[_1695].sample(_144[_1699], _1870);
        float _1875 = _1139.x;
        float2 _1879 = float2(_1875, -_1866);
        float4 _1795 = _135[_1695].sample(_144[_1699], _1879);
        float2 _1888 = float2(_1875, _1869);
        float4 _1807 = _135[_1695].sample(_144[_1699], _1888);
        float _1851 = _1644.x;
        float _1855 = _1644.y;
        float _1860 = _1644.z;
        float4 _3352;
        float4 _3353;
        float4 _3354;
        if (_3348 < 0.0)
        {
            _3354 = _135[_1695].sample(_144[_1699], _1888);
            _3353 = _135[_1695].sample(_144[_1699], _1879);
            _3352 = _135[_1695].sample(_144[_1699], _1870);
        }
        else
        {
            _3354 = _135[_1695].sample(_144[_1699], _1888, level(_3348));
            _3353 = _135[_1695].sample(_144[_1699], _1879, level(_3348));
            _3352 = _135[_1695].sample(_144[_1699], _1870, level(_3348));
        }
        float3 _1167 = _1152.xyz * mix(float3(1.0), (((_1783 * _1851) + (_1795 * _1855)) + (_1807 * _1860)).xyz / fast::max((((_3352 * _1851) + (_3353 * _1855)) + (_3354 * _1860)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_1562));
        float4 _3273;
        _3273.x = _1167.x;
        _3273.y = _1167.y;
        _3273.z = _1167.z;
        _3371 = _3273;
    }
    else
    {
        _3371 = _1152;
    }
    float4 _3358;
    do
    {
        if (_1122._m5.y == 4294967295u)
        {
            _3358 = float4(1.0);
            break;
        }
        uint _2087 = _1122._m5.y;
        uint _2091 = _1122._m7.y;
        _3358 = _135[_2087].sample(_144[_2091], in.m_153);
        break;
    } while(false);
    float _1190 = fast::clamp(_1122._m4.x * _3358.z, 0.0, 1.0);
    float _1198 = fast::clamp(_1122._m4.y * _3358.y, 0.04500000178813934326171875, 1.0);
    float _1202 = _1198 * _1198;
    float3 _3361;
    if (_1122._m5.z != 4294967295u)
    {
        float3 _2127 = fast::normalize(in.m_872.xyz - (_1625 * dot(_1625, in.m_872.xyz)));
        float4 _3359;
        do
        {
            if (_1122._m5.z == 4294967295u)
            {
                _3359 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2199 = _1122._m5.z;
            uint _2203 = _1122._m7.z;
            _3359 = _135[_2199].sample(_144[_2203], in.m_153);
            break;
        } while(false);
        float3 _2142 = (_3359.xyz * 2.0) - float3(1.0);
        float2 _2147 = _2142.xy * _1122._m4.z;
        _3361 = fast::normalize(((_2127 * _2147.x) + ((cross(_1625, _2127) * in.m_872.w) * _2147.y)) + (_1625 * _2142.z));
    }
    else
    {
        _3361 = _1625;
    }
    float3 _3363;
    if (_1122._m9.y != 4294967295u)
    {
        uint _2240 = _1122._m9.y;
        uint _2244 = _1122._m9.w;
        float2 _2250 = float2(int2(_135[_2240].get_width(), _135[_2240].get_height()));
        float _3362;
        do
        {
            if (_3346 == 0.0)
            {
                _3362 = 32.0;
                break;
            }
            _3362 = fast::max(log2((fast::max(_3346, _1558) * _1122._m10.x) * fast::max(_2250.x, _2250.y)), 0.0);
            break;
        } while(false);
        float _2405 = _1139.z;
        float _2408 = -_1139.y;
        float2 _2409 = float2(_2405, _2408);
        float3 _2418 = (_135[_2240].sample(_144[_2244], _2409, level(_3362)).xyz * 2.0) - float3(1.0);
        float _2429 = _1139.x;
        float2 _2433 = float2(_2429, -_2405);
        float3 _2442 = (_135[_2240].sample(_144[_2244], _2433, level(_3362)).xyz * 2.0) - float3(1.0);
        float2 _2457 = float2(_2429, _2408);
        float3 _2466 = (_135[_2240].sample(_144[_2244], _2457, level(_3362)).xyz * 2.0) - float3(1.0);
        float3 _2490 = (_135[_2240].sample(_144[_2244], _2409).xyz * 2.0) - float3(1.0);
        float3 _2514 = (_135[_2240].sample(_144[_2244], _2433).xyz * 2.0) - float3(1.0);
        float2 _2326 = (_2514.xy / float2(fast::max(_2514.z, 0.001000000047497451305389404296875))) - (_2442.xy / float2(fast::max(_2442.z, 0.001000000047497451305389404296875)));
        float3 _2538 = (_135[_2240].sample(_144[_2244], _2457).xyz * 2.0) - float3(1.0);
        _3363 = fast::normalize(_3361 + ((_1619 * (((float3(0.0, ((_2490.xy / float2(fast::max(_2490.z, 0.001000000047497451305389404296875))) - (_2418.xy / float2(fast::max(_2418.z, 0.001000000047497451305389404296875)))).yx) * _1644.x) + (float3(_2326.x, 0.0, _2326.y) * _1644.y)) + (float3((_2538.xy / float2(fast::max(_2538.z, 0.001000000047497451305389404296875))) - (_2466.xy / float2(fast::max(_2466.z, 0.001000000047497451305389404296875))), 0.0) * _1644.z))) * _1562));
    }
    else
    {
        _3363 = _3361;
    }
    float3 _3364;
    if (gl_FrontFacing)
    {
        _3364 = _3363;
    }
    else
    {
        _3364 = -_3363;
    }
    float3 _1218 = fast::normalize(_1130._m1.xyz - in.m_1215);
    float4 _3365;
    do
    {
        if (_1122._m5.w == 4294967295u)
        {
            _3365 = float4(1.0);
            break;
        }
        uint _2557 = _1122._m5.w;
        uint _2561 = _1122._m7.w;
        _3365 = _135[_2557].sample(_144[_2561], in.m_153);
        break;
    } while(false);
    float3 _1242 = (_3371.xyz * _1130._m0.xyz) * (1.0 + (_1122._m4.w * (_3365.x - 1.0)));
    float3 _3400;
    if (_1130._m2.w != 0.0)
    {
        float _3379;
        do
        {
            if (_1130._m6 == 4294967295u)
            {
                _3379 = 1.0;
                break;
            }
            if (distance(in.m_1215, _1130._m1.xyz) > _1130._m9)
            {
                _3379 = 1.0;
                break;
            }
            float4 _2610 = _1130._m7 * float4(in.m_1215 + ((_1625 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1130._m8 * 1.5)), 1.0);
            float3 _2616 = _2610.xyz / float3(_2610.w);
            float2 _2621 = (_2616.xy * 0.5) + float2(0.5);
            bool _2624 = any(_2621 < float2(0.0));
            bool _2631;
            if (!_2624)
            {
                _2631 = any(_2621 > float2(1.0));
            }
            else
            {
                _2631 = _2624;
            }
            bool _2638;
            if (!_2631)
            {
                _2638 = _2616.z > 1.0;
            }
            else
            {
                _2638 = _2631;
            }
            if (_2638)
            {
                _3379 = 1.0;
                break;
            }
            float2 _2654 = float2(1.0) / float2(int2(_135[_1130._m6].get_width(), _135[_1130._m6].get_height()));
            int _3374;
            float _3375;
            _3375 = 0.0;
            _3374 = -1;
            float _3378;
            for (; _3374 <= 1; _3375 = _3378, _3374++)
            {
                _3378 = _3375;
                for (int _3376 = -1; _3376 <= 1; )
                {
                    _3378 += float(_2616.z <= _135[_1130._m6].sample(_144[_1130._m10], (_2621 + (float2(float(_3376), float(_3374)) * _2654))).x);
                    _3376++;
                    continue;
                }
            }
            _3379 = _3375 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3385;
        do
        {
            float _2725 = dot(_3364, _1130._m2.xyz);
            if (_2725 <= 0.0)
            {
                _3385 = float3(0.0);
                break;
            }
            float _2733 = fast::max(dot(_3364, _1218), 9.9999997473787516355514526367188e-05);
            float3 _2737 = fast::normalize(_1130._m2.xyz + _1218);
            float3 _2741 = mix(float3(0.039999999105930328369140625), _3371.xyz, float3(_1190));
            float3 _2790 = _2741 + ((float3(1.0) - _2741) * powr(1.0 - fast::max(dot(_1218, _2737), 0.0), 5.0));
            float _2751 = fast::max(dot(_3364, _2737), 0.0);
            float _2797 = _1202 * _1202;
            float _2804 = ((_2751 * _2751) * (_2797 - 1.0)) + 1.0;
            float _2824 = 1.0 - _2797;
            _3385 = ((((((float3(1.0) - _2790) * (1.0 - _1190)) * _3371.xyz) * float3(0.3183098733425140380859375)) + (_2790 * ((_2797 / ((3.1415927410125732421875 * _2804) * _2804)) * (0.5 / ((_2725 * sqrt(((_2733 * _2733) * _2824) + _2797)) + (_2733 * sqrt(((_2725 * _2725) * _2824) + _2797))))))) * (_1130._m3.xyz * _3379)) * _2725;
            break;
        } while(false);
        _3400 = _1242 + _3385;
    }
    else
    {
        _3400 = _1242;
    }
    uint2 _3395;
    if (_1130._m5 > 0u)
    {
        uint2 _1306 = min(uint2(gl_FragCoord.xy / _1130._m15), uint2(15u, 8u));
        float _1316 = dot(_1130._m14.xyz, in.m_1215) + _1130._m14.w;
        float _3392;
        if (_1130._m18 != 0u)
        {
            _3392 = log(fast::max(_1316, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3392 = _1316;
        }
        _3395 = _1112._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3392 * _1130._m16) - _1130._m17), 0.0, 23.0)) * 9u) + _1306.y) * 16u) + _1306.x];
    }
    else
    {
        _3395 = uint2(0u);
    }
    float3 _3398;
    _3398 = _3400;
    float3 _1458;
    for (uint _3393 = 0u; _3393 < _3395.y; _3398 = _1458, _3393++)
    {
        uint _1386 = _3395.x + _3393;
        _1390 _1402;
        _1402._m0 = _1112._m3->_m0._m4->_m0[_1112._m3->_m0._m13->_m0[_1386]]._m0;
        _1402._m1 = _1112._m3->_m0._m4->_m0[_1112._m3->_m0._m13->_m0[_1386]]._m1;
        float3 _1408 = _1402._m0.xyz - in.m_1215;
        float _1413 = fast::max(dot(_1408, _1408), 9.9999997473787516355514526367188e-05);
        float _1421 = _1413 / (_1402._m0.w * _1402._m0.w);
        float _1427 = fast::clamp(1.0 - (_1421 * _1421), 0.0, 1.0);
        float3 _1441 = _1408 * rsqrt(_1413);
        float3 _3407;
        do
        {
            float _2866 = dot(_3364, _1441);
            if (_2866 <= 0.0)
            {
                _3407 = float3(0.0);
                break;
            }
            float _2874 = fast::max(dot(_3364, _1218), 9.9999997473787516355514526367188e-05);
            float3 _2878 = fast::normalize(_1441 + _1218);
            float3 _2882 = mix(float3(0.039999999105930328369140625), _3371.xyz, float3(_1190));
            float3 _2931 = _2882 + ((float3(1.0) - _2882) * powr(1.0 - fast::max(dot(_1218, _2878), 0.0), 5.0));
            float _2892 = fast::max(dot(_3364, _2878), 0.0);
            float _2938 = _1202 * _1202;
            float _2945 = ((_2892 * _2892) * (_2938 - 1.0)) + 1.0;
            float _2965 = 1.0 - _2938;
            _3407 = ((((((float3(1.0) - _2931) * (1.0 - _1190)) * _3371.xyz) * float3(0.3183098733425140380859375)) + (_2931 * ((_2938 / ((3.1415927410125732421875 * _2945) * _2945)) * (0.5 / ((_2866 * sqrt(((_2874 * _2874) * _2965) + _2938)) + (_2874 * sqrt(((_2866 * _2866) * _2965) + _2938))))))) * (_1402._m1.xyz * ((_1427 * _1427) / _1413))) * _2866;
            break;
        } while(false);
        _1458 = _3398 + _3407;
    }
    float4 _3396;
    do
    {
        if (_1122._m6.x == 4294967295u)
        {
            _3396 = float4(1.0);
            break;
        }
        uint _2997 = _1122._m6.x;
        uint _3001 = _1122._m8.x;
        _3396 = _135[_2997].sample(_144[_3001], in.m_153);
        break;
    } while(false);
    out.m_1477 = float4(_3398 + (_1122._m3.xyz * _3396.xyz), 1.0);
    return out;
}

