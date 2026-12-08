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

struct _1404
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
    float4 m_1479 [[color(0)]];
};

struct main0_in
{
    float3 m_1244 [[user(locn0)]];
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
    float3 _1526 = dfdx(in.m_958);
    float3 _1528 = dfdy(in.m_958);
    float2 _1530 = dfdx(in.m_153);
    float2 _1532 = dfdy(in.m_153);
    bool _1535 = _1122._m5.x != 4294967295u;
    uint _3346;
    if (_1535)
    {
        _3346 = _1122._m5.x;
    }
    else
    {
        _3346 = _1122._m5.z;
    }
    uint _3347;
    if (_1535)
    {
        _3347 = _1122._m7.x;
    }
    else
    {
        _3347 = _1122._m7.z;
    }
    float _1560 = fast::max(length(_1526), length(_1528));
    float _1564 = fast::clamp(_1122._m10.y, 0.0, 1.0);
    float _3348;
    if (_3346 != 4294967295u)
    {
        uint _1570 = _3346;
        uint _1574 = _3347;
        float2 _1580 = float2(int2(_135[_1570].get_width(), _135[_1570].get_height()));
        _3348 = _1560 / fast::max(fast::max(length(_1530 * _1580), length(_1532 * _1580)), 9.9999999392252902907785028219223e-09);
    }
    else
    {
        _3348 = 0.0;
    }
    float3x3 _1621 = float3x3(fast::normalize(_1122._m0[0].xyz), fast::normalize(_1122._m0[1].xyz), fast::normalize(_1122._m0[2].xyz));
    float3 _1627 = fast::normalize(in.m_861);
    float3 _1629 = abs(transpose(_1621) * _1627);
    float3 _1632 = _1629 * _1629;
    float3 _1635 = _1632 * _1632;
    float3 _1646 = _1635 / float3((_1635.x + _1635.y) + _1635.z);
    float3 _1139 = in.m_958 * _1122._m10.x;
    float4 _3349;
    do
    {
        if (_1122._m5.x == 4294967295u)
        {
            _3349 = float4(1.0);
            break;
        }
        uint _1660 = _1122._m5.x;
        uint _1664 = _1122._m7.x;
        _3349 = _135[_1660].sample(_144[_1664], in.m_153);
        break;
    } while(false);
    float4 _1152 = _1122._m2 * _3349;
    float4 _3375;
    if (_1122._m9.x != 4294967295u)
    {
        uint _1697 = _1122._m9.x;
        uint _1701 = _1122._m9.z;
        float2 _1707 = float2(int2(_135[_1697].get_width(), _135[_1697].get_height()));
        float _3350;
        do
        {
            if (_3348 == 0.0)
            {
                _3350 = 32.0;
                break;
            }
            _3350 = fast::max(log2((fast::max(_3348, _1560) * _1122._m10.x) * fast::max(_1707.x, _1707.y)), 0.0);
            break;
        } while(false);
        float _1868 = _1139.z;
        float _1871 = -_1139.y;
        float2 _1872 = float2(_1868, _1871);
        float4 _1785 = _135[_1697].sample(_144[_1701], _1872);
        float _1877 = _1139.x;
        float2 _1881 = float2(_1877, -_1868);
        float4 _1797 = _135[_1697].sample(_144[_1701], _1881);
        float2 _1890 = float2(_1877, _1871);
        float4 _1809 = _135[_1697].sample(_144[_1701], _1890);
        float _1853 = _1646.x;
        float _1857 = _1646.y;
        float _1862 = _1646.z;
        float4 _3354;
        float4 _3355;
        float4 _3356;
        if (_3350 < 0.0)
        {
            _3356 = _135[_1697].sample(_144[_1701], _1890);
            _3355 = _135[_1697].sample(_144[_1701], _1881);
            _3354 = _135[_1697].sample(_144[_1701], _1872);
        }
        else
        {
            _3356 = _135[_1697].sample(_144[_1701], _1890, level(_3350));
            _3355 = _135[_1697].sample(_144[_1701], _1881, level(_3350));
            _3354 = _135[_1697].sample(_144[_1701], _1872, level(_3350));
        }
        float3 _1167 = _1152.xyz * mix(float3(1.0), (((_1785 * _1853) + (_1797 * _1857)) + (_1809 * _1862)).xyz / fast::max((((_3354 * _1853) + (_3355 * _1857)) + (_3356 * _1862)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_1564));
        float4 _3275;
        _3275.x = _1167.x;
        _3275.y = _1167.y;
        _3275.z = _1167.z;
        _3375 = _3275;
    }
    else
    {
        _3375 = _1152;
    }
    float4 _3360;
    do
    {
        if (_1122._m5.y == 4294967295u)
        {
            _3360 = float4(1.0);
            break;
        }
        uint _2089 = _1122._m5.y;
        uint _2093 = _1122._m7.y;
        _3360 = _135[_2089].sample(_144[_2093], in.m_153);
        break;
    } while(false);
    float4 _3361;
    do
    {
        if (_1122._m5.w == 4294967295u)
        {
            _3361 = float4(1.0);
            break;
        }
        uint _2112 = _1122._m5.w;
        uint _2116 = _1122._m7.w;
        _3361 = _135[_2112].sample(_144[_2116], in.m_153);
        break;
    } while(false);
    float3 _3364;
    if (_1122._m5.z != 4294967295u)
    {
        float3 _2152 = fast::normalize(in.m_872.xyz - (_1627 * dot(_1627, in.m_872.xyz)));
        float4 _3362;
        do
        {
            if (_1122._m5.z == 4294967295u)
            {
                _3362 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2224 = _1122._m5.z;
            uint _2228 = _1122._m7.z;
            _3362 = _135[_2224].sample(_144[_2228], in.m_153);
            break;
        } while(false);
        float3 _2167 = (_3362.xyz * 2.0) - float3(1.0);
        float2 _2172 = _2167.xy * _1122._m4.z;
        _3364 = fast::normalize(((_2152 * _2172.x) + ((cross(_1627, _2152) * in.m_872.w) * _2172.y)) + (_1627 * _2167.z));
    }
    else
    {
        _3364 = _1627;
    }
    float3 _3366;
    if (_1122._m9.y != 4294967295u)
    {
        uint _2265 = _1122._m9.y;
        uint _2269 = _1122._m9.w;
        float2 _2275 = float2(int2(_135[_2265].get_width(), _135[_2265].get_height()));
        float _3365;
        do
        {
            if (_3348 == 0.0)
            {
                _3365 = 32.0;
                break;
            }
            _3365 = fast::max(log2((fast::max(_3348, _1560) * _1122._m10.x) * fast::max(_2275.x, _2275.y)), 0.0);
            break;
        } while(false);
        float _2430 = _1139.z;
        float _2433 = -_1139.y;
        float2 _2434 = float2(_2430, _2433);
        float3 _2443 = (_135[_2265].sample(_144[_2269], _2434, level(_3365)).xyz * 2.0) - float3(1.0);
        float _2454 = _1139.x;
        float2 _2458 = float2(_2454, -_2430);
        float3 _2467 = (_135[_2265].sample(_144[_2269], _2458, level(_3365)).xyz * 2.0) - float3(1.0);
        float2 _2482 = float2(_2454, _2433);
        float3 _2491 = (_135[_2265].sample(_144[_2269], _2482, level(_3365)).xyz * 2.0) - float3(1.0);
        float3 _2515 = (_135[_2265].sample(_144[_2269], _2434).xyz * 2.0) - float3(1.0);
        float3 _2539 = (_135[_2265].sample(_144[_2269], _2458).xyz * 2.0) - float3(1.0);
        float2 _2351 = (_2539.xy / float2(fast::max(_2539.z, 0.001000000047497451305389404296875))) - (_2467.xy / float2(fast::max(_2467.z, 0.001000000047497451305389404296875)));
        float3 _2563 = (_135[_2265].sample(_144[_2269], _2482).xyz * 2.0) - float3(1.0);
        _3366 = fast::normalize(_3364 + ((_1621 * (((float3(0.0, ((_2515.xy / float2(fast::max(_2515.z, 0.001000000047497451305389404296875))) - (_2443.xy / float2(fast::max(_2443.z, 0.001000000047497451305389404296875)))).yx) * _1646.x) + (float3(_2351.x, 0.0, _2351.y) * _1646.y)) + (float3((_2563.xy / float2(fast::max(_2563.z, 0.001000000047497451305389404296875))) - (_2491.xy / float2(fast::max(_2491.z, 0.001000000047497451305389404296875))), 0.0) * _1646.z))) * _1564));
    }
    else
    {
        _3366 = _3364;
    }
    float3 _3367;
    if (gl_FrontFacing)
    {
        _3367 = _3366;
    }
    else
    {
        _3367 = -_3366;
    }
    float4 _3368;
    do
    {
        if (_1122._m6.x == 4294967295u)
        {
            _3368 = float4(1.0);
            break;
        }
        uint _2582 = _1122._m6.x;
        uint _2586 = _1122._m8.x;
        _3368 = _135[_2582].sample(_144[_2586], in.m_153);
        break;
    } while(false);
    float _1227 = fast::clamp(_1122._m4.x * _3360.z, 0.0, 1.0);
    float _1235 = fast::clamp(_1122._m4.y * _3360.y, 0.04500000178813934326171875, 1.0);
    float _1239 = _1235 * _1235;
    float3 _1247 = fast::normalize(_1130._m1.xyz - in.m_1244);
    float3 _1256 = (_3375.xyz * _1130._m0.xyz) * (1.0 + (_1122._m4.w * (_3361.x - 1.0)));
    float3 _3402;
    if (_1130._m2.w != 0.0)
    {
        float _3383;
        do
        {
            if (_1130._m6 == 4294967295u)
            {
                _3383 = 1.0;
                break;
            }
            if (distance(in.m_1244, _1130._m1.xyz) > _1130._m9)
            {
                _3383 = 1.0;
                break;
            }
            float4 _2635 = _1130._m7 * float4(in.m_1244 + ((_1627 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1130._m8 * 1.5)), 1.0);
            float3 _2641 = _2635.xyz / float3(_2635.w);
            float2 _2646 = (_2641.xy * 0.5) + float2(0.5);
            bool _2649 = any(_2646 < float2(0.0));
            bool _2656;
            if (!_2649)
            {
                _2656 = any(_2646 > float2(1.0));
            }
            else
            {
                _2656 = _2649;
            }
            bool _2663;
            if (!_2656)
            {
                _2663 = _2641.z > 1.0;
            }
            else
            {
                _2663 = _2656;
            }
            if (_2663)
            {
                _3383 = 1.0;
                break;
            }
            float2 _2679 = float2(1.0) / float2(int2(_135[_1130._m6].get_width(), _135[_1130._m6].get_height()));
            int _3378;
            float _3379;
            _3379 = 0.0;
            _3378 = -1;
            float _3382;
            for (; _3378 <= 1; _3379 = _3382, _3378++)
            {
                _3382 = _3379;
                for (int _3380 = -1; _3380 <= 1; )
                {
                    _3382 += float(_2641.z <= _135[_1130._m6].sample(_144[_1130._m10], (_2646 + (float2(float(_3380), float(_3378)) * _2679))).x);
                    _3380++;
                    continue;
                }
            }
            _3383 = _3379 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3389;
        do
        {
            float _2750 = dot(_3367, _1130._m2.xyz);
            if (_2750 <= 0.0)
            {
                _3389 = float3(0.0);
                break;
            }
            float _2758 = fast::max(dot(_3367, _1247), 9.9999997473787516355514526367188e-05);
            float3 _2762 = fast::normalize(_1130._m2.xyz + _1247);
            float3 _2766 = mix(float3(0.039999999105930328369140625), _3375.xyz, float3(_1227));
            float3 _2815 = _2766 + ((float3(1.0) - _2766) * powr(1.0 - fast::max(dot(_1247, _2762), 0.0), 5.0));
            float _2776 = fast::max(dot(_3367, _2762), 0.0);
            float _2822 = _1239 * _1239;
            float _2829 = ((_2776 * _2776) * (_2822 - 1.0)) + 1.0;
            float _2849 = 1.0 - _2822;
            _3389 = ((((((float3(1.0) - _2815) * (1.0 - _1227)) * _3375.xyz) * float3(0.3183098733425140380859375)) + (_2815 * ((_2822 / ((3.1415927410125732421875 * _2829) * _2829)) * (0.5 / ((_2750 * sqrt(((_2758 * _2758) * _2849) + _2822)) + (_2758 * sqrt(((_2750 * _2750) * _2849) + _2822))))))) * (_1130._m3.xyz * _3383)) * _2750;
            break;
        } while(false);
        _3402 = _1256 + _3389;
    }
    else
    {
        _3402 = _1256;
    }
    uint2 _3399;
    if (_1130._m5 > 0u)
    {
        uint2 _1320 = min(uint2(gl_FragCoord.xy / _1130._m15), uint2(15u, 8u));
        float _1330 = dot(_1130._m14.xyz, in.m_1244) + _1130._m14.w;
        float _3396;
        if (_1130._m18 != 0u)
        {
            _3396 = log(fast::max(_1330, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3396 = _1330;
        }
        _3399 = _1112._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3396 * _1130._m16) - _1130._m17), 0.0, 23.0)) * 9u) + _1320.y) * 16u) + _1320.x];
    }
    else
    {
        _3399 = uint2(0u);
    }
    float3 _3400;
    _3400 = _3402;
    float3 _1472;
    for (uint _3397 = 0u; _3397 < _3399.y; _3400 = _1472, _3397++)
    {
        uint _1400 = _3399.x + _3397;
        _1404 _1416;
        _1416._m0 = _1112._m3->_m0._m4->_m0[_1112._m3->_m0._m13->_m0[_1400]]._m0;
        _1416._m1 = _1112._m3->_m0._m4->_m0[_1112._m3->_m0._m13->_m0[_1400]]._m1;
        float3 _1422 = _1416._m0.xyz - in.m_1244;
        float _1427 = fast::max(dot(_1422, _1422), 9.9999997473787516355514526367188e-05);
        float _1435 = _1427 / (_1416._m0.w * _1416._m0.w);
        float _1441 = fast::clamp(1.0 - (_1435 * _1435), 0.0, 1.0);
        float3 _1455 = _1422 * rsqrt(_1427);
        float3 _3409;
        do
        {
            float _2891 = dot(_3367, _1455);
            if (_2891 <= 0.0)
            {
                _3409 = float3(0.0);
                break;
            }
            float _2899 = fast::max(dot(_3367, _1247), 9.9999997473787516355514526367188e-05);
            float3 _2903 = fast::normalize(_1455 + _1247);
            float3 _2907 = mix(float3(0.039999999105930328369140625), _3375.xyz, float3(_1227));
            float3 _2956 = _2907 + ((float3(1.0) - _2907) * powr(1.0 - fast::max(dot(_1247, _2903), 0.0), 5.0));
            float _2917 = fast::max(dot(_3367, _2903), 0.0);
            float _2963 = _1239 * _1239;
            float _2970 = ((_2917 * _2917) * (_2963 - 1.0)) + 1.0;
            float _2990 = 1.0 - _2963;
            _3409 = ((((((float3(1.0) - _2956) * (1.0 - _1227)) * _3375.xyz) * float3(0.3183098733425140380859375)) + (_2956 * ((_2963 / ((3.1415927410125732421875 * _2970) * _2970)) * (0.5 / ((_2891 * sqrt(((_2899 * _2899) * _2990) + _2963)) + (_2899 * sqrt(((_2891 * _2891) * _2990) + _2963))))))) * (_1416._m1.xyz * ((_1441 * _1441) / _1427))) * _2891;
            break;
        } while(false);
        _1472 = _3400 + _3409;
    }
    out.m_1479 = float4(_3400 + (_1122._m3.xyz * _3368.xyz), 1.0);
    return out;
}

