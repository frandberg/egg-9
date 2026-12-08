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

struct _1422
{
    float4 _m0;
    float4 _m1;
};

constant float3x3 _3378 = {};
constant float3 _3382 = {};
constant float _3386 = {};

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
    float4 m_1497 [[color(0)]];
};

struct main0_in
{
    float3 m_1261 [[user(locn0)]];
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
    float3x3 _3376;
    float3 _3380;
    float _3384;
    float _3388;
    float3 _3391;
    if (_1121)
    {
        float3 _1555 = dfdx(in.m_915);
        float3 _1557 = dfdy(in.m_915);
        float _1562 = fast::max(length(_1555), length(_1557));
        float2 _1564 = dfdx(in.m_161);
        float2 _1566 = dfdy(in.m_161);
        bool _1569 = _1103._m5.x != 4294967295u;
        uint _3369;
        if (_1569)
        {
            _3369 = _1103._m5.x;
        }
        else
        {
            _3369 = _1103._m5.z;
        }
        uint _3370;
        if (_1569)
        {
            _3370 = _1103._m7.x;
        }
        else
        {
            _3370 = _1103._m7.z;
        }
        float _3373;
        if (_3369 != 4294967295u)
        {
            uint _1594 = _3369;
            uint _1598 = _3370;
            float2 _1604 = float2(int2(_143[_1594].get_width(), _143[_1594].get_height()));
            _3373 = fast::max(_1562 / fast::max(fast::max(length(_1564 * _1604), length(_1566 * _1604)), 9.9999999392252902907785028219223e-09), _1562) * _1103._m10.x;
        }
        else
        {
            _3373 = 0.0;
        }
        float3x3 _1652 = float3x3(fast::normalize(_1103._m0[0].xyz), fast::normalize(_1103._m0[1].xyz), fast::normalize(_1103._m0[2].xyz));
        float3 _1656 = cross(_1555, _1557);
        float3 _3371;
        if (dot(_1656, _1656) > 0.0)
        {
            _3371 = abs(fast::normalize(_1656));
        }
        else
        {
            _3371 = abs(transpose(_1652) * fast::normalize(in.m_817));
        }
        float3 _1677 = _3371 * _3371;
        float3 _1680 = _1677 * _1677;
        _3391 = in.m_915 * _1103._m10.x;
        _3388 = _3373;
        _3384 = _1103._m10.y;
        _3380 = _1680 / float3((_1680.x + _1680.y) + _1680.z);
        _3376 = _1652;
    }
    else
    {
        _3391 = _3382;
        _3388 = _3386;
        _3384 = _3386;
        _3380 = _3382;
        _3376 = _3378;
    }
    float4 _3374;
    do
    {
        if (_1103._m5.x == 4294967295u)
        {
            _3374 = float4(1.0);
            break;
        }
        uint _1705 = _1103._m5.x;
        uint _1709 = _1103._m7.x;
        _3374 = _143[_1705].sample(_152[_1709], in.m_161);
        break;
    } while(false);
    float4 _1140 = _1103._m2 * _3374;
    float4 _3430;
    if (_1114)
    {
        float _3393;
        do
        {
            if (_3388 == 0.0)
            {
                _3393 = 32.0;
                break;
            }
            uint _1785 = _1103._m9.x;
            uint _1789 = _1103._m9.z;
            float2 _1795 = float2(int2(_143[_1785].get_width(), _143[_1785].get_height()));
            _3393 = fast::max(log2(_3388 * fast::max(_1795.x, _1795.y)), 0.0);
            break;
        } while(false);
        uint _1815 = _1103._m9.x;
        uint _1819 = _1103._m9.z;
        float _1860 = -_3391.y;
        float2 _1861 = float2(_3391.z, _1860);
        float2 _1870 = float2(_3391.x, -_3391.z);
        float2 _1879 = float2(_3391.x, _1860);
        float3 _1153 = _1140.xyz * mix(float3(1.0), (((_143[_1815].sample(_152[_1819], _1861) * _3380.x) + (_143[_1815].sample(_152[_1819], _1870) * _3380.y)) + (_143[_1815].sample(_152[_1819], _1879) * _3380.z)).xyz / fast::max((((_143[_1815].sample(_152[_1819], _1861, level(_3393)) * _3380.x) + (_143[_1815].sample(_152[_1819], _1870, level(_3393)) * _3380.y)) + (_143[_1815].sample(_152[_1819], _1879, level(_3393)) * _3380.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_3384));
        float4 _3291 = _1140;
        _3291.x = _1153.x;
        _3291.y = _1153.y;
        _3291.z = _1153.z;
        _3430 = _3291;
    }
    else
    {
        _3430 = _1140;
    }
    float4 _3395;
    do
    {
        if (_1103._m5.y == 4294967295u)
        {
            _3395 = float4(1.0);
            break;
        }
        uint _2006 = _1103._m5.y;
        uint _2010 = _1103._m7.y;
        _3395 = _143[_2006].sample(_152[_2010], in.m_161);
        break;
    } while(false);
    float4 _3396;
    do
    {
        if (_1103._m5.w == 4294967295u)
        {
            _3396 = float4(1.0);
            break;
        }
        uint _2029 = _1103._m5.w;
        uint _2033 = _1103._m7.w;
        _3396 = _143[_2029].sample(_152[_2033], in.m_161);
        break;
    } while(false);
    float3 _2054 = fast::normalize(in.m_817);
    float3 _3419;
    if (_1103._m5.z != 4294967295u)
    {
        float3 _2068 = fast::normalize(in.m_828.xyz - (_2054 * dot(_2054, in.m_828.xyz)));
        float4 _3417;
        do
        {
            if (_1103._m5.z == 4294967295u)
            {
                _3417 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2139 = _1103._m5.z;
            uint _2143 = _1103._m7.z;
            _3417 = _143[_2139].sample(_152[_2143], in.m_161);
            break;
        } while(false);
        float3 _2083 = (_3417.xyz * 2.0) - float3(1.0);
        float2 _2088 = _2083.xy * _1103._m4.z;
        _3419 = fast::normalize(((_2068 * _2088.x) + ((cross(_2054, _2068) * in.m_828.w) * _2088.y)) + (_2054 * _2083.z));
    }
    else
    {
        _3419 = _2054;
    }
    float3 _3421;
    if (_1103._m9.y != 4294967295u)
    {
        float _3420;
        do
        {
            if (_3388 == 0.0)
            {
                _3420 = 32.0;
                break;
            }
            uint _2263 = _1103._m9.y;
            uint _2267 = _1103._m9.w;
            float2 _2273 = float2(int2(_143[_2263].get_width(), _143[_2263].get_height()));
            _3420 = fast::max(log2(_3388 * fast::max(_2273.x, _2273.y)), 0.0);
            break;
        } while(false);
        uint _2293 = _1103._m9.y;
        uint _2297 = _1103._m9.w;
        float _2338 = -_3391.y;
        float2 _2339 = float2(_3391.z, _2338);
        float2 _2348 = float2(_3391.x, -_3391.z);
        float2 _2357 = float2(_3391.x, _2338);
        float3 _2442 = (_143[_2293].sample(_152[_2297], _2339).xyz * 2.0) - float3(1.0);
        float3 _2457 = (_143[_2293].sample(_152[_2297], _2339, level(_3420)).xyz * 2.0) - float3(1.0);
        float3 _2472 = (_143[_2293].sample(_152[_2297], _2348).xyz * 2.0) - float3(1.0);
        float3 _2487 = (_143[_2293].sample(_152[_2297], _2348, level(_3420)).xyz * 2.0) - float3(1.0);
        float2 _2210 = (_2472.xy / float2(fast::max(_2472.z, 0.001000000047497451305389404296875))) - (_2487.xy / float2(fast::max(_2487.z, 0.001000000047497451305389404296875)));
        float3 _2502 = (_143[_2293].sample(_152[_2297], _2357).xyz * 2.0) - float3(1.0);
        float3 _2517 = (_143[_2293].sample(_152[_2297], _2357, level(_3420)).xyz * 2.0) - float3(1.0);
        _3421 = fast::normalize(_3419 + ((_3376 * (((float3(0.0, ((_2442.xy / float2(fast::max(_2442.z, 0.001000000047497451305389404296875))) - (_2457.xy / float2(fast::max(_2457.z, 0.001000000047497451305389404296875)))).yx) * _3380.x) + (float3(_2210.x, 0.0, _2210.y) * _3380.y)) + (float3((_2502.xy / float2(fast::max(_2502.z, 0.001000000047497451305389404296875))) - (_2517.xy / float2(fast::max(_2517.z, 0.001000000047497451305389404296875))), 0.0) * _3380.z))) * _3384));
    }
    else
    {
        _3421 = _3419;
    }
    float3 _3422;
    if (gl_FrontFacing)
    {
        _3422 = _3421;
    }
    else
    {
        _3422 = -_3421;
    }
    float4 _3423;
    do
    {
        if (_1103._m6.x == 4294967295u)
        {
            _3423 = float4(1.0);
            break;
        }
        uint _2536 = _1103._m6.x;
        uint _2540 = _1103._m8.x;
        _3423 = _143[_2536].sample(_152[_2540], in.m_161);
        break;
    } while(false);
    float _3463;
    if (_1111._m11 != 0u)
    {
        float _1220 = fwidth(_3430.w);
        float _1224 = fast::clamp(((_3430.w - _1103._m3.w) / fast::max(_1220, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
        if (_1224 <= 0.0)
        {
            discard_fragment();
        }
        _3463 = _1224;
    }
    else
    {
        if (_3430.w < _1103._m3.w)
        {
            discard_fragment();
        }
        _3463 = 1.0;
    }
    float _1244 = fast::clamp(_1103._m4.x * _3395.z, 0.0, 1.0);
    float _1252 = fast::clamp(_1103._m4.y * _3395.y, 0.04500000178813934326171875, 1.0);
    float _1256 = _1252 * _1252;
    float3 _1264 = fast::normalize(_1111._m1.xyz - in.m_1261);
    float3 _1273 = (_3430.xyz * _1111._m0.xyz) * (1.0 + (_1103._m4.w * (_3396.x - 1.0)));
    float3 _3458;
    if (_1111._m2.w != 0.0)
    {
        float _3439;
        do
        {
            if (_1111._m6 == 4294967295u)
            {
                _3439 = 1.0;
                break;
            }
            if (distance(in.m_1261, _1111._m1.xyz) > _1111._m9)
            {
                _3439 = 1.0;
                break;
            }
            float4 _2589 = _1111._m7 * float4(in.m_1261 + ((_2054 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1111._m8 * 1.5)), 1.0);
            float3 _2595 = _2589.xyz / float3(_2589.w);
            float2 _2600 = (_2595.xy * 0.5) + float2(0.5);
            bool _2603 = any(_2600 < float2(0.0));
            bool _2610;
            if (!_2603)
            {
                _2610 = any(_2600 > float2(1.0));
            }
            else
            {
                _2610 = _2603;
            }
            bool _2617;
            if (!_2610)
            {
                _2617 = _2595.z > 1.0;
            }
            else
            {
                _2617 = _2610;
            }
            if (_2617)
            {
                _3439 = 1.0;
                break;
            }
            float2 _2633 = float2(1.0) / float2(int2(_143[_1111._m6].get_width(), _143[_1111._m6].get_height()));
            int _3434;
            float _3435;
            _3435 = 0.0;
            _3434 = -1;
            float _3438;
            for (; _3434 <= 1; _3435 = _3438, _3434++)
            {
                _3438 = _3435;
                for (int _3436 = -1; _3436 <= 1; )
                {
                    _3438 += float(_2595.z <= _143[_1111._m6].sample(_152[_1111._m10], (_2600 + (float2(float(_3436), float(_3434)) * _2633))).x);
                    _3436++;
                    continue;
                }
            }
            _3439 = _3435 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3445;
        do
        {
            float _2704 = dot(_3422, _1111._m2.xyz);
            if (_2704 <= 0.0)
            {
                _3445 = float3(0.0);
                break;
            }
            float _2712 = fast::max(dot(_3422, _1264), 9.9999997473787516355514526367188e-05);
            float3 _2716 = fast::normalize(_1111._m2.xyz + _1264);
            float3 _2720 = mix(float3(0.039999999105930328369140625), _3430.xyz, float3(_1244));
            float3 _2769 = _2720 + ((float3(1.0) - _2720) * powr(1.0 - fast::max(dot(_1264, _2716), 0.0), 5.0));
            float _2730 = fast::max(dot(_3422, _2716), 0.0);
            float _2776 = _1256 * _1256;
            float _2783 = ((_2730 * _2730) * (_2776 - 1.0)) + 1.0;
            float _2803 = 1.0 - _2776;
            _3445 = ((((((float3(1.0) - _2769) * (1.0 - _1244)) * _3430.xyz) * float3(0.3183098733425140380859375)) + (_2769 * ((_2776 / ((3.1415927410125732421875 * _2783) * _2783)) * (0.5 / ((_2704 * sqrt(((_2712 * _2712) * _2803) + _2776)) + (_2712 * sqrt(((_2704 * _2704) * _2803) + _2776))))))) * (_1111._m3.xyz * _3439)) * _2704;
            break;
        } while(false);
        _3458 = _1273 + _3445;
    }
    else
    {
        _3458 = _1273;
    }
    uint2 _3455;
    if (_1111._m5 > 0u)
    {
        uint2 _1338 = min(uint2(gl_FragCoord.xy / _1111._m15), uint2(15u, 8u));
        float _1348 = dot(_1111._m14.xyz, in.m_1261) + _1111._m14.w;
        float _3452;
        if (_1111._m18 != 0u)
        {
            _3452 = log(fast::max(_1348, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3452 = _1348;
        }
        _3455 = _1093._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3452 * _1111._m16) - _1111._m17), 0.0, 23.0)) * 9u) + _1338.y) * 16u) + _1338.x];
    }
    else
    {
        _3455 = uint2(0u);
    }
    float3 _3456;
    _3456 = _3458;
    float3 _1490;
    for (uint _3453 = 0u; _3453 < _3455.y; _3456 = _1490, _3453++)
    {
        uint _1418 = _3455.x + _3453;
        _1422 _1434;
        _1434._m0 = _1093._m3->_m0._m4->_m0[_1093._m3->_m0._m13->_m0[_1418]]._m0;
        _1434._m1 = _1093._m3->_m0._m4->_m0[_1093._m3->_m0._m13->_m0[_1418]]._m1;
        float3 _1440 = _1434._m0.xyz - in.m_1261;
        float _1445 = fast::max(dot(_1440, _1440), 9.9999997473787516355514526367188e-05);
        float _1453 = _1445 / (_1434._m0.w * _1434._m0.w);
        float _1459 = fast::clamp(1.0 - (_1453 * _1453), 0.0, 1.0);
        float3 _1473 = _1440 * rsqrt(_1445);
        float3 _3476;
        do
        {
            float _2845 = dot(_3422, _1473);
            if (_2845 <= 0.0)
            {
                _3476 = float3(0.0);
                break;
            }
            float _2853 = fast::max(dot(_3422, _1264), 9.9999997473787516355514526367188e-05);
            float3 _2857 = fast::normalize(_1473 + _1264);
            float3 _2861 = mix(float3(0.039999999105930328369140625), _3430.xyz, float3(_1244));
            float3 _2910 = _2861 + ((float3(1.0) - _2861) * powr(1.0 - fast::max(dot(_1264, _2857), 0.0), 5.0));
            float _2871 = fast::max(dot(_3422, _2857), 0.0);
            float _2917 = _1256 * _1256;
            float _2924 = ((_2871 * _2871) * (_2917 - 1.0)) + 1.0;
            float _2944 = 1.0 - _2917;
            _3476 = ((((((float3(1.0) - _2910) * (1.0 - _1244)) * _3430.xyz) * float3(0.3183098733425140380859375)) + (_2910 * ((_2917 / ((3.1415927410125732421875 * _2924) * _2924)) * (0.5 / ((_2845 * sqrt(((_2853 * _2853) * _2944) + _2917)) + (_2853 * sqrt(((_2845 * _2845) * _2944) + _2917))))))) * (_1434._m1.xyz * ((_1459 * _1459) / _1445))) * _2845;
            break;
        } while(false);
        _1490 = _3456 + _3476;
    }
    out.m_1497 = float4(_3456 + (_1103._m3.xyz * _3423.xyz), _3463);
    return out;
}

