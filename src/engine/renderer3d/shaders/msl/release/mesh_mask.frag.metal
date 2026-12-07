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

struct _1421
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
    float4 m_1508 [[color(0)]];
};

struct main0_in
{
    float3 m_1246 [[user(locn0)]];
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
    float3 _1556 = dfdx(in.m_946);
    float3 _1558 = dfdy(in.m_946);
    float2 _1560 = dfdx(in.m_153);
    float2 _1562 = dfdy(in.m_153);
    bool _1565 = _1120._m5.x != 4294967295u;
    uint _3324;
    if (_1565)
    {
        _3324 = _1120._m5.x;
    }
    else
    {
        _3324 = _1120._m5.z;
    }
    uint _3325;
    if (_1565)
    {
        _3325 = _1120._m7.x;
    }
    else
    {
        _3325 = _1120._m7.z;
    }
    float _1588 = fast::clamp(_1120._m10.y, 0.0, 1.0);
    float _3326;
    float _3327;
    if (_3324 != 4294967295u)
    {
        uint _1594 = _3324;
        uint _1598 = _3325;
        float2 _1604 = float2(int2(_135[_1594].get_width(), _135[_1594].get_height()));
        float _1621 = fast::max(fast::max(length(_1560 * _1604), length(_1562 * _1604)), 9.9999999392252902907785028219223e-09);
        _3327 = fast::max(length(_1556), length(_1558)) / _1621;
        _3326 = _1588 * fast::clamp(((-1.0) - log2(_1621)) * 0.5, 0.0, 1.0);
    }
    else
    {
        _3327 = 0.0;
        _3326 = _1588;
    }
    float3x3 _1660 = float3x3(fast::normalize(_1120._m0[0].xyz), fast::normalize(_1120._m0[1].xyz), fast::normalize(_1120._m0[2].xyz));
    float3 _1666 = fast::normalize(in.m_848);
    float3 _1668 = abs(transpose(_1660) * _1666);
    float3 _1671 = _1668 * _1668;
    float3 _1674 = _1671 * _1671;
    float3 _1685 = _1674 / float3((_1674.x + _1674.y) + _1674.z);
    float3 _1137 = in.m_946 * _1120._m10.x;
    float4 _3328;
    do
    {
        if (_1120._m5.x == 4294967295u)
        {
            _3328 = float4(1.0);
            break;
        }
        uint _1699 = _1120._m5.x;
        uint _1703 = _1120._m7.x;
        _3328 = _135[_1699].sample(_144[_1703], in.m_153);
        break;
    } while(false);
    float4 _1150 = _1120._m2 * _3328;
    float4 _3339;
    if (_1120._m9.x != 4294967295u)
    {
        uint _1736 = _1120._m9.x;
        uint _1740 = _1120._m9.z;
        float2 _1746 = float2(int2(_135[_1736].get_width(), _135[_1736].get_height()));
        float _3329;
        do
        {
            if (_3327 == 0.0)
            {
                _3329 = 32.0;
                break;
            }
            _3329 = fast::max(log2((_3327 * _1120._m10.x) * fast::max(_1746.x, _1746.y)), 0.0);
            break;
        } while(false);
        float _1904 = _1137.z;
        float _1907 = -_1137.y;
        float2 _1908 = float2(_1904, _1907);
        float4 _1821 = _135[_1736].sample(_144[_1740], _1908);
        float _1913 = _1137.x;
        float2 _1917 = float2(_1913, -_1904);
        float4 _1833 = _135[_1736].sample(_144[_1740], _1917);
        float2 _1926 = float2(_1913, _1907);
        float4 _1845 = _135[_1736].sample(_144[_1740], _1926);
        float _1889 = _1685.x;
        float _1893 = _1685.y;
        float _1898 = _1685.z;
        float4 _3333;
        float4 _3334;
        float4 _3335;
        if (_3329 < 0.0)
        {
            _3335 = _135[_1736].sample(_144[_1740], _1926);
            _3334 = _135[_1736].sample(_144[_1740], _1917);
            _3333 = _135[_1736].sample(_144[_1740], _1908);
        }
        else
        {
            _3335 = _135[_1736].sample(_144[_1740], _1926, level(_3329));
            _3334 = _135[_1736].sample(_144[_1740], _1917, level(_3329));
            _3333 = _135[_1736].sample(_144[_1740], _1908, level(_3329));
        }
        float3 _1165 = _1150.xyz * mix(float3(1.0), (((_1821 * _1889) + (_1833 * _1893)) + (_1845 * _1898)).xyz / fast::max((((_3333 * _1889) + (_3334 * _1893)) + (_3335 * _1898)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_3326));
        float4 _3255 = _1150;
        _3255.x = _1165.x;
        _3255.y = _1165.y;
        _3255.z = _1165.z;
        _3339 = _3255;
    }
    else
    {
        _3339 = _1150;
    }
    float _3393;
    if (_1128._m11 != 0u)
    {
        float _1188 = fwidth(_3339.w);
        float _1192 = fast::clamp(((_3339.w - _1120._m3.w) / fast::max(_1188, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
        if (_1192 <= 0.0)
        {
            discard_fragment();
        }
        _3393 = _1192;
    }
    else
    {
        if (_3339.w < _1120._m3.w)
        {
            discard_fragment();
        }
        _3393 = 1.0;
    }
    float4 _3340;
    do
    {
        if (_1120._m5.y == 4294967295u)
        {
            _3340 = float4(1.0);
            break;
        }
        uint _2125 = _1120._m5.y;
        uint _2129 = _1120._m7.y;
        _3340 = _135[_2125].sample(_144[_2129], in.m_153);
        break;
    } while(false);
    float _1221 = fast::clamp(_1120._m4.x * _3340.z, 0.0, 1.0);
    float _1229 = fast::clamp(_1120._m4.y * _3340.y, 0.04500000178813934326171875, 1.0);
    float _1233 = _1229 * _1229;
    float3 _3343;
    if (_1120._m5.z != 4294967295u)
    {
        float3 _2165 = fast::normalize(in.m_859.xyz - (_1666 * dot(_1666, in.m_859.xyz)));
        float4 _3341;
        do
        {
            if (_1120._m5.z == 4294967295u)
            {
                _3341 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2237 = _1120._m5.z;
            uint _2241 = _1120._m7.z;
            _3341 = _135[_2237].sample(_144[_2241], in.m_153);
            break;
        } while(false);
        float3 _2180 = (_3341.xyz * 2.0) - float3(1.0);
        float2 _2185 = _2180.xy * _1120._m4.z;
        _3343 = fast::normalize(((_2165 * _2185.x) + ((cross(_1666, _2165) * in.m_859.w) * _2185.y)) + (_1666 * _2180.z));
    }
    else
    {
        _3343 = _1666;
    }
    float3 _3345;
    if (_1120._m9.y != 4294967295u)
    {
        uint _2278 = _1120._m9.y;
        uint _2282 = _1120._m9.w;
        float2 _2288 = float2(int2(_135[_2278].get_width(), _135[_2278].get_height()));
        float _3344;
        do
        {
            if (_3327 == 0.0)
            {
                _3344 = 32.0;
                break;
            }
            _3344 = fast::max(log2((_3327 * _1120._m10.x) * fast::max(_2288.x, _2288.y)), 0.0);
            break;
        } while(false);
        float _2440 = _1137.z;
        float _2443 = -_1137.y;
        float2 _2444 = float2(_2440, _2443);
        float _2456 = _1137.x;
        float2 _2460 = float2(_2456, -_2440);
        float2 _2476 = float2(_2456, _2443);
        float2 _2364 = ((_135[_2278].sample(_144[_2282], _2460).xy * 2.0) - float2(1.0)) - ((_135[_2278].sample(_144[_2282], _2460, level(_3344)).xy * 2.0) - float2(1.0));
        _3345 = fast::normalize(_3343 + ((_1660 * (((float3(0.0, (((_135[_2278].sample(_144[_2282], _2444).xy * 2.0) - float2(1.0)) - ((_135[_2278].sample(_144[_2282], _2444, level(_3344)).xy * 2.0) - float2(1.0))).yx) * _1685.x) + (float3(_2364.x, 0.0, _2364.y) * _1685.y)) + (float3(((_135[_2278].sample(_144[_2282], _2476).xy * 2.0) - float2(1.0)) - ((_135[_2278].sample(_144[_2282], _2476, level(_3344)).xy * 2.0) - float2(1.0)), 0.0) * _1685.z))) * _3326));
    }
    else
    {
        _3345 = _3343;
    }
    float3 _3346;
    if (gl_FrontFacing)
    {
        _3346 = _3345;
    }
    else
    {
        _3346 = -_3345;
    }
    float3 _1249 = fast::normalize(_1128._m1.xyz - in.m_1246);
    float4 _3347;
    do
    {
        if (_1120._m5.w == 4294967295u)
        {
            _3347 = float4(1.0);
            break;
        }
        uint _2544 = _1120._m5.w;
        uint _2548 = _1120._m7.w;
        _3347 = _135[_2544].sample(_144[_2548], in.m_153);
        break;
    } while(false);
    float3 _1273 = (_3339.xyz * _1128._m0.xyz) * (1.0 + (_1120._m4.w * (_3347.x - 1.0)));
    float3 _3382;
    if (_1128._m2.w != 0.0)
    {
        float _3361;
        do
        {
            if (_1128._m6 == 4294967295u)
            {
                _3361 = 1.0;
                break;
            }
            if (distance(in.m_1246, _1128._m1.xyz) > _1128._m9)
            {
                _3361 = 1.0;
                break;
            }
            float4 _2597 = _1128._m7 * float4(in.m_1246 + ((_1666 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1128._m8 * 1.5)), 1.0);
            float3 _2603 = _2597.xyz / float3(_2597.w);
            float2 _2608 = (_2603.xy * 0.5) + float2(0.5);
            bool _2611 = any(_2608 < float2(0.0));
            bool _2618;
            if (!_2611)
            {
                _2618 = any(_2608 > float2(1.0));
            }
            else
            {
                _2618 = _2611;
            }
            bool _2625;
            if (!_2618)
            {
                _2625 = _2603.z > 1.0;
            }
            else
            {
                _2625 = _2618;
            }
            if (_2625)
            {
                _3361 = 1.0;
                break;
            }
            float2 _2641 = float2(1.0) / float2(int2(_135[_1128._m6].get_width(), _135[_1128._m6].get_height()));
            int _3356;
            float _3357;
            _3357 = 0.0;
            _3356 = -1;
            float _3360;
            for (; _3356 <= 1; _3357 = _3360, _3356++)
            {
                _3360 = _3357;
                for (int _3358 = -1; _3358 <= 1; )
                {
                    _3360 += float(_2603.z <= _135[_1128._m6].sample(_144[_1128._m10], (_2608 + (float2(float(_3358), float(_3356)) * _2641))).x);
                    _3358++;
                    continue;
                }
            }
            _3361 = _3357 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3367;
        do
        {
            float _2712 = dot(_3346, _1128._m2.xyz);
            if (_2712 <= 0.0)
            {
                _3367 = float3(0.0);
                break;
            }
            float _2720 = fast::max(dot(_3346, _1249), 9.9999997473787516355514526367188e-05);
            float3 _2724 = fast::normalize(_1128._m2.xyz + _1249);
            float3 _2728 = mix(float3(0.039999999105930328369140625), _3339.xyz, float3(_1221));
            float3 _2777 = _2728 + ((float3(1.0) - _2728) * powr(1.0 - fast::max(dot(_1249, _2724), 0.0), 5.0));
            float _2738 = fast::max(dot(_3346, _2724), 0.0);
            float _2784 = _1233 * _1233;
            float _2791 = ((_2738 * _2738) * (_2784 - 1.0)) + 1.0;
            float _2811 = 1.0 - _2784;
            _3367 = ((((((float3(1.0) - _2777) * (1.0 - _1221)) * _3339.xyz) * float3(0.3183098733425140380859375)) + (_2777 * ((_2784 / ((3.1415927410125732421875 * _2791) * _2791)) * (0.5 / ((_2712 * sqrt(((_2720 * _2720) * _2811) + _2784)) + (_2720 * sqrt(((_2712 * _2712) * _2811) + _2784))))))) * (_1128._m3.xyz * _3361)) * _2712;
            break;
        } while(false);
        _3382 = _1273 + _3367;
    }
    else
    {
        _3382 = _1273;
    }
    uint2 _3377;
    if (_1128._m5 > 0u)
    {
        uint2 _1337 = min(uint2(gl_FragCoord.xy / _1128._m15), uint2(15u, 8u));
        float _1347 = dot(_1128._m14.xyz, in.m_1246) + _1128._m14.w;
        float _3374;
        if (_1128._m18 != 0u)
        {
            _3374 = log(fast::max(_1347, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3374 = _1347;
        }
        _3377 = _1110._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3374 * _1128._m16) - _1128._m17), 0.0, 23.0)) * 9u) + _1337.y) * 16u) + _1337.x];
    }
    else
    {
        _3377 = uint2(0u);
    }
    float3 _3380;
    _3380 = _3382;
    float3 _1489;
    for (uint _3375 = 0u; _3375 < _3377.y; _3380 = _1489, _3375++)
    {
        uint _1417 = _3377.x + _3375;
        _1421 _1433;
        _1433._m0 = _1110._m3->_m0._m4->_m0[_1110._m3->_m0._m13->_m0[_1417]]._m0;
        _1433._m1 = _1110._m3->_m0._m4->_m0[_1110._m3->_m0._m13->_m0[_1417]]._m1;
        float3 _1439 = _1433._m0.xyz - in.m_1246;
        float _1444 = fast::max(dot(_1439, _1439), 9.9999997473787516355514526367188e-05);
        float _1452 = _1444 / (_1433._m0.w * _1433._m0.w);
        float _1458 = fast::clamp(1.0 - (_1452 * _1452), 0.0, 1.0);
        float3 _1472 = _1439 * rsqrt(_1444);
        float3 _3408;
        do
        {
            float _2853 = dot(_3346, _1472);
            if (_2853 <= 0.0)
            {
                _3408 = float3(0.0);
                break;
            }
            float _2861 = fast::max(dot(_3346, _1249), 9.9999997473787516355514526367188e-05);
            float3 _2865 = fast::normalize(_1472 + _1249);
            float3 _2869 = mix(float3(0.039999999105930328369140625), _3339.xyz, float3(_1221));
            float3 _2918 = _2869 + ((float3(1.0) - _2869) * powr(1.0 - fast::max(dot(_1249, _2865), 0.0), 5.0));
            float _2879 = fast::max(dot(_3346, _2865), 0.0);
            float _2925 = _1233 * _1233;
            float _2932 = ((_2879 * _2879) * (_2925 - 1.0)) + 1.0;
            float _2952 = 1.0 - _2925;
            _3408 = ((((((float3(1.0) - _2918) * (1.0 - _1221)) * _3339.xyz) * float3(0.3183098733425140380859375)) + (_2918 * ((_2925 / ((3.1415927410125732421875 * _2932) * _2932)) * (0.5 / ((_2853 * sqrt(((_2861 * _2861) * _2952) + _2925)) + (_2861 * sqrt(((_2853 * _2853) * _2952) + _2925))))))) * (_1433._m1.xyz * ((_1458 * _1458) / _1444))) * _2853;
            break;
        } while(false);
        _1489 = _3380 + _3408;
    }
    float4 _3378;
    do
    {
        if (_1120._m6.x == 4294967295u)
        {
            _3378 = float4(1.0);
            break;
        }
        uint _2984 = _1120._m6.x;
        uint _2988 = _1120._m8.x;
        _3378 = _135[_2984].sample(_144[_2988], in.m_153);
        break;
    } while(false);
    out.m_1508 = float4(_3380 + (_1120._m3.xyz * _3378.xyz), _3393);
    return out;
}

