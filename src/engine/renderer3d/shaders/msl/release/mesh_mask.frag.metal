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

struct _1423
{
    float4 _m0;
    float4 _m1;
};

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
    float4 m_1510 [[color(0)]];
};

struct main0_in
{
    float3 m_1248 [[user(locn0)]];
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
    float3 _1557 = dfdx(in.m_958);
    float3 _1559 = dfdy(in.m_958);
    float2 _1561 = dfdx(in.m_153);
    float2 _1563 = dfdy(in.m_153);
    bool _1566 = _1122._m5.x != 4294967295u;
    uint _3382;
    if (_1566)
    {
        _3382 = _1122._m5.x;
    }
    else
    {
        _3382 = _1122._m5.z;
    }
    uint _3383;
    if (_1566)
    {
        _3383 = _1122._m7.x;
    }
    else
    {
        _3383 = _1122._m7.z;
    }
    float _1591 = fast::max(length(_1557), length(_1559));
    float _1595 = fast::clamp(_1122._m10.y, 0.0, 1.0);
    float _3384;
    if (_3382 != 4294967295u)
    {
        uint _1601 = _3382;
        uint _1605 = _3383;
        float2 _1611 = float2(int2(_135[_1601].get_width(), _135[_1601].get_height()));
        _3384 = _1591 / fast::max(fast::max(length(_1561 * _1611), length(_1563 * _1611)), 9.9999999392252902907785028219223e-09);
    }
    else
    {
        _3384 = 0.0;
    }
    float3x3 _1652 = float3x3(fast::normalize(_1122._m0[0].xyz), fast::normalize(_1122._m0[1].xyz), fast::normalize(_1122._m0[2].xyz));
    float3 _1658 = fast::normalize(in.m_861);
    float3 _1660 = abs(transpose(_1652) * _1658);
    float3 _1663 = _1660 * _1660;
    float3 _1666 = _1663 * _1663;
    float3 _1677 = _1666 / float3((_1666.x + _1666.y) + _1666.z);
    float3 _1139 = in.m_958 * _1122._m10.x;
    float4 _3385;
    do
    {
        if (_1122._m5.x == 4294967295u)
        {
            _3385 = float4(1.0);
            break;
        }
        uint _1691 = _1122._m5.x;
        uint _1695 = _1122._m7.x;
        _3385 = _135[_1691].sample(_144[_1695], in.m_153);
        break;
    } while(false);
    float4 _1152 = _1122._m2 * _3385;
    float4 _3396;
    if (_1122._m9.x != 4294967295u)
    {
        uint _1728 = _1122._m9.x;
        uint _1732 = _1122._m9.z;
        float2 _1738 = float2(int2(_135[_1728].get_width(), _135[_1728].get_height()));
        float _3386;
        do
        {
            if (_3384 == 0.0)
            {
                _3386 = 32.0;
                break;
            }
            _3386 = fast::max(log2((fast::max(_3384, _1591) * _1122._m10.x) * fast::max(_1738.x, _1738.y)), 0.0);
            break;
        } while(false);
        float _1899 = _1139.z;
        float _1902 = -_1139.y;
        float2 _1903 = float2(_1899, _1902);
        float4 _1816 = _135[_1728].sample(_144[_1732], _1903);
        float _1908 = _1139.x;
        float2 _1912 = float2(_1908, -_1899);
        float4 _1828 = _135[_1728].sample(_144[_1732], _1912);
        float2 _1921 = float2(_1908, _1902);
        float4 _1840 = _135[_1728].sample(_144[_1732], _1921);
        float _1884 = _1677.x;
        float _1888 = _1677.y;
        float _1893 = _1677.z;
        float4 _3390;
        float4 _3391;
        float4 _3392;
        if (_3386 < 0.0)
        {
            _3392 = _135[_1728].sample(_144[_1732], _1921);
            _3391 = _135[_1728].sample(_144[_1732], _1912);
            _3390 = _135[_1728].sample(_144[_1732], _1903);
        }
        else
        {
            _3392 = _135[_1728].sample(_144[_1732], _1921, level(_3386));
            _3391 = _135[_1728].sample(_144[_1732], _1912, level(_3386));
            _3390 = _135[_1728].sample(_144[_1732], _1903, level(_3386));
        }
        float3 _1167 = _1152.xyz * mix(float3(1.0), (((_1816 * _1884) + (_1828 * _1888)) + (_1840 * _1893)).xyz / fast::max((((_3390 * _1884) + (_3391 * _1888)) + (_3392 * _1893)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_1595));
        float4 _3307 = _1152;
        _3307.x = _1167.x;
        _3307.y = _1167.y;
        _3307.z = _1167.z;
        _3396 = _3307;
    }
    else
    {
        _3396 = _1152;
    }
    float _3450;
    if (_1130._m11 != 0u)
    {
        float _1190 = fwidth(_3396.w);
        float _1194 = fast::clamp(((_3396.w - _1122._m3.w) / fast::max(_1190, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
        if (_1194 <= 0.0)
        {
            discard_fragment();
        }
        _3450 = _1194;
    }
    else
    {
        if (_3396.w < _1122._m3.w)
        {
            discard_fragment();
        }
        _3450 = 1.0;
    }
    float4 _3397;
    do
    {
        if (_1122._m5.y == 4294967295u)
        {
            _3397 = float4(1.0);
            break;
        }
        uint _2120 = _1122._m5.y;
        uint _2124 = _1122._m7.y;
        _3397 = _135[_2120].sample(_144[_2124], in.m_153);
        break;
    } while(false);
    float _1223 = fast::clamp(_1122._m4.x * _3397.z, 0.0, 1.0);
    float _1231 = fast::clamp(_1122._m4.y * _3397.y, 0.04500000178813934326171875, 1.0);
    float _1235 = _1231 * _1231;
    float3 _3400;
    if (_1122._m5.z != 4294967295u)
    {
        float3 _2160 = fast::normalize(in.m_872.xyz - (_1658 * dot(_1658, in.m_872.xyz)));
        float4 _3398;
        do
        {
            if (_1122._m5.z == 4294967295u)
            {
                _3398 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2232 = _1122._m5.z;
            uint _2236 = _1122._m7.z;
            _3398 = _135[_2232].sample(_144[_2236], in.m_153);
            break;
        } while(false);
        float3 _2175 = (_3398.xyz * 2.0) - float3(1.0);
        float2 _2180 = _2175.xy * _1122._m4.z;
        _3400 = fast::normalize(((_2160 * _2180.x) + ((cross(_1658, _2160) * in.m_872.w) * _2180.y)) + (_1658 * _2175.z));
    }
    else
    {
        _3400 = _1658;
    }
    float3 _3402;
    if (_1122._m9.y != 4294967295u)
    {
        uint _2273 = _1122._m9.y;
        uint _2277 = _1122._m9.w;
        float2 _2283 = float2(int2(_135[_2273].get_width(), _135[_2273].get_height()));
        float _3401;
        do
        {
            if (_3384 == 0.0)
            {
                _3401 = 32.0;
                break;
            }
            _3401 = fast::max(log2((fast::max(_3384, _1591) * _1122._m10.x) * fast::max(_2283.x, _2283.y)), 0.0);
            break;
        } while(false);
        float _2438 = _1139.z;
        float _2441 = -_1139.y;
        float2 _2442 = float2(_2438, _2441);
        float3 _2451 = (_135[_2273].sample(_144[_2277], _2442, level(_3401)).xyz * 2.0) - float3(1.0);
        float _2462 = _1139.x;
        float2 _2466 = float2(_2462, -_2438);
        float3 _2475 = (_135[_2273].sample(_144[_2277], _2466, level(_3401)).xyz * 2.0) - float3(1.0);
        float2 _2490 = float2(_2462, _2441);
        float3 _2499 = (_135[_2273].sample(_144[_2277], _2490, level(_3401)).xyz * 2.0) - float3(1.0);
        float3 _2523 = (_135[_2273].sample(_144[_2277], _2442).xyz * 2.0) - float3(1.0);
        float3 _2547 = (_135[_2273].sample(_144[_2277], _2466).xyz * 2.0) - float3(1.0);
        float2 _2359 = (_2547.xy / float2(fast::max(_2547.z, 0.001000000047497451305389404296875))) - (_2475.xy / float2(fast::max(_2475.z, 0.001000000047497451305389404296875)));
        float3 _2571 = (_135[_2273].sample(_144[_2277], _2490).xyz * 2.0) - float3(1.0);
        _3402 = fast::normalize(_3400 + ((_1652 * (((float3(0.0, ((_2523.xy / float2(fast::max(_2523.z, 0.001000000047497451305389404296875))) - (_2451.xy / float2(fast::max(_2451.z, 0.001000000047497451305389404296875)))).yx) * _1677.x) + (float3(_2359.x, 0.0, _2359.y) * _1677.y)) + (float3((_2571.xy / float2(fast::max(_2571.z, 0.001000000047497451305389404296875))) - (_2499.xy / float2(fast::max(_2499.z, 0.001000000047497451305389404296875))), 0.0) * _1677.z))) * _1595));
    }
    else
    {
        _3402 = _3400;
    }
    float3 _3403;
    if (gl_FrontFacing)
    {
        _3403 = _3402;
    }
    else
    {
        _3403 = -_3402;
    }
    float3 _1251 = fast::normalize(_1130._m1.xyz - in.m_1248);
    float4 _3404;
    do
    {
        if (_1122._m5.w == 4294967295u)
        {
            _3404 = float4(1.0);
            break;
        }
        uint _2590 = _1122._m5.w;
        uint _2594 = _1122._m7.w;
        _3404 = _135[_2590].sample(_144[_2594], in.m_153);
        break;
    } while(false);
    float3 _1275 = (_3396.xyz * _1130._m0.xyz) * (1.0 + (_1122._m4.w * (_3404.x - 1.0)));
    float3 _3439;
    if (_1130._m2.w != 0.0)
    {
        float _3418;
        do
        {
            if (_1130._m6 == 4294967295u)
            {
                _3418 = 1.0;
                break;
            }
            if (distance(in.m_1248, _1130._m1.xyz) > _1130._m9)
            {
                _3418 = 1.0;
                break;
            }
            float4 _2643 = _1130._m7 * float4(in.m_1248 + ((_1658 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1130._m8 * 1.5)), 1.0);
            float3 _2649 = _2643.xyz / float3(_2643.w);
            float2 _2654 = (_2649.xy * 0.5) + float2(0.5);
            bool _2657 = any(_2654 < float2(0.0));
            bool _2664;
            if (!_2657)
            {
                _2664 = any(_2654 > float2(1.0));
            }
            else
            {
                _2664 = _2657;
            }
            bool _2671;
            if (!_2664)
            {
                _2671 = _2649.z > 1.0;
            }
            else
            {
                _2671 = _2664;
            }
            if (_2671)
            {
                _3418 = 1.0;
                break;
            }
            float2 _2687 = float2(1.0) / float2(int2(_135[_1130._m6].get_width(), _135[_1130._m6].get_height()));
            int _3413;
            float _3414;
            _3414 = 0.0;
            _3413 = -1;
            float _3417;
            for (; _3413 <= 1; _3414 = _3417, _3413++)
            {
                _3417 = _3414;
                for (int _3415 = -1; _3415 <= 1; )
                {
                    _3417 += float(_2649.z <= _135[_1130._m6].sample(_144[_1130._m10], (_2654 + (float2(float(_3415), float(_3413)) * _2687))).x);
                    _3415++;
                    continue;
                }
            }
            _3418 = _3414 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3424;
        do
        {
            float _2758 = dot(_3403, _1130._m2.xyz);
            if (_2758 <= 0.0)
            {
                _3424 = float3(0.0);
                break;
            }
            float _2766 = fast::max(dot(_3403, _1251), 9.9999997473787516355514526367188e-05);
            float3 _2770 = fast::normalize(_1130._m2.xyz + _1251);
            float3 _2774 = mix(float3(0.039999999105930328369140625), _3396.xyz, float3(_1223));
            float3 _2823 = _2774 + ((float3(1.0) - _2774) * powr(1.0 - fast::max(dot(_1251, _2770), 0.0), 5.0));
            float _2784 = fast::max(dot(_3403, _2770), 0.0);
            float _2830 = _1235 * _1235;
            float _2837 = ((_2784 * _2784) * (_2830 - 1.0)) + 1.0;
            float _2857 = 1.0 - _2830;
            _3424 = ((((((float3(1.0) - _2823) * (1.0 - _1223)) * _3396.xyz) * float3(0.3183098733425140380859375)) + (_2823 * ((_2830 / ((3.1415927410125732421875 * _2837) * _2837)) * (0.5 / ((_2758 * sqrt(((_2766 * _2766) * _2857) + _2830)) + (_2766 * sqrt(((_2758 * _2758) * _2857) + _2830))))))) * (_1130._m3.xyz * _3418)) * _2758;
            break;
        } while(false);
        _3439 = _1275 + _3424;
    }
    else
    {
        _3439 = _1275;
    }
    uint2 _3434;
    if (_1130._m5 > 0u)
    {
        uint2 _1339 = min(uint2(gl_FragCoord.xy / _1130._m15), uint2(15u, 8u));
        float _1349 = dot(_1130._m14.xyz, in.m_1248) + _1130._m14.w;
        float _3431;
        if (_1130._m18 != 0u)
        {
            _3431 = log(fast::max(_1349, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3431 = _1349;
        }
        _3434 = _1112._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3431 * _1130._m16) - _1130._m17), 0.0, 23.0)) * 9u) + _1339.y) * 16u) + _1339.x];
    }
    else
    {
        _3434 = uint2(0u);
    }
    float3 _3437;
    _3437 = _3439;
    float3 _1491;
    for (uint _3432 = 0u; _3432 < _3434.y; _3437 = _1491, _3432++)
    {
        uint _1419 = _3434.x + _3432;
        _1423 _1435;
        _1435._m0 = _1112._m3->_m0._m4->_m0[_1112._m3->_m0._m13->_m0[_1419]]._m0;
        _1435._m1 = _1112._m3->_m0._m4->_m0[_1112._m3->_m0._m13->_m0[_1419]]._m1;
        float3 _1441 = _1435._m0.xyz - in.m_1248;
        float _1446 = fast::max(dot(_1441, _1441), 9.9999997473787516355514526367188e-05);
        float _1454 = _1446 / (_1435._m0.w * _1435._m0.w);
        float _1460 = fast::clamp(1.0 - (_1454 * _1454), 0.0, 1.0);
        float3 _1474 = _1441 * rsqrt(_1446);
        float3 _3465;
        do
        {
            float _2899 = dot(_3403, _1474);
            if (_2899 <= 0.0)
            {
                _3465 = float3(0.0);
                break;
            }
            float _2907 = fast::max(dot(_3403, _1251), 9.9999997473787516355514526367188e-05);
            float3 _2911 = fast::normalize(_1474 + _1251);
            float3 _2915 = mix(float3(0.039999999105930328369140625), _3396.xyz, float3(_1223));
            float3 _2964 = _2915 + ((float3(1.0) - _2915) * powr(1.0 - fast::max(dot(_1251, _2911), 0.0), 5.0));
            float _2925 = fast::max(dot(_3403, _2911), 0.0);
            float _2971 = _1235 * _1235;
            float _2978 = ((_2925 * _2925) * (_2971 - 1.0)) + 1.0;
            float _2998 = 1.0 - _2971;
            _3465 = ((((((float3(1.0) - _2964) * (1.0 - _1223)) * _3396.xyz) * float3(0.3183098733425140380859375)) + (_2964 * ((_2971 / ((3.1415927410125732421875 * _2978) * _2978)) * (0.5 / ((_2899 * sqrt(((_2907 * _2907) * _2998) + _2971)) + (_2907 * sqrt(((_2899 * _2899) * _2998) + _2971))))))) * (_1435._m1.xyz * ((_1460 * _1460) / _1446))) * _2899;
            break;
        } while(false);
        _1491 = _3437 + _3465;
    }
    float4 _3435;
    do
    {
        if (_1122._m6.x == 4294967295u)
        {
            _3435 = float4(1.0);
            break;
        }
        uint _3030 = _1122._m6.x;
        uint _3034 = _1122._m8.x;
        _3435 = _135[_3030].sample(_144[_3034], in.m_153);
        break;
    } while(false);
    out.m_1510 = float4(_3437 + (_1122._m3.xyz * _3435.xyz), _3450);
    return out;
}

