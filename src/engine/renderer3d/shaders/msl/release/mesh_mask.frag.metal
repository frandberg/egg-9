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

struct _1437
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
    float4 m_1512 [[color(0)]];
};

struct main0_in
{
    float3 m_1277 [[user(locn0)]];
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
    float3 _1559 = dfdx(in.m_958);
    float3 _1561 = dfdy(in.m_958);
    float2 _1563 = dfdx(in.m_153);
    float2 _1565 = dfdy(in.m_153);
    bool _1568 = _1122._m5.x != 4294967295u;
    uint _3384;
    if (_1568)
    {
        _3384 = _1122._m5.x;
    }
    else
    {
        _3384 = _1122._m5.z;
    }
    uint _3385;
    if (_1568)
    {
        _3385 = _1122._m7.x;
    }
    else
    {
        _3385 = _1122._m7.z;
    }
    float _1593 = fast::max(length(_1559), length(_1561));
    float _1597 = fast::clamp(_1122._m10.y, 0.0, 1.0);
    float _3386;
    if (_3384 != 4294967295u)
    {
        uint _1603 = _3384;
        uint _1607 = _3385;
        float2 _1613 = float2(int2(_135[_1603].get_width(), _135[_1603].get_height()));
        _3386 = _1593 / fast::max(fast::max(length(_1563 * _1613), length(_1565 * _1613)), 9.9999999392252902907785028219223e-09);
    }
    else
    {
        _3386 = 0.0;
    }
    float3x3 _1654 = float3x3(fast::normalize(_1122._m0[0].xyz), fast::normalize(_1122._m0[1].xyz), fast::normalize(_1122._m0[2].xyz));
    float3 _1660 = fast::normalize(in.m_861);
    float3 _1662 = abs(transpose(_1654) * _1660);
    float3 _1665 = _1662 * _1662;
    float3 _1668 = _1665 * _1665;
    float3 _1679 = _1668 / float3((_1668.x + _1668.y) + _1668.z);
    float3 _1139 = in.m_958 * _1122._m10.x;
    float4 _3387;
    do
    {
        if (_1122._m5.x == 4294967295u)
        {
            _3387 = float4(1.0);
            break;
        }
        uint _1693 = _1122._m5.x;
        uint _1697 = _1122._m7.x;
        _3387 = _135[_1693].sample(_144[_1697], in.m_153);
        break;
    } while(false);
    float4 _1152 = _1122._m2 * _3387;
    float4 _3413;
    if (_1122._m9.x != 4294967295u)
    {
        uint _1730 = _1122._m9.x;
        uint _1734 = _1122._m9.z;
        float2 _1740 = float2(int2(_135[_1730].get_width(), _135[_1730].get_height()));
        float _3388;
        do
        {
            if (_3386 == 0.0)
            {
                _3388 = 32.0;
                break;
            }
            _3388 = fast::max(log2((fast::max(_3386, _1593) * _1122._m10.x) * fast::max(_1740.x, _1740.y)), 0.0);
            break;
        } while(false);
        float _1901 = _1139.z;
        float _1904 = -_1139.y;
        float2 _1905 = float2(_1901, _1904);
        float4 _1818 = _135[_1730].sample(_144[_1734], _1905);
        float _1910 = _1139.x;
        float2 _1914 = float2(_1910, -_1901);
        float4 _1830 = _135[_1730].sample(_144[_1734], _1914);
        float2 _1923 = float2(_1910, _1904);
        float4 _1842 = _135[_1730].sample(_144[_1734], _1923);
        float _1886 = _1679.x;
        float _1890 = _1679.y;
        float _1895 = _1679.z;
        float4 _3392;
        float4 _3393;
        float4 _3394;
        if (_3388 < 0.0)
        {
            _3394 = _135[_1730].sample(_144[_1734], _1923);
            _3393 = _135[_1730].sample(_144[_1734], _1914);
            _3392 = _135[_1730].sample(_144[_1734], _1905);
        }
        else
        {
            _3394 = _135[_1730].sample(_144[_1734], _1923, level(_3388));
            _3393 = _135[_1730].sample(_144[_1734], _1914, level(_3388));
            _3392 = _135[_1730].sample(_144[_1734], _1905, level(_3388));
        }
        float3 _1167 = _1152.xyz * mix(float3(1.0), (((_1818 * _1886) + (_1830 * _1890)) + (_1842 * _1895)).xyz / fast::max((((_3392 * _1886) + (_3393 * _1890)) + (_3394 * _1895)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_1597));
        float4 _3309 = _1152;
        _3309.x = _1167.x;
        _3309.y = _1167.y;
        _3309.z = _1167.z;
        _3413 = _3309;
    }
    else
    {
        _3413 = _1152;
    }
    float4 _3398;
    do
    {
        if (_1122._m5.y == 4294967295u)
        {
            _3398 = float4(1.0);
            break;
        }
        uint _2122 = _1122._m5.y;
        uint _2126 = _1122._m7.y;
        _3398 = _135[_2122].sample(_144[_2126], in.m_153);
        break;
    } while(false);
    float4 _3399;
    do
    {
        if (_1122._m5.w == 4294967295u)
        {
            _3399 = float4(1.0);
            break;
        }
        uint _2145 = _1122._m5.w;
        uint _2149 = _1122._m7.w;
        _3399 = _135[_2145].sample(_144[_2149], in.m_153);
        break;
    } while(false);
    float3 _3402;
    if (_1122._m5.z != 4294967295u)
    {
        float3 _2185 = fast::normalize(in.m_872.xyz - (_1660 * dot(_1660, in.m_872.xyz)));
        float4 _3400;
        do
        {
            if (_1122._m5.z == 4294967295u)
            {
                _3400 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2257 = _1122._m5.z;
            uint _2261 = _1122._m7.z;
            _3400 = _135[_2257].sample(_144[_2261], in.m_153);
            break;
        } while(false);
        float3 _2200 = (_3400.xyz * 2.0) - float3(1.0);
        float2 _2205 = _2200.xy * _1122._m4.z;
        _3402 = fast::normalize(((_2185 * _2205.x) + ((cross(_1660, _2185) * in.m_872.w) * _2205.y)) + (_1660 * _2200.z));
    }
    else
    {
        _3402 = _1660;
    }
    float3 _3404;
    if (_1122._m9.y != 4294967295u)
    {
        uint _2298 = _1122._m9.y;
        uint _2302 = _1122._m9.w;
        float2 _2308 = float2(int2(_135[_2298].get_width(), _135[_2298].get_height()));
        float _3403;
        do
        {
            if (_3386 == 0.0)
            {
                _3403 = 32.0;
                break;
            }
            _3403 = fast::max(log2((fast::max(_3386, _1593) * _1122._m10.x) * fast::max(_2308.x, _2308.y)), 0.0);
            break;
        } while(false);
        float _2463 = _1139.z;
        float _2466 = -_1139.y;
        float2 _2467 = float2(_2463, _2466);
        float3 _2476 = (_135[_2298].sample(_144[_2302], _2467, level(_3403)).xyz * 2.0) - float3(1.0);
        float _2487 = _1139.x;
        float2 _2491 = float2(_2487, -_2463);
        float3 _2500 = (_135[_2298].sample(_144[_2302], _2491, level(_3403)).xyz * 2.0) - float3(1.0);
        float2 _2515 = float2(_2487, _2466);
        float3 _2524 = (_135[_2298].sample(_144[_2302], _2515, level(_3403)).xyz * 2.0) - float3(1.0);
        float3 _2548 = (_135[_2298].sample(_144[_2302], _2467).xyz * 2.0) - float3(1.0);
        float3 _2572 = (_135[_2298].sample(_144[_2302], _2491).xyz * 2.0) - float3(1.0);
        float2 _2384 = (_2572.xy / float2(fast::max(_2572.z, 0.001000000047497451305389404296875))) - (_2500.xy / float2(fast::max(_2500.z, 0.001000000047497451305389404296875)));
        float3 _2596 = (_135[_2298].sample(_144[_2302], _2515).xyz * 2.0) - float3(1.0);
        _3404 = fast::normalize(_3402 + ((_1654 * (((float3(0.0, ((_2548.xy / float2(fast::max(_2548.z, 0.001000000047497451305389404296875))) - (_2476.xy / float2(fast::max(_2476.z, 0.001000000047497451305389404296875)))).yx) * _1679.x) + (float3(_2384.x, 0.0, _2384.y) * _1679.y)) + (float3((_2596.xy / float2(fast::max(_2596.z, 0.001000000047497451305389404296875))) - (_2524.xy / float2(fast::max(_2524.z, 0.001000000047497451305389404296875))), 0.0) * _1679.z))) * _1597));
    }
    else
    {
        _3404 = _3402;
    }
    float3 _3405;
    if (gl_FrontFacing)
    {
        _3405 = _3404;
    }
    else
    {
        _3405 = -_3404;
    }
    float4 _3406;
    do
    {
        if (_1122._m6.x == 4294967295u)
        {
            _3406 = float4(1.0);
            break;
        }
        uint _2615 = _1122._m6.x;
        uint _2619 = _1122._m8.x;
        _3406 = _135[_2615].sample(_144[_2619], in.m_153);
        break;
    } while(false);
    float _3446;
    if (_1130._m11 != 0u)
    {
        float _1236 = fwidth(_3413.w);
        float _1240 = fast::clamp(((_3413.w - _1122._m3.w) / fast::max(_1236, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
        if (_1240 <= 0.0)
        {
            discard_fragment();
        }
        _3446 = _1240;
    }
    else
    {
        if (_3413.w < _1122._m3.w)
        {
            discard_fragment();
        }
        _3446 = 1.0;
    }
    float _1260 = fast::clamp(_1122._m4.x * _3398.z, 0.0, 1.0);
    float _1268 = fast::clamp(_1122._m4.y * _3398.y, 0.04500000178813934326171875, 1.0);
    float _1272 = _1268 * _1268;
    float3 _1280 = fast::normalize(_1130._m1.xyz - in.m_1277);
    float3 _1289 = (_3413.xyz * _1130._m0.xyz) * (1.0 + (_1122._m4.w * (_3399.x - 1.0)));
    float3 _3441;
    if (_1130._m2.w != 0.0)
    {
        float _3422;
        do
        {
            if (_1130._m6 == 4294967295u)
            {
                _3422 = 1.0;
                break;
            }
            if (distance(in.m_1277, _1130._m1.xyz) > _1130._m9)
            {
                _3422 = 1.0;
                break;
            }
            float4 _2668 = _1130._m7 * float4(in.m_1277 + ((_1660 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1130._m8 * 1.5)), 1.0);
            float3 _2674 = _2668.xyz / float3(_2668.w);
            float2 _2679 = (_2674.xy * 0.5) + float2(0.5);
            bool _2682 = any(_2679 < float2(0.0));
            bool _2689;
            if (!_2682)
            {
                _2689 = any(_2679 > float2(1.0));
            }
            else
            {
                _2689 = _2682;
            }
            bool _2696;
            if (!_2689)
            {
                _2696 = _2674.z > 1.0;
            }
            else
            {
                _2696 = _2689;
            }
            if (_2696)
            {
                _3422 = 1.0;
                break;
            }
            float2 _2712 = float2(1.0) / float2(int2(_135[_1130._m6].get_width(), _135[_1130._m6].get_height()));
            int _3417;
            float _3418;
            _3418 = 0.0;
            _3417 = -1;
            float _3421;
            for (; _3417 <= 1; _3418 = _3421, _3417++)
            {
                _3421 = _3418;
                for (int _3419 = -1; _3419 <= 1; )
                {
                    _3421 += float(_2674.z <= _135[_1130._m6].sample(_144[_1130._m10], (_2679 + (float2(float(_3419), float(_3417)) * _2712))).x);
                    _3419++;
                    continue;
                }
            }
            _3422 = _3418 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3428;
        do
        {
            float _2783 = dot(_3405, _1130._m2.xyz);
            if (_2783 <= 0.0)
            {
                _3428 = float3(0.0);
                break;
            }
            float _2791 = fast::max(dot(_3405, _1280), 9.9999997473787516355514526367188e-05);
            float3 _2795 = fast::normalize(_1130._m2.xyz + _1280);
            float3 _2799 = mix(float3(0.039999999105930328369140625), _3413.xyz, float3(_1260));
            float3 _2848 = _2799 + ((float3(1.0) - _2799) * powr(1.0 - fast::max(dot(_1280, _2795), 0.0), 5.0));
            float _2809 = fast::max(dot(_3405, _2795), 0.0);
            float _2855 = _1272 * _1272;
            float _2862 = ((_2809 * _2809) * (_2855 - 1.0)) + 1.0;
            float _2882 = 1.0 - _2855;
            _3428 = ((((((float3(1.0) - _2848) * (1.0 - _1260)) * _3413.xyz) * float3(0.3183098733425140380859375)) + (_2848 * ((_2855 / ((3.1415927410125732421875 * _2862) * _2862)) * (0.5 / ((_2783 * sqrt(((_2791 * _2791) * _2882) + _2855)) + (_2791 * sqrt(((_2783 * _2783) * _2882) + _2855))))))) * (_1130._m3.xyz * _3422)) * _2783;
            break;
        } while(false);
        _3441 = _1289 + _3428;
    }
    else
    {
        _3441 = _1289;
    }
    uint2 _3438;
    if (_1130._m5 > 0u)
    {
        uint2 _1353 = min(uint2(gl_FragCoord.xy / _1130._m15), uint2(15u, 8u));
        float _1363 = dot(_1130._m14.xyz, in.m_1277) + _1130._m14.w;
        float _3435;
        if (_1130._m18 != 0u)
        {
            _3435 = log(fast::max(_1363, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3435 = _1363;
        }
        _3438 = _1112._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3435 * _1130._m16) - _1130._m17), 0.0, 23.0)) * 9u) + _1353.y) * 16u) + _1353.x];
    }
    else
    {
        _3438 = uint2(0u);
    }
    float3 _3439;
    _3439 = _3441;
    float3 _1505;
    for (uint _3436 = 0u; _3436 < _3438.y; _3439 = _1505, _3436++)
    {
        uint _1433 = _3438.x + _3436;
        _1437 _1449;
        _1449._m0 = _1112._m3->_m0._m4->_m0[_1112._m3->_m0._m13->_m0[_1433]]._m0;
        _1449._m1 = _1112._m3->_m0._m4->_m0[_1112._m3->_m0._m13->_m0[_1433]]._m1;
        float3 _1455 = _1449._m0.xyz - in.m_1277;
        float _1460 = fast::max(dot(_1455, _1455), 9.9999997473787516355514526367188e-05);
        float _1468 = _1460 / (_1449._m0.w * _1449._m0.w);
        float _1474 = fast::clamp(1.0 - (_1468 * _1468), 0.0, 1.0);
        float3 _1488 = _1455 * rsqrt(_1460);
        float3 _3459;
        do
        {
            float _2924 = dot(_3405, _1488);
            if (_2924 <= 0.0)
            {
                _3459 = float3(0.0);
                break;
            }
            float _2932 = fast::max(dot(_3405, _1280), 9.9999997473787516355514526367188e-05);
            float3 _2936 = fast::normalize(_1488 + _1280);
            float3 _2940 = mix(float3(0.039999999105930328369140625), _3413.xyz, float3(_1260));
            float3 _2989 = _2940 + ((float3(1.0) - _2940) * powr(1.0 - fast::max(dot(_1280, _2936), 0.0), 5.0));
            float _2950 = fast::max(dot(_3405, _2936), 0.0);
            float _2996 = _1272 * _1272;
            float _3003 = ((_2950 * _2950) * (_2996 - 1.0)) + 1.0;
            float _3023 = 1.0 - _2996;
            _3459 = ((((((float3(1.0) - _2989) * (1.0 - _1260)) * _3413.xyz) * float3(0.3183098733425140380859375)) + (_2989 * ((_2996 / ((3.1415927410125732421875 * _3003) * _3003)) * (0.5 / ((_2924 * sqrt(((_2932 * _2932) * _3023) + _2996)) + (_2932 * sqrt(((_2924 * _2924) * _3023) + _2996))))))) * (_1449._m1.xyz * ((_1474 * _1474) / _1460))) * _2924;
            break;
        } while(false);
        _1505 = _3439 + _3459;
    }
    out.m_1512 = float4(_3439 + (_1122._m3.xyz * _3406.xyz), _3446);
    return out;
}

