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
struct _1277;
struct _1281;
struct _1283;
struct _1279;
struct _1282;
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
    uint _m19;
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

struct _121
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

struct _1274
{
    float4x4 _m0;
    device _1277* _m1;
    device _1281* _m2;
    device _1283* _m3;
};

struct _1275
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _1277
{
    _1275 _m0[1];
};

struct _1279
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

struct _1281
{
    _1279 _m0[1];
};

struct _1282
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
    uint _m19;
};

struct _1283
{
    _1282 _m0;
};

struct _1602
{
    float4 _m0;
    float4 _m1;
};

constant float3x3 _4028 = {};
constant float3 _4032 = {};
constant float _4036 = {};
constant float4 _4244 = {};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_151 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_160 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_1414 [[color(0)]];
};

struct main0_in
{
    float3 m_543 [[user(locn0)]];
    float3 m_986 [[user(locn1)]];
    float4 m_996 [[user(locn2)]];
    float2 m_169 [[user(locn3)]];
    uint m_1289 [[user(locn4)]];
    float3 m_1083 [[user(locn5)]];
    uint2 m_500 [[user(locn6)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _1274& _1285 [[buffer(2)]], bool gl_FrontFacing [[front_facing]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _151 {spvDescriptorSet0.m_151};
    spvDescriptorArray<sampler> _160 {spvDescriptorSet1.m_160};

    main0_out out = {};
    do
    {
        _121 _1294;
        _1294._m0 = _1285._m2->_m0[in.m_1289]._m0;
        _1294._m1[0] = _1285._m2->_m0[in.m_1289]._m1[0];
        _1294._m1[1] = _1285._m2->_m0[in.m_1289]._m1[1];
        _1294._m1[2] = _1285._m2->_m0[in.m_1289]._m1[2];
        _1294._m2 = _1285._m2->_m0[in.m_1289]._m2;
        _1294._m3 = _1285._m2->_m0[in.m_1289]._m3;
        _1294._m4 = _1285._m2->_m0[in.m_1289]._m4;
        _1294._m5 = _1285._m2->_m0[in.m_1289]._m5;
        _1294._m6 = _1285._m2->_m0[in.m_1289]._m6;
        _1294._m7 = _1285._m2->_m0[in.m_1289]._m7;
        _1294._m8 = _1285._m2->_m0[in.m_1289]._m8;
        _1294._m9 = _1285._m2->_m0[in.m_1289]._m9;
        _1294._m10 = _1285._m2->_m0[in.m_1289]._m10;
        _51 _1302;
        _1302._m0 = _1285._m3->_m0._m0;
        _1302._m1 = _1285._m3->_m0._m1;
        _1302._m2 = _1285._m3->_m0._m2;
        _1302._m3 = _1285._m3->_m0._m3;
        _1302._m5 = _1285._m3->_m0._m5;
        _1302._m6 = _1285._m3->_m0._m6;
        _1302._m7 = _1285._m3->_m0._m7;
        _1302._m8 = _1285._m3->_m0._m8;
        _1302._m9 = _1285._m3->_m0._m9;
        _1302._m10 = _1285._m3->_m0._m10;
        _1302._m11 = _1285._m3->_m0._m11;
        _1302._m14 = _1285._m3->_m0._m14;
        _1302._m15 = _1285._m3->_m0._m15;
        _1302._m16 = _1285._m3->_m0._m16;
        _1302._m17 = _1285._m3->_m0._m17;
        _1302._m18 = _1285._m3->_m0._m18;
        _1302._m19 = _1285._m3->_m0._m19;
        bool _1305 = _1294._m9.x != 4294967295u;
        bool _1312;
        if (!_1305)
        {
            _1312 = _1294._m9.y != 4294967295u;
        }
        else
        {
            _1312 = _1305;
        }
        float3x3 _4026;
        float3 _4030;
        float _4034;
        float _4038;
        float3 _4041;
        float3 _4044;
        float3 _4047;
        if (_1312)
        {
            float3 _1736 = dfdx(in.m_1083);
            float3 _1738 = dfdy(in.m_1083);
            float _1751 = fast::max(length(_1736), length(_1738));
            float2 _1753 = dfdx(in.m_169);
            float2 _1755 = dfdy(in.m_169);
            bool _1758 = _1294._m5.x != 4294967295u;
            uint _4019;
            if (_1758)
            {
                _4019 = _1294._m5.x;
            }
            else
            {
                _4019 = _1294._m5.z;
            }
            uint _4020;
            if (_1758)
            {
                _4020 = _1294._m7.x;
            }
            else
            {
                _4020 = _1294._m7.z;
            }
            float _4023;
            if (_4019 != 4294967295u)
            {
                uint _1783 = _4019;
                uint _1787 = _4020;
                float2 _1793 = float2(int2(_151[_1783].get_width(), _151[_1783].get_height()));
                _4023 = fast::max(_1751 / fast::max(fast::max(length(_1753 * _1793), length(_1755 * _1793)), 9.9999999392252902907785028219223e-09), _1751) * _1294._m10.x;
            }
            else
            {
                _4023 = 0.0;
            }
            float3x3 _1841 = float3x3(fast::normalize(_1294._m0[0].xyz), fast::normalize(_1294._m0[1].xyz), fast::normalize(_1294._m0[2].xyz));
            float3 _1845 = cross(_1736, _1738);
            float3 _4021;
            if (dot(_1845, _1845) > 0.0)
            {
                _4021 = abs(fast::normalize(_1845));
            }
            else
            {
                _4021 = abs(transpose(_1841) * fast::normalize(in.m_986));
            }
            float3 _1866 = _4021 * _4021;
            float3 _1869 = _1866 * _1866;
            float3 _1884 = fast::max((_1869 / float3((_1869.x + _1869.y) + _1869.z)) - float3(0.0199999995529651641845703125), float3(0.0));
            _4047 = in.m_1083 * _1294._m10.x;
            _4044 = _1736 * _1294._m10.x;
            _4041 = _1738 * _1294._m10.x;
            _4038 = _4023;
            _4034 = _1294._m10.y;
            _4030 = _1884 / float3((_1884.x + _1884.y) + _1884.z);
            _4026 = _1841;
        }
        else
        {
            _4047 = _4032;
            _4044 = _4032;
            _4041 = _4032;
            _4038 = _4036;
            _4034 = _4036;
            _4030 = _4032;
            _4026 = _4028;
        }
        float4 _4024;
        do
        {
            if (_1294._m5.x == 4294967295u)
            {
                _4024 = float4(1.0);
                break;
            }
            uint _1909 = _1294._m5.x;
            uint _1913 = _1294._m7.x;
            _4024 = _151[_1909].sample(_160[_1913], in.m_169);
            break;
        } while(false);
        float4 _1331 = _1294._m2 * _4024;
        float4 _4184;
        if (_1305)
        {
            float _4049;
            do
            {
                if (_4038 == 0.0)
                {
                    _4049 = 32.0;
                    break;
                }
                uint _1987 = _1294._m9.x;
                uint _1991 = _1294._m9.z;
                float2 _1997 = float2(int2(_151[_1987].get_width(), _151[_1987].get_height()));
                _4049 = fast::max(log2(_4038 * fast::max(_1997.x, _1997.y)), 0.0);
                break;
            } while(false);
            bool _2024 = _4030.x > 0.0;
            float4 _4058;
            if (_2024)
            {
                uint _2027 = _1294._m9.x;
                uint _2031 = _1294._m9.z;
                _4058 = _151[_2027].sample(_160[_2031], float2(_4047.z, -_4047.y), gradient2d(float2(_4044.z, -_4044.y), float2(_4041.z, -_4041.y)));
            }
            else
            {
                _4058 = float4(0.0);
            }
            bool _2049 = _4030.y > 0.0;
            float4 _4054;
            if (_2049)
            {
                uint _2052 = _1294._m9.x;
                uint _2056 = _1294._m9.z;
                _4054 = _151[_2052].sample(_160[_2056], float2(_4047.x, -_4047.z), gradient2d(float2(_4044.x, -_4044.z), float2(_4041.x, -_4041.z)));
            }
            else
            {
                _4054 = float4(0.0);
            }
            bool _2074 = _4030.z > 0.0;
            float4 _4050;
            if (_2074)
            {
                uint _2077 = _1294._m9.x;
                uint _2081 = _1294._m9.z;
                _4050 = _151[_2077].sample(_160[_2081], float2(_4047.x, -_4047.y), gradient2d(float2(_4044.x, -_4044.y), float2(_4041.x, -_4041.y)));
            }
            else
            {
                _4050 = float4(0.0);
            }
            float4 _4067;
            if (_2024)
            {
                uint _2203 = _1294._m9.x;
                uint _2207 = _1294._m9.z;
                _4067 = _151[_2203].sample(_160[_2207], float2(_4047.z, -_4047.y), level(_4049));
            }
            else
            {
                _4067 = float4(0.0);
            }
            float4 _4063;
            if (_2049)
            {
                uint _2223 = _1294._m9.x;
                uint _2227 = _1294._m9.z;
                _4063 = _151[_2223].sample(_160[_2227], float2(_4047.x, -_4047.z), level(_4049));
            }
            else
            {
                _4063 = float4(0.0);
            }
            float4 _4059;
            if (_2074)
            {
                uint _2243 = _1294._m9.x;
                uint _2247 = _1294._m9.z;
                _4059 = _151[_2243].sample(_160[_2247], float2(_4047.x, -_4047.y), level(_4049));
            }
            else
            {
                _4059 = float4(0.0);
            }
            float3 _1344 = _1331.xyz * mix(float3(1.0), (((_4058 * _4030.x) + (_4054 * _4030.y)) + (_4050 * _4030.z)).xyz / fast::max((((_4067 * _4030.x) + (_4063 * _4030.y)) + (_4059 * _4030.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_4034));
            float4 _3927;
            _3927.x = _1344.x;
            _3927.y = _1344.y;
            _3927.z = _1344.z;
            _4184 = _3927;
        }
        else
        {
            _4184 = _1331;
        }
        float4 _4075;
        do
        {
            if (_1294._m5.y == 4294967295u)
            {
                _4075 = float4(1.0);
                break;
            }
            uint _2316 = _1294._m5.y;
            uint _2320 = _1294._m7.y;
            _4075 = _151[_2316].sample(_160[_2320], in.m_169);
            break;
        } while(false);
        float4 _4076;
        do
        {
            if (_1294._m5.w == 4294967295u)
            {
                _4076 = float4(1.0);
                break;
            }
            uint _2339 = _1294._m5.w;
            uint _2343 = _1294._m7.w;
            _4076 = _151[_2339].sample(_160[_2343], in.m_169);
            break;
        } while(false);
        float3 _2364 = fast::normalize(in.m_986);
        float3 _4149;
        if (_1294._m5.z != 4294967295u)
        {
            float3 _2378 = fast::normalize(in.m_996.xyz - (_2364 * dot(_2364, in.m_996.xyz)));
            float4 _4147;
            do
            {
                if (_1294._m5.z == 4294967295u)
                {
                    _4147 = float4(0.5, 0.5, 1.0, 1.0);
                    break;
                }
                uint _2449 = _1294._m5.z;
                uint _2453 = _1294._m7.z;
                _4147 = _151[_2449].sample(_160[_2453], in.m_169);
                break;
            } while(false);
            float3 _2393 = (_4147.xyz * 2.0) - float3(1.0);
            float2 _2398 = _2393.xy * _1294._m4.z;
            _4149 = fast::normalize(((_2378 * _2398.x) + ((cross(_2364, _2378) * in.m_996.w) * _2398.y)) + (_2364 * _2393.z));
        }
        else
        {
            _4149 = _2364;
        }
        float3 _4169;
        if (_1294._m9.y != 4294967295u)
        {
            float _4150;
            do
            {
                if (_4038 == 0.0)
                {
                    _4150 = 32.0;
                    break;
                }
                uint _2571 = _1294._m9.y;
                uint _2575 = _1294._m9.w;
                float2 _2581 = float2(int2(_151[_2571].get_width(), _151[_2571].get_height()));
                _4150 = fast::max(log2(_4038 * fast::max(_2581.x, _2581.y)), 0.0);
                break;
            } while(false);
            bool _2608 = _4030.x > 0.0;
            float4 _4159;
            if (_2608)
            {
                uint _2611 = _1294._m9.y;
                uint _2615 = _1294._m9.w;
                _4159 = _151[_2611].sample(_160[_2615], float2(_4047.z, -_4047.y), gradient2d(float2(_4044.z, -_4044.y), float2(_4041.z, -_4041.y)));
            }
            else
            {
                _4159 = float4(0.0);
            }
            bool _2633 = _4030.y > 0.0;
            float4 _4155;
            if (_2633)
            {
                uint _2636 = _1294._m9.y;
                uint _2640 = _1294._m9.w;
                _4155 = _151[_2636].sample(_160[_2640], float2(_4047.x, -_4047.z), gradient2d(float2(_4044.x, -_4044.z), float2(_4041.x, -_4041.z)));
            }
            else
            {
                _4155 = float4(0.0);
            }
            bool _2658 = _4030.z > 0.0;
            float4 _4151;
            if (_2658)
            {
                uint _2661 = _1294._m9.y;
                uint _2665 = _1294._m9.w;
                _4151 = _151[_2661].sample(_160[_2665], float2(_4047.x, -_4047.y), gradient2d(float2(_4044.x, -_4044.y), float2(_4041.x, -_4041.y)));
            }
            else
            {
                _4151 = float4(0.0);
            }
            float4 _4168;
            if (_2608)
            {
                uint _2768 = _1294._m9.y;
                uint _2772 = _1294._m9.w;
                _4168 = _151[_2768].sample(_160[_2772], float2(_4047.z, -_4047.y), level(_4150));
            }
            else
            {
                _4168 = float4(0.0);
            }
            float4 _4164;
            if (_2633)
            {
                uint _2788 = _1294._m9.y;
                uint _2792 = _1294._m9.w;
                _4164 = _151[_2788].sample(_160[_2792], float2(_4047.x, -_4047.z), level(_4150));
            }
            else
            {
                _4164 = float4(0.0);
            }
            float4 _4160;
            if (_2658)
            {
                uint _2808 = _1294._m9.y;
                uint _2812 = _1294._m9.w;
                _4160 = _151[_2808].sample(_160[_2812], float2(_4047.x, -_4047.y), level(_4150));
            }
            else
            {
                _4160 = float4(0.0);
            }
            float3 _2858 = (_4159.xyz * 2.0) - float3(1.0);
            float3 _2873 = (_4168.xyz * 2.0) - float3(1.0);
            float3 _2888 = (_4155.xyz * 2.0) - float3(1.0);
            float3 _2903 = (_4164.xyz * 2.0) - float3(1.0);
            float2 _2518 = (_2888.xy / float2(fast::max(_2888.z, 0.001000000047497451305389404296875))) - (_2903.xy / float2(fast::max(_2903.z, 0.001000000047497451305389404296875)));
            float3 _2918 = (_4151.xyz * 2.0) - float3(1.0);
            float3 _2933 = (_4160.xyz * 2.0) - float3(1.0);
            _4169 = fast::normalize(_4149 + ((_4026 * (((float3(0.0, ((_2858.xy / float2(fast::max(_2858.z, 0.001000000047497451305389404296875))) - (_2873.xy / float2(fast::max(_2873.z, 0.001000000047497451305389404296875)))).yx) * _4030.x) + (float3(_2518.x, 0.0, _2518.y) * _4030.y)) + (float3((_2918.xy / float2(fast::max(_2918.z, 0.001000000047497451305389404296875))) - (_2933.xy / float2(fast::max(_2933.z, 0.001000000047497451305389404296875))), 0.0) * _4030.z))) * _4034));
        }
        else
        {
            _4169 = _4149;
        }
        float3 _4170;
        if (gl_FrontFacing)
        {
            _4170 = _4169;
        }
        else
        {
            _4170 = -_4169;
        }
        float4 _4171;
        do
        {
            if (_1294._m6.x == 4294967295u)
            {
                _4171 = float4(1.0);
                break;
            }
            uint _2952 = _1294._m6.x;
            uint _2956 = _1294._m8.x;
            _4171 = _151[_2952].sample(_160[_2956], in.m_169);
            break;
        } while(false);
        bool _1398 = _1302._m19 != 0u;
        float3 _4174;
        if (_1398)
        {
            uint _3032 = (in.m_500.x * 747796405u) + 2891336453u;
            uint _3040 = ((_3032 >> ((_3032 >> 28u) + 4u)) ^ _3032) * 277803737u;
            uint _3044 = (_3040 >> 22u) ^ _3040;
            uint _4172;
            if (_1302._m19 == 1u)
            {
                uint _3051 = ((_3044 + in.m_500.y) * 747796405u) + 2891336453u;
                uint _3059 = ((_3051 >> ((_3051 >> 28u) + 4u)) ^ _3051) * 277803737u;
                _4172 = (_3059 >> 22u) ^ _3059;
            }
            else
            {
                _4172 = _3044;
            }
            float3 _3001 = dfdx(in.m_543);
            float3 _3003 = dfdy(in.m_543);
            float3 _3004 = cross(_3001, _3003);
            float _4173;
            if (dot(_3004, _3004) > 0.0)
            {
                _4173 = abs(dot(fast::normalize(_3004), fast::normalize(_1302._m14.xyz)));
            }
            else
            {
                _4173 = 0.0;
            }
            _4174 = (float3(0.20000000298023223876953125) + ((float3(uint3(_4172, _4172 >> 8u, _4172 >> 16u) & uint3(255u)) * 0.800000011920928955078125) * float3(0.0039215688593685626983642578125))) * (0.300000011920928955078125 + (0.699999988079071044921875 * _4173));
        }
        else
        {
            _4174 = float3(0.0);
        }
        if (_1398)
        {
            out.m_1414 = float4(_4174, 1.0);
            break;
        }
        float _1428 = fast::clamp(_1294._m4.x * _4075.z, 0.0, 1.0);
        float _1436 = fast::clamp(_1294._m4.y * _4075.y, 0.04500000178813934326171875, 1.0);
        float _1440 = _1436 * _1436;
        float3 _1447 = fast::normalize(_1302._m1.xyz - in.m_543);
        float3 _1456 = (_4184.xyz * _1302._m0.xyz) * (1.0 + (_1294._m4.w * (_4076.x - 1.0)));
        float3 _4217;
        if (_1302._m2.w != 0.0)
        {
            float _4198;
            do
            {
                if (_1302._m6 == 4294967295u)
                {
                    _4198 = 1.0;
                    break;
                }
                if (distance(in.m_543, _1302._m1.xyz) > _1302._m9)
                {
                    _4198 = 1.0;
                    break;
                }
                float4 _3105 = _1302._m7 * float4(in.m_543 + ((_2364 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1302._m8 * 1.5)), 1.0);
                float3 _3111 = _3105.xyz / float3(_3105.w);
                float2 _3116 = (_3111.xy * 0.5) + float2(0.5);
                bool _3119 = any(_3116 < float2(0.0));
                bool _3126;
                if (!_3119)
                {
                    _3126 = any(_3116 > float2(1.0));
                }
                else
                {
                    _3126 = _3119;
                }
                bool _3133;
                if (!_3126)
                {
                    _3133 = _3111.z > 1.0;
                }
                else
                {
                    _3133 = _3126;
                }
                if (_3133)
                {
                    _4198 = 1.0;
                    break;
                }
                float2 _3149 = float2(1.0) / float2(int2(_151[_1302._m6].get_width(), _151[_1302._m6].get_height()));
                int _4193;
                float _4194;
                _4194 = 0.0;
                _4193 = -1;
                float _4197;
                for (; _4193 <= 1; _4194 = _4197, _4193++)
                {
                    _4197 = _4194;
                    for (int _4195 = -1; _4195 <= 1; )
                    {
                        _4197 += float(_3111.z <= _151[_1302._m6].sample(_160[_1302._m10], (_3116 + (float2(float(_4195), float(_4193)) * _3149))).x);
                        _4195++;
                        continue;
                    }
                }
                _4198 = _4194 * 0.111111111938953399658203125;
                break;
            } while(false);
            float3 _4204;
            do
            {
                float _3220 = dot(_4170, _1302._m2.xyz);
                if (_3220 <= 0.0)
                {
                    _4204 = float3(0.0);
                    break;
                }
                float _3228 = fast::max(dot(_4170, _1447), 9.9999997473787516355514526367188e-05);
                float3 _3232 = fast::normalize(_1302._m2.xyz + _1447);
                float3 _3236 = mix(float3(0.039999999105930328369140625), _4184.xyz, float3(_1428));
                float3 _3285 = _3236 + ((float3(1.0) - _3236) * powr(1.0 - fast::max(dot(_1447, _3232), 0.0), 5.0));
                float _3246 = fast::max(dot(_4170, _3232), 0.0);
                float _3292 = _1440 * _1440;
                float _3299 = ((_3246 * _3246) * (_3292 - 1.0)) + 1.0;
                float _3319 = 1.0 - _3292;
                _4204 = ((((((float3(1.0) - _3285) * (1.0 - _1428)) * _4184.xyz) * float3(0.3183098733425140380859375)) + (_3285 * ((_3292 / ((3.1415927410125732421875 * _3299) * _3299)) * (0.5 / ((_3220 * sqrt(((_3228 * _3228) * _3319) + _3292)) + (_3228 * sqrt(((_3220 * _3220) * _3319) + _3292))))))) * (_1302._m3.xyz * _4198)) * _3220;
                break;
            } while(false);
            _4217 = _1456 + _4204;
        }
        else
        {
            _4217 = _1456;
        }
        uint2 _4214;
        if (_1302._m5 > 0u)
        {
            uint2 _1520 = min(uint2(gl_FragCoord.xy / _1302._m15), uint2(15u, 8u));
            float _1529 = dot(_1302._m14.xyz, in.m_543) + _1302._m14.w;
            float _4211;
            if (_1302._m18 != 0u)
            {
                _4211 = log(fast::max(_1529, 9.9999999747524270787835121154785e-07));
            }
            else
            {
                _4211 = _1529;
            }
            _4214 = _1285._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_4211 * _1302._m16) - _1302._m17), 0.0, 23.0)) * 9u) + _1520.y) * 16u) + _1520.x];
        }
        else
        {
            _4214 = uint2(0u);
        }
        float3 _4215;
        _4215 = _4217;
        float3 _1670;
        for (uint _4212 = 0u; _4212 < _4214.y; _4215 = _1670, _4212++)
        {
            uint _1598 = _4214.x + _4212;
            _1602 _1614;
            _1614._m0 = _1285._m3->_m0._m4->_m0[_1285._m3->_m0._m13->_m0[_1598]]._m0;
            _1614._m1 = _1285._m3->_m0._m4->_m0[_1285._m3->_m0._m13->_m0[_1598]]._m1;
            float3 _1620 = _1614._m0.xyz - in.m_543;
            float _1625 = fast::max(dot(_1620, _1620), 9.9999997473787516355514526367188e-05);
            float _1633 = _1625 / (_1614._m0.w * _1614._m0.w);
            float _1639 = fast::clamp(1.0 - (_1633 * _1633), 0.0, 1.0);
            float3 _1653 = _1620 * rsqrt(_1625);
            float3 _4224;
            do
            {
                float _3361 = dot(_4170, _1653);
                if (_3361 <= 0.0)
                {
                    _4224 = float3(0.0);
                    break;
                }
                float _3369 = fast::max(dot(_4170, _1447), 9.9999997473787516355514526367188e-05);
                float3 _3373 = fast::normalize(_1653 + _1447);
                float3 _3377 = mix(float3(0.039999999105930328369140625), _4184.xyz, float3(_1428));
                float3 _3426 = _3377 + ((float3(1.0) - _3377) * powr(1.0 - fast::max(dot(_1447, _3373), 0.0), 5.0));
                float _3387 = fast::max(dot(_4170, _3373), 0.0);
                float _3433 = _1440 * _1440;
                float _3440 = ((_3387 * _3387) * (_3433 - 1.0)) + 1.0;
                float _3460 = 1.0 - _3433;
                _4224 = ((((((float3(1.0) - _3426) * (1.0 - _1428)) * _4184.xyz) * float3(0.3183098733425140380859375)) + (_3426 * ((_3433 / ((3.1415927410125732421875 * _3440) * _3440)) * (0.5 / ((_3361 * sqrt(((_3369 * _3369) * _3460) + _3433)) + (_3369 * sqrt(((_3361 * _3361) * _3460) + _3433))))))) * (_1614._m1.xyz * ((_1639 * _1639) / _1625))) * _3361;
                break;
            } while(false);
            _1670 = _4215 + _4224;
        }
        out.m_1414 = float4(_4215 + (_1294._m3.xyz * _4171.xyz), 1.0);
        break;
    } while(false);
    return out;
}

