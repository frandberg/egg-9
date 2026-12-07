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
struct _1102;
struct _1106;
struct _1108;
struct _1104;
struct _1107;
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

struct _1099
{
    float4x4 _m0;
    device _1102* _m1;
    device _1106* _m2;
    device _1108* _m3;
};

struct _1100
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _1102
{
    _1100 _m0[1];
};

struct _1104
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

struct _1106
{
    _1104 _m0[1];
};

struct _1107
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

struct _1108
{
    _1107 _m0;
};

struct _1388
{
    float4 _m0;
    float4 _m1;
};

constant float4 _3364 = {};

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
    float4 m_1475 [[color(0)]];
};

struct main0_in
{
    float3 m_1213 [[user(locn0)]];
    float3 m_848 [[user(locn1)]];
    float4 m_859 [[user(locn2)]];
    float2 m_153 [[user(locn3)]];
    uint m_1115 [[user(locn4)]];
    float3 m_946 [[user(locn5)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _1099& _1110 [[buffer(2)]], bool gl_FrontFacing [[front_facing]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _135 {spvDescriptorSet0.m_135};
    spvDescriptorArray<sampler> _144 {spvDescriptorSet1.m_144};

    main0_out out = {};
    _102 _1120;
    _1120._m0 = _1110._m2->_m0[in.m_1115]._m0;
    _1120._m1[0] = _1110._m2->_m0[in.m_1115]._m1[0];
    _1120._m1[1] = _1110._m2->_m0[in.m_1115]._m1[1];
    _1120._m1[2] = _1110._m2->_m0[in.m_1115]._m1[2];
    _1120._m2 = _1110._m2->_m0[in.m_1115]._m2;
    _1120._m3 = _1110._m2->_m0[in.m_1115]._m3;
    _1120._m4 = _1110._m2->_m0[in.m_1115]._m4;
    _1120._m5 = _1110._m2->_m0[in.m_1115]._m5;
    _1120._m6 = _1110._m2->_m0[in.m_1115]._m6;
    _1120._m7 = _1110._m2->_m0[in.m_1115]._m7;
    _1120._m8 = _1110._m2->_m0[in.m_1115]._m8;
    _1120._m9 = _1110._m2->_m0[in.m_1115]._m9;
    _1120._m10 = _1110._m2->_m0[in.m_1115]._m10;
    _51 _1128;
    _1128._m0 = _1110._m3->_m0._m0;
    _1128._m1 = _1110._m3->_m0._m1;
    _1128._m2 = _1110._m3->_m0._m2;
    _1128._m3 = _1110._m3->_m0._m3;
    _1128._m5 = _1110._m3->_m0._m5;
    _1128._m6 = _1110._m3->_m0._m6;
    _1128._m7 = _1110._m3->_m0._m7;
    _1128._m8 = _1110._m3->_m0._m8;
    _1128._m9 = _1110._m3->_m0._m9;
    _1128._m10 = _1110._m3->_m0._m10;
    _1128._m11 = _1110._m3->_m0._m11;
    _1128._m14 = _1110._m3->_m0._m14;
    _1128._m15 = _1110._m3->_m0._m15;
    _1128._m16 = _1110._m3->_m0._m16;
    _1128._m17 = _1110._m3->_m0._m17;
    _1128._m18 = _1110._m3->_m0._m18;
    float3 _1523 = dfdx(in.m_946);
    float3 _1525 = dfdy(in.m_946);
    float2 _1527 = dfdx(in.m_153);
    float2 _1529 = dfdy(in.m_153);
    bool _1532 = _1120._m5.x != 4294967295u;
    uint _3286;
    if (_1532)
    {
        _3286 = _1120._m5.x;
    }
    else
    {
        _3286 = _1120._m5.z;
    }
    uint _3287;
    if (_1532)
    {
        _3287 = _1120._m7.x;
    }
    else
    {
        _3287 = _1120._m7.z;
    }
    float _1555 = fast::clamp(_1120._m10.y, 0.0, 1.0);
    float _3288;
    float _3289;
    if (_3286 != 4294967295u)
    {
        uint _1561 = _3286;
        uint _1565 = _3287;
        float2 _1571 = float2(int2(_135[_1561].get_width(), _135[_1561].get_height()));
        float _1588 = fast::max(fast::max(length(_1527 * _1571), length(_1529 * _1571)), 9.9999999392252902907785028219223e-09);
        _3289 = fast::max(length(_1523), length(_1525)) / _1588;
        _3288 = _1555 * fast::clamp(((-1.0) - log2(_1588)) * 0.5, 0.0, 1.0);
    }
    else
    {
        _3289 = 0.0;
        _3288 = _1555;
    }
    float3x3 _1627 = float3x3(fast::normalize(_1120._m0[0].xyz), fast::normalize(_1120._m0[1].xyz), fast::normalize(_1120._m0[2].xyz));
    float3 _1633 = fast::normalize(in.m_848);
    float3 _1635 = abs(transpose(_1627) * _1633);
    float3 _1638 = _1635 * _1635;
    float3 _1641 = _1638 * _1638;
    float3 _1652 = _1641 / float3((_1641.x + _1641.y) + _1641.z);
    float3 _1137 = in.m_946 * _1120._m10.x;
    float4 _3290;
    do
    {
        if (_1120._m5.x == 4294967295u)
        {
            _3290 = float4(1.0);
            break;
        }
        uint _1666 = _1120._m5.x;
        uint _1670 = _1120._m7.x;
        _3290 = _135[_1666].sample(_144[_1670], in.m_153);
        break;
    } while(false);
    float4 _1150 = _1120._m2 * _3290;
    float4 _3314;
    if (_1120._m9.x != 4294967295u)
    {
        uint _1703 = _1120._m9.x;
        uint _1707 = _1120._m9.z;
        float2 _1713 = float2(int2(_135[_1703].get_width(), _135[_1703].get_height()));
        float _3291;
        do
        {
            if (_3289 == 0.0)
            {
                _3291 = 32.0;
                break;
            }
            _3291 = fast::max(log2((_3289 * _1120._m10.x) * fast::max(_1713.x, _1713.y)), 0.0);
            break;
        } while(false);
        float _1871 = _1137.z;
        float _1874 = -_1137.y;
        float2 _1875 = float2(_1871, _1874);
        float4 _1788 = _135[_1703].sample(_144[_1707], _1875);
        float _1880 = _1137.x;
        float2 _1884 = float2(_1880, -_1871);
        float4 _1800 = _135[_1703].sample(_144[_1707], _1884);
        float2 _1893 = float2(_1880, _1874);
        float4 _1812 = _135[_1703].sample(_144[_1707], _1893);
        float _1856 = _1652.x;
        float _1860 = _1652.y;
        float _1865 = _1652.z;
        float4 _3295;
        float4 _3296;
        float4 _3297;
        if (_3291 < 0.0)
        {
            _3297 = _135[_1703].sample(_144[_1707], _1893);
            _3296 = _135[_1703].sample(_144[_1707], _1884);
            _3295 = _135[_1703].sample(_144[_1707], _1875);
        }
        else
        {
            _3297 = _135[_1703].sample(_144[_1707], _1893, level(_3291));
            _3296 = _135[_1703].sample(_144[_1707], _1884, level(_3291));
            _3295 = _135[_1703].sample(_144[_1707], _1875, level(_3291));
        }
        float3 _1165 = _1150.xyz * mix(float3(1.0), (((_1788 * _1856) + (_1800 * _1860)) + (_1812 * _1865)).xyz / fast::max((((_3295 * _1856) + (_3296 * _1860)) + (_3297 * _1865)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_3288));
        float4 _3221;
        _3221.x = _1165.x;
        _3221.y = _1165.y;
        _3221.z = _1165.z;
        _3314 = _3221;
    }
    else
    {
        _3314 = _1150;
    }
    float4 _3301;
    do
    {
        if (_1120._m5.y == 4294967295u)
        {
            _3301 = float4(1.0);
            break;
        }
        uint _2092 = _1120._m5.y;
        uint _2096 = _1120._m7.y;
        _3301 = _135[_2092].sample(_144[_2096], in.m_153);
        break;
    } while(false);
    float _1188 = fast::clamp(_1120._m4.x * _3301.z, 0.0, 1.0);
    float _1196 = fast::clamp(_1120._m4.y * _3301.y, 0.04500000178813934326171875, 1.0);
    float _1200 = _1196 * _1196;
    float3 _3304;
    if (_1120._m5.z != 4294967295u)
    {
        float3 _2132 = fast::normalize(in.m_859.xyz - (_1633 * dot(_1633, in.m_859.xyz)));
        float4 _3302;
        do
        {
            if (_1120._m5.z == 4294967295u)
            {
                _3302 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2204 = _1120._m5.z;
            uint _2208 = _1120._m7.z;
            _3302 = _135[_2204].sample(_144[_2208], in.m_153);
            break;
        } while(false);
        float3 _2147 = (_3302.xyz * 2.0) - float3(1.0);
        float2 _2152 = _2147.xy * _1120._m4.z;
        _3304 = fast::normalize(((_2132 * _2152.x) + ((cross(_1633, _2132) * in.m_859.w) * _2152.y)) + (_1633 * _2147.z));
    }
    else
    {
        _3304 = _1633;
    }
    float3 _3306;
    if (_1120._m9.y != 4294967295u)
    {
        uint _2245 = _1120._m9.y;
        uint _2249 = _1120._m9.w;
        float2 _2255 = float2(int2(_135[_2245].get_width(), _135[_2245].get_height()));
        float _3305;
        do
        {
            if (_3289 == 0.0)
            {
                _3305 = 32.0;
                break;
            }
            _3305 = fast::max(log2((_3289 * _1120._m10.x) * fast::max(_2255.x, _2255.y)), 0.0);
            break;
        } while(false);
        float _2407 = _1137.z;
        float _2410 = -_1137.y;
        float2 _2411 = float2(_2407, _2410);
        float _2423 = _1137.x;
        float2 _2427 = float2(_2423, -_2407);
        float2 _2443 = float2(_2423, _2410);
        float2 _2331 = ((_135[_2245].sample(_144[_2249], _2427).xy * 2.0) - float2(1.0)) - ((_135[_2245].sample(_144[_2249], _2427, level(_3305)).xy * 2.0) - float2(1.0));
        _3306 = fast::normalize(_3304 + ((_1627 * (((float3(0.0, (((_135[_2245].sample(_144[_2249], _2411).xy * 2.0) - float2(1.0)) - ((_135[_2245].sample(_144[_2249], _2411, level(_3305)).xy * 2.0) - float2(1.0))).yx) * _1652.x) + (float3(_2331.x, 0.0, _2331.y) * _1652.y)) + (float3(((_135[_2245].sample(_144[_2249], _2443).xy * 2.0) - float2(1.0)) - ((_135[_2245].sample(_144[_2249], _2443, level(_3305)).xy * 2.0) - float2(1.0)), 0.0) * _1652.z))) * _3288));
    }
    else
    {
        _3306 = _3304;
    }
    float3 _3307;
    if (gl_FrontFacing)
    {
        _3307 = _3306;
    }
    else
    {
        _3307 = -_3306;
    }
    float3 _1216 = fast::normalize(_1128._m1.xyz - in.m_1213);
    float4 _3308;
    do
    {
        if (_1120._m5.w == 4294967295u)
        {
            _3308 = float4(1.0);
            break;
        }
        uint _2511 = _1120._m5.w;
        uint _2515 = _1120._m7.w;
        _3308 = _135[_2511].sample(_144[_2515], in.m_153);
        break;
    } while(false);
    float3 _1240 = (_3314.xyz * _1128._m0.xyz) * (1.0 + (_1120._m4.w * (_3308.x - 1.0)));
    float3 _3343;
    if (_1128._m2.w != 0.0)
    {
        float _3322;
        do
        {
            if (_1128._m6 == 4294967295u)
            {
                _3322 = 1.0;
                break;
            }
            if (distance(in.m_1213, _1128._m1.xyz) > _1128._m9)
            {
                _3322 = 1.0;
                break;
            }
            float4 _2564 = _1128._m7 * float4(in.m_1213 + ((_1633 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1128._m8 * 1.5)), 1.0);
            float3 _2570 = _2564.xyz / float3(_2564.w);
            float2 _2575 = (_2570.xy * 0.5) + float2(0.5);
            bool _2578 = any(_2575 < float2(0.0));
            bool _2585;
            if (!_2578)
            {
                _2585 = any(_2575 > float2(1.0));
            }
            else
            {
                _2585 = _2578;
            }
            bool _2592;
            if (!_2585)
            {
                _2592 = _2570.z > 1.0;
            }
            else
            {
                _2592 = _2585;
            }
            if (_2592)
            {
                _3322 = 1.0;
                break;
            }
            float2 _2608 = float2(1.0) / float2(int2(_135[_1128._m6].get_width(), _135[_1128._m6].get_height()));
            int _3317;
            float _3318;
            _3318 = 0.0;
            _3317 = -1;
            float _3321;
            for (; _3317 <= 1; _3318 = _3321, _3317++)
            {
                _3321 = _3318;
                for (int _3319 = -1; _3319 <= 1; )
                {
                    _3321 += float(_2570.z <= _135[_1128._m6].sample(_144[_1128._m10], (_2575 + (float2(float(_3319), float(_3317)) * _2608))).x);
                    _3319++;
                    continue;
                }
            }
            _3322 = _3318 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3328;
        do
        {
            float _2679 = dot(_3307, _1128._m2.xyz);
            if (_2679 <= 0.0)
            {
                _3328 = float3(0.0);
                break;
            }
            float _2687 = fast::max(dot(_3307, _1216), 9.9999997473787516355514526367188e-05);
            float3 _2691 = fast::normalize(_1128._m2.xyz + _1216);
            float3 _2695 = mix(float3(0.039999999105930328369140625), _3314.xyz, float3(_1188));
            float3 _2744 = _2695 + ((float3(1.0) - _2695) * powr(1.0 - fast::max(dot(_1216, _2691), 0.0), 5.0));
            float _2705 = fast::max(dot(_3307, _2691), 0.0);
            float _2751 = _1200 * _1200;
            float _2758 = ((_2705 * _2705) * (_2751 - 1.0)) + 1.0;
            float _2778 = 1.0 - _2751;
            _3328 = ((((((float3(1.0) - _2744) * (1.0 - _1188)) * _3314.xyz) * float3(0.3183098733425140380859375)) + (_2744 * ((_2751 / ((3.1415927410125732421875 * _2758) * _2758)) * (0.5 / ((_2679 * sqrt(((_2687 * _2687) * _2778) + _2751)) + (_2687 * sqrt(((_2679 * _2679) * _2778) + _2751))))))) * (_1128._m3.xyz * _3322)) * _2679;
            break;
        } while(false);
        _3343 = _1240 + _3328;
    }
    else
    {
        _3343 = _1240;
    }
    uint2 _3338;
    if (_1128._m5 > 0u)
    {
        uint2 _1304 = min(uint2(gl_FragCoord.xy / _1128._m15), uint2(15u, 8u));
        float _1314 = dot(_1128._m14.xyz, in.m_1213) + _1128._m14.w;
        float _3335;
        if (_1128._m18 != 0u)
        {
            _3335 = log(fast::max(_1314, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3335 = _1314;
        }
        _3338 = _1110._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3335 * _1128._m16) - _1128._m17), 0.0, 23.0)) * 9u) + _1304.y) * 16u) + _1304.x];
    }
    else
    {
        _3338 = uint2(0u);
    }
    float3 _3341;
    _3341 = _3343;
    float3 _1456;
    for (uint _3336 = 0u; _3336 < _3338.y; _3341 = _1456, _3336++)
    {
        uint _1384 = _3338.x + _3336;
        _1388 _1400;
        _1400._m0 = _1110._m3->_m0._m4->_m0[_1110._m3->_m0._m13->_m0[_1384]]._m0;
        _1400._m1 = _1110._m3->_m0._m4->_m0[_1110._m3->_m0._m13->_m0[_1384]]._m1;
        float3 _1406 = _1400._m0.xyz - in.m_1213;
        float _1411 = fast::max(dot(_1406, _1406), 9.9999997473787516355514526367188e-05);
        float _1419 = _1411 / (_1400._m0.w * _1400._m0.w);
        float _1425 = fast::clamp(1.0 - (_1419 * _1419), 0.0, 1.0);
        float3 _1439 = _1406 * rsqrt(_1411);
        float3 _3350;
        do
        {
            float _2820 = dot(_3307, _1439);
            if (_2820 <= 0.0)
            {
                _3350 = float3(0.0);
                break;
            }
            float _2828 = fast::max(dot(_3307, _1216), 9.9999997473787516355514526367188e-05);
            float3 _2832 = fast::normalize(_1439 + _1216);
            float3 _2836 = mix(float3(0.039999999105930328369140625), _3314.xyz, float3(_1188));
            float3 _2885 = _2836 + ((float3(1.0) - _2836) * powr(1.0 - fast::max(dot(_1216, _2832), 0.0), 5.0));
            float _2846 = fast::max(dot(_3307, _2832), 0.0);
            float _2892 = _1200 * _1200;
            float _2899 = ((_2846 * _2846) * (_2892 - 1.0)) + 1.0;
            float _2919 = 1.0 - _2892;
            _3350 = ((((((float3(1.0) - _2885) * (1.0 - _1188)) * _3314.xyz) * float3(0.3183098733425140380859375)) + (_2885 * ((_2892 / ((3.1415927410125732421875 * _2899) * _2899)) * (0.5 / ((_2820 * sqrt(((_2828 * _2828) * _2919) + _2892)) + (_2828 * sqrt(((_2820 * _2820) * _2919) + _2892))))))) * (_1400._m1.xyz * ((_1425 * _1425) / _1411))) * _2820;
            break;
        } while(false);
        _1456 = _3341 + _3350;
    }
    float4 _3339;
    do
    {
        if (_1120._m6.x == 4294967295u)
        {
            _3339 = float4(1.0);
            break;
        }
        uint _2951 = _1120._m6.x;
        uint _2955 = _1120._m8.x;
        _3339 = _135[_2951].sample(_144[_2955], in.m_153);
        break;
    } while(false);
    out.m_1475 = float4(_3341 + (_1120._m3.xyz * _3339.xyz), 1.0);
    return out;
}

