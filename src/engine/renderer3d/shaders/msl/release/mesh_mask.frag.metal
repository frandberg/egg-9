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

struct _1428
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
    float4 m_1515 [[color(0)]];
};

struct main0_in
{
    float3 m_1253 [[user(locn0)]];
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
    float3 _1563 = dfdx(in.m_955);
    float3 _1565 = dfdy(in.m_955);
    float2 _1567 = dfdx(in.m_153);
    float2 _1569 = dfdy(in.m_153);
    bool _1572 = _1127._m5.x != 4294967295u;
    uint _3383;
    if (_1572)
    {
        _3383 = _1127._m5.x;
    }
    else
    {
        _3383 = _1127._m5.z;
    }
    uint _3384;
    if (_1572)
    {
        _3384 = _1127._m7.x;
    }
    else
    {
        _3384 = _1127._m7.z;
    }
    float _1595 = fast::clamp(_1127._m10.y, 0.0, 1.0);
    float _3385;
    float _3386;
    if (_3383 != 4294967295u)
    {
        uint _1601 = _3383;
        uint _1605 = _3384;
        float2 _1611 = float2(int2(_135[_1601].get_width(), _135[_1601].get_height()));
        float _1628 = fast::max(fast::max(length(_1567 * _1611), length(_1569 * _1611)), 9.9999999392252902907785028219223e-09);
        _3386 = fast::max(length(_1563), length(_1565)) / _1628;
        _3385 = _1595 * fast::clamp(-log2(_1628), 0.0, 1.0);
    }
    else
    {
        _3386 = 0.0;
        _3385 = _1595;
    }
    float3x3 _1665 = float3x3(fast::normalize(_1127._m0[0].xyz), fast::normalize(_1127._m0[1].xyz), fast::normalize(_1127._m0[2].xyz));
    float3 _1671 = fast::normalize(in.m_857);
    float3 _1673 = abs(transpose(_1665) * _1671);
    float3 _1676 = _1673 * _1673;
    float3 _1679 = _1676 * _1676;
    float3 _1690 = _1679 / float3((_1679.x + _1679.y) + _1679.z);
    float3 _1144 = in.m_955 * _1127._m10.x;
    float4 _3387;
    do
    {
        if (_1127._m5.x == 4294967295u)
        {
            _3387 = float4(1.0);
            break;
        }
        uint _1704 = _1127._m5.x;
        uint _1708 = _1127._m7.x;
        _3387 = _135[_1704].sample(_144[_1708], in.m_153);
        break;
    } while(false);
    float4 _1157 = _1127._m2 * _3387;
    float4 _3398;
    if (_1127._m9.x != 4294967295u)
    {
        uint _1741 = _1127._m9.x;
        uint _1745 = _1127._m9.z;
        float2 _1751 = float2(int2(_135[_1741].get_width(), _135[_1741].get_height()));
        float _3388;
        do
        {
            if (_3386 == 0.0)
            {
                _3388 = 32.0;
                break;
            }
            _3388 = fast::max(log2((_3386 * _1127._m10.x) * fast::max(_1751.x, _1751.y)), 0.0);
            break;
        } while(false);
        float _1909 = _1144.z;
        float _1912 = -_1144.y;
        float2 _1913 = float2(_1909, _1912);
        float4 _1826 = _135[_1741].sample(_144[_1745], _1913);
        float _1918 = _1144.x;
        float2 _1922 = float2(_1918, -_1909);
        float4 _1838 = _135[_1741].sample(_144[_1745], _1922);
        float2 _1931 = float2(_1918, _1912);
        float4 _1850 = _135[_1741].sample(_144[_1745], _1931);
        float _1894 = _1690.x;
        float _1898 = _1690.y;
        float _1903 = _1690.z;
        float4 _3392;
        float4 _3393;
        float4 _3394;
        if (_3388 < 0.0)
        {
            _3394 = _135[_1741].sample(_144[_1745], _1931);
            _3393 = _135[_1741].sample(_144[_1745], _1922);
            _3392 = _135[_1741].sample(_144[_1745], _1913);
        }
        else
        {
            _3394 = _135[_1741].sample(_144[_1745], _1931, level(_3388));
            _3393 = _135[_1741].sample(_144[_1745], _1922, level(_3388));
            _3392 = _135[_1741].sample(_144[_1745], _1913, level(_3388));
        }
        float3 _1172 = _1157.xyz * mix(float3(1.0), (((_1826 * _1894) + (_1838 * _1898)) + (_1850 * _1903)).xyz / fast::max((((_3392 * _1894) + (_3393 * _1898)) + (_3394 * _1903)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_3385));
        float4 _3308 = _1157;
        _3308.x = _1172.x;
        _3308.y = _1172.y;
        _3308.z = _1172.z;
        _3398 = _3308;
    }
    else
    {
        _3398 = _1157;
    }
    float _3452;
    if (_1135._m11 != 0u)
    {
        float _1195 = fwidth(_3398.w);
        float _1199 = fast::clamp(((_3398.w - _1127._m3.w) / fast::max(_1195, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
        if (_1199 <= 0.0)
        {
            discard_fragment();
        }
        _3452 = _1199;
    }
    else
    {
        if (_3398.w < _1127._m3.w)
        {
            discard_fragment();
        }
        _3452 = 1.0;
    }
    float4 _3399;
    do
    {
        if (_1127._m5.y == 4294967295u)
        {
            _3399 = float4(1.0);
            break;
        }
        uint _2130 = _1127._m5.y;
        uint _2134 = _1127._m7.y;
        _3399 = _135[_2130].sample(_144[_2134], in.m_153);
        break;
    } while(false);
    float _1228 = fast::clamp(_1127._m4.x * _3399.z, 0.0, 1.0);
    float _1236 = fast::clamp(_1127._m4.y * _3399.y, 0.04500000178813934326171875, 1.0);
    float _1240 = _1236 * _1236;
    float3 _3402;
    if (_1127._m5.z != 4294967295u)
    {
        float3 _2170 = fast::normalize(in.m_868.xyz - (_1671 * dot(_1671, in.m_868.xyz)));
        float4 _3400;
        do
        {
            if (_1127._m5.z == 4294967295u)
            {
                _3400 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _2242 = _1127._m5.z;
            uint _2246 = _1127._m7.z;
            _3400 = _135[_2242].sample(_144[_2246], in.m_153);
            break;
        } while(false);
        float3 _2185 = (_3400.xyz * 2.0) - float3(1.0);
        float2 _2190 = _2185.xy * _1127._m4.z;
        _3402 = fast::normalize(((_2170 * _2190.x) + ((cross(_1671, _2170) * in.m_868.w) * _2190.y)) + (_1671 * _2185.z));
    }
    else
    {
        _3402 = _1671;
    }
    float3 _3404;
    if (_1127._m9.y != 4294967295u)
    {
        uint _2283 = _1127._m9.y;
        uint _2287 = _1127._m9.w;
        float2 _2293 = float2(int2(_135[_2283].get_width(), _135[_2283].get_height()));
        float _3403;
        do
        {
            if (_3386 == 0.0)
            {
                _3403 = 32.0;
                break;
            }
            _3403 = fast::max(log2((_3386 * _1127._m10.x) * fast::max(_2293.x, _2293.y)), 0.0);
            break;
        } while(false);
        float _2445 = _1144.z;
        float _2448 = -_1144.y;
        float2 _2449 = float2(_2445, _2448);
        float3 _2458 = (_135[_2283].sample(_144[_2287], _2449, level(_3403)).xyz * 2.0) - float3(1.0);
        float _2469 = _1144.x;
        float2 _2473 = float2(_2469, -_2445);
        float3 _2482 = (_135[_2283].sample(_144[_2287], _2473, level(_3403)).xyz * 2.0) - float3(1.0);
        float2 _2497 = float2(_2469, _2448);
        float3 _2506 = (_135[_2283].sample(_144[_2287], _2497, level(_3403)).xyz * 2.0) - float3(1.0);
        float3 _2530 = (_135[_2283].sample(_144[_2287], _2449).xyz * 2.0) - float3(1.0);
        float3 _2554 = (_135[_2283].sample(_144[_2287], _2473).xyz * 2.0) - float3(1.0);
        float2 _2369 = (_2554.xy / float2(fast::max(_2554.z, 0.001000000047497451305389404296875))) - (_2482.xy / float2(fast::max(_2482.z, 0.001000000047497451305389404296875)));
        float3 _2578 = (_135[_2283].sample(_144[_2287], _2497).xyz * 2.0) - float3(1.0);
        _3404 = fast::normalize(_3402 + ((_1665 * (((float3(0.0, ((_2530.xy / float2(fast::max(_2530.z, 0.001000000047497451305389404296875))) - (_2458.xy / float2(fast::max(_2458.z, 0.001000000047497451305389404296875)))).yx) * _1690.x) + (float3(_2369.x, 0.0, _2369.y) * _1690.y)) + (float3((_2578.xy / float2(fast::max(_2578.z, 0.001000000047497451305389404296875))) - (_2506.xy / float2(fast::max(_2506.z, 0.001000000047497451305389404296875))), 0.0) * _1690.z))) * _3385));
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
    float3 _1256 = fast::normalize(_1135._m1.xyz - in.m_1253);
    float4 _3406;
    do
    {
        if (_1127._m5.w == 4294967295u)
        {
            _3406 = float4(1.0);
            break;
        }
        uint _2597 = _1127._m5.w;
        uint _2601 = _1127._m7.w;
        _3406 = _135[_2597].sample(_144[_2601], in.m_153);
        break;
    } while(false);
    float3 _1280 = (_3398.xyz * _1135._m0.xyz) * (1.0 + (_1127._m4.w * (_3406.x - 1.0)));
    float3 _3441;
    if (_1135._m2.w != 0.0)
    {
        float _3420;
        do
        {
            if (_1135._m6 == 4294967295u)
            {
                _3420 = 1.0;
                break;
            }
            if (distance(in.m_1253, _1135._m1.xyz) > _1135._m9)
            {
                _3420 = 1.0;
                break;
            }
            float4 _2650 = _1135._m7 * float4(in.m_1253 + ((_1671 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1135._m8 * 1.5)), 1.0);
            float3 _2656 = _2650.xyz / float3(_2650.w);
            float2 _2661 = (_2656.xy * 0.5) + float2(0.5);
            bool _2664 = any(_2661 < float2(0.0));
            bool _2671;
            if (!_2664)
            {
                _2671 = any(_2661 > float2(1.0));
            }
            else
            {
                _2671 = _2664;
            }
            bool _2678;
            if (!_2671)
            {
                _2678 = _2656.z > 1.0;
            }
            else
            {
                _2678 = _2671;
            }
            if (_2678)
            {
                _3420 = 1.0;
                break;
            }
            float2 _2694 = float2(1.0) / float2(int2(_135[_1135._m6].get_width(), _135[_1135._m6].get_height()));
            int _3415;
            float _3416;
            _3416 = 0.0;
            _3415 = -1;
            float _3419;
            for (; _3415 <= 1; _3416 = _3419, _3415++)
            {
                _3419 = _3416;
                for (int _3417 = -1; _3417 <= 1; )
                {
                    _3419 += float(_2656.z <= _135[_1135._m6].sample(_144[_1135._m10], (_2661 + (float2(float(_3417), float(_3415)) * _2694))).x);
                    _3417++;
                    continue;
                }
            }
            _3420 = _3416 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _3426;
        do
        {
            float _2765 = dot(_3405, _1135._m2.xyz);
            if (_2765 <= 0.0)
            {
                _3426 = float3(0.0);
                break;
            }
            float _2773 = fast::max(dot(_3405, _1256), 9.9999997473787516355514526367188e-05);
            float3 _2777 = fast::normalize(_1135._m2.xyz + _1256);
            float3 _2781 = mix(float3(0.039999999105930328369140625), _3398.xyz, float3(_1228));
            float3 _2830 = _2781 + ((float3(1.0) - _2781) * powr(1.0 - fast::max(dot(_1256, _2777), 0.0), 5.0));
            float _2791 = fast::max(dot(_3405, _2777), 0.0);
            float _2837 = _1240 * _1240;
            float _2844 = ((_2791 * _2791) * (_2837 - 1.0)) + 1.0;
            float _2864 = 1.0 - _2837;
            _3426 = ((((((float3(1.0) - _2830) * (1.0 - _1228)) * _3398.xyz) * float3(0.3183098733425140380859375)) + (_2830 * ((_2837 / ((3.1415927410125732421875 * _2844) * _2844)) * (0.5 / ((_2765 * sqrt(((_2773 * _2773) * _2864) + _2837)) + (_2773 * sqrt(((_2765 * _2765) * _2864) + _2837))))))) * (_1135._m3.xyz * _3420)) * _2765;
            break;
        } while(false);
        _3441 = _1280 + _3426;
    }
    else
    {
        _3441 = _1280;
    }
    uint2 _3436;
    if (_1135._m5 > 0u)
    {
        uint2 _1344 = min(uint2(gl_FragCoord.xy / _1135._m15), uint2(15u, 8u));
        float _1354 = dot(_1135._m14.xyz, in.m_1253) + _1135._m14.w;
        float _3433;
        if (_1135._m18 != 0u)
        {
            _3433 = log(fast::max(_1354, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _3433 = _1354;
        }
        _3436 = _1117._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_3433 * _1135._m16) - _1135._m17), 0.0, 23.0)) * 9u) + _1344.y) * 16u) + _1344.x];
    }
    else
    {
        _3436 = uint2(0u);
    }
    float3 _3439;
    _3439 = _3441;
    float3 _1496;
    for (uint _3434 = 0u; _3434 < _3436.y; _3439 = _1496, _3434++)
    {
        uint _1424 = _3436.x + _3434;
        _1428 _1440;
        _1440._m0 = _1117._m3->_m0._m4->_m0[_1117._m3->_m0._m13->_m0[_1424]]._m0;
        _1440._m1 = _1117._m3->_m0._m4->_m0[_1117._m3->_m0._m13->_m0[_1424]]._m1;
        float3 _1446 = _1440._m0.xyz - in.m_1253;
        float _1451 = fast::max(dot(_1446, _1446), 9.9999997473787516355514526367188e-05);
        float _1459 = _1451 / (_1440._m0.w * _1440._m0.w);
        float _1465 = fast::clamp(1.0 - (_1459 * _1459), 0.0, 1.0);
        float3 _1479 = _1446 * rsqrt(_1451);
        float3 _3467;
        do
        {
            float _2906 = dot(_3405, _1479);
            if (_2906 <= 0.0)
            {
                _3467 = float3(0.0);
                break;
            }
            float _2914 = fast::max(dot(_3405, _1256), 9.9999997473787516355514526367188e-05);
            float3 _2918 = fast::normalize(_1479 + _1256);
            float3 _2922 = mix(float3(0.039999999105930328369140625), _3398.xyz, float3(_1228));
            float3 _2971 = _2922 + ((float3(1.0) - _2922) * powr(1.0 - fast::max(dot(_1256, _2918), 0.0), 5.0));
            float _2932 = fast::max(dot(_3405, _2918), 0.0);
            float _2978 = _1240 * _1240;
            float _2985 = ((_2932 * _2932) * (_2978 - 1.0)) + 1.0;
            float _3005 = 1.0 - _2978;
            _3467 = ((((((float3(1.0) - _2971) * (1.0 - _1228)) * _3398.xyz) * float3(0.3183098733425140380859375)) + (_2971 * ((_2978 / ((3.1415927410125732421875 * _2985) * _2985)) * (0.5 / ((_2906 * sqrt(((_2914 * _2914) * _3005) + _2978)) + (_2914 * sqrt(((_2906 * _2906) * _3005) + _2978))))))) * (_1440._m1.xyz * ((_1465 * _1465) / _1451))) * _2906;
            break;
        } while(false);
        _1496 = _3439 + _3467;
    }
    float4 _3437;
    do
    {
        if (_1127._m6.x == 4294967295u)
        {
            _3437 = float4(1.0);
            break;
        }
        uint _3037 = _1127._m6.x;
        uint _3041 = _1127._m8.x;
        _3437 = _135[_3037].sample(_144[_3041], in.m_153);
        break;
    } while(false);
    out.m_1515 = float4(_3439 + (_1127._m3.xyz * _3437.xyz), _3452);
    return out;
}

