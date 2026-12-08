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

struct _1635
{
    float4 _m0;
    float4 _m1;
};

constant float3x3 _4065 = {};
constant float3 _4069 = {};
constant float _4073 = {};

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
    float4 m_1447 [[color(0)]];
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
        float3x3 _4063;
        float3 _4067;
        float _4071;
        float _4075;
        float3 _4078;
        float3 _4081;
        float3 _4084;
        if (_1312)
        {
            float3 _1768 = dfdx(in.m_1083);
            float3 _1770 = dfdy(in.m_1083);
            float _1783 = fast::max(length(_1768), length(_1770));
            float2 _1785 = dfdx(in.m_169);
            float2 _1787 = dfdy(in.m_169);
            bool _1790 = _1294._m5.x != 4294967295u;
            uint _4056;
            if (_1790)
            {
                _4056 = _1294._m5.x;
            }
            else
            {
                _4056 = _1294._m5.z;
            }
            uint _4057;
            if (_1790)
            {
                _4057 = _1294._m7.x;
            }
            else
            {
                _4057 = _1294._m7.z;
            }
            float _4060;
            if (_4056 != 4294967295u)
            {
                uint _1815 = _4056;
                uint _1819 = _4057;
                float2 _1825 = float2(int2(_151[_1815].get_width(), _151[_1815].get_height()));
                _4060 = fast::max(_1783 / fast::max(fast::max(length(_1785 * _1825), length(_1787 * _1825)), 9.9999999392252902907785028219223e-09), _1783) * _1294._m10.x;
            }
            else
            {
                _4060 = 0.0;
            }
            float3x3 _1873 = float3x3(fast::normalize(_1294._m0[0].xyz), fast::normalize(_1294._m0[1].xyz), fast::normalize(_1294._m0[2].xyz));
            float3 _1877 = cross(_1768, _1770);
            float3 _4058;
            if (dot(_1877, _1877) > 0.0)
            {
                _4058 = abs(fast::normalize(_1877));
            }
            else
            {
                _4058 = abs(transpose(_1873) * fast::normalize(in.m_986));
            }
            float3 _1898 = _4058 * _4058;
            float3 _1901 = _1898 * _1898;
            float3 _1916 = fast::max((_1901 / float3((_1901.x + _1901.y) + _1901.z)) - float3(0.0199999995529651641845703125), float3(0.0));
            _4084 = in.m_1083 * _1294._m10.x;
            _4081 = _1768 * _1294._m10.x;
            _4078 = _1770 * _1294._m10.x;
            _4075 = _4060;
            _4071 = _1294._m10.y;
            _4067 = _1916 / float3((_1916.x + _1916.y) + _1916.z);
            _4063 = _1873;
        }
        else
        {
            _4084 = _4069;
            _4081 = _4069;
            _4078 = _4069;
            _4075 = _4073;
            _4071 = _4073;
            _4067 = _4069;
            _4063 = _4065;
        }
        float4 _4061;
        do
        {
            if (_1294._m5.x == 4294967295u)
            {
                _4061 = float4(1.0);
                break;
            }
            uint _1941 = _1294._m5.x;
            uint _1945 = _1294._m7.x;
            _4061 = _151[_1941].sample(_160[_1945], in.m_169);
            break;
        } while(false);
        float4 _1331 = _1294._m2 * _4061;
        float4 _4221;
        if (_1305)
        {
            float _4086;
            do
            {
                if (_4075 == 0.0)
                {
                    _4086 = 32.0;
                    break;
                }
                uint _2019 = _1294._m9.x;
                uint _2023 = _1294._m9.z;
                float2 _2029 = float2(int2(_151[_2019].get_width(), _151[_2019].get_height()));
                _4086 = fast::max(log2(_4075 * fast::max(_2029.x, _2029.y)), 0.0);
                break;
            } while(false);
            bool _2056 = _4067.x > 0.0;
            float4 _4095;
            if (_2056)
            {
                uint _2059 = _1294._m9.x;
                uint _2063 = _1294._m9.z;
                _4095 = _151[_2059].sample(_160[_2063], float2(_4084.z, -_4084.y), gradient2d(float2(_4081.z, -_4081.y), float2(_4078.z, -_4078.y)));
            }
            else
            {
                _4095 = float4(0.0);
            }
            bool _2081 = _4067.y > 0.0;
            float4 _4091;
            if (_2081)
            {
                uint _2084 = _1294._m9.x;
                uint _2088 = _1294._m9.z;
                _4091 = _151[_2084].sample(_160[_2088], float2(_4084.x, -_4084.z), gradient2d(float2(_4081.x, -_4081.z), float2(_4078.x, -_4078.z)));
            }
            else
            {
                _4091 = float4(0.0);
            }
            bool _2106 = _4067.z > 0.0;
            float4 _4087;
            if (_2106)
            {
                uint _2109 = _1294._m9.x;
                uint _2113 = _1294._m9.z;
                _4087 = _151[_2109].sample(_160[_2113], float2(_4084.x, -_4084.y), gradient2d(float2(_4081.x, -_4081.y), float2(_4078.x, -_4078.y)));
            }
            else
            {
                _4087 = float4(0.0);
            }
            float4 _4104;
            if (_2056)
            {
                uint _2235 = _1294._m9.x;
                uint _2239 = _1294._m9.z;
                _4104 = _151[_2235].sample(_160[_2239], float2(_4084.z, -_4084.y), level(_4086));
            }
            else
            {
                _4104 = float4(0.0);
            }
            float4 _4100;
            if (_2081)
            {
                uint _2255 = _1294._m9.x;
                uint _2259 = _1294._m9.z;
                _4100 = _151[_2255].sample(_160[_2259], float2(_4084.x, -_4084.z), level(_4086));
            }
            else
            {
                _4100 = float4(0.0);
            }
            float4 _4096;
            if (_2106)
            {
                uint _2275 = _1294._m9.x;
                uint _2279 = _1294._m9.z;
                _4096 = _151[_2275].sample(_160[_2279], float2(_4084.x, -_4084.y), level(_4086));
            }
            else
            {
                _4096 = float4(0.0);
            }
            float3 _1344 = _1331.xyz * mix(float3(1.0), (((_4095 * _4067.x) + (_4091 * _4067.y)) + (_4087 * _4067.z)).xyz / fast::max((((_4104 * _4067.x) + (_4100 * _4067.y)) + (_4096 * _4067.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_4071));
            float4 _3960 = _1331;
            _3960.x = _1344.x;
            _3960.y = _1344.y;
            _3960.z = _1344.z;
            _4221 = _3960;
        }
        else
        {
            _4221 = _1331;
        }
        float4 _4112;
        do
        {
            if (_1294._m5.y == 4294967295u)
            {
                _4112 = float4(1.0);
                break;
            }
            uint _2348 = _1294._m5.y;
            uint _2352 = _1294._m7.y;
            _4112 = _151[_2348].sample(_160[_2352], in.m_169);
            break;
        } while(false);
        float4 _4113;
        do
        {
            if (_1294._m5.w == 4294967295u)
            {
                _4113 = float4(1.0);
                break;
            }
            uint _2371 = _1294._m5.w;
            uint _2375 = _1294._m7.w;
            _4113 = _151[_2371].sample(_160[_2375], in.m_169);
            break;
        } while(false);
        float3 _2396 = fast::normalize(in.m_986);
        float3 _4186;
        if (_1294._m5.z != 4294967295u)
        {
            float3 _2410 = fast::normalize(in.m_996.xyz - (_2396 * dot(_2396, in.m_996.xyz)));
            float4 _4184;
            do
            {
                if (_1294._m5.z == 4294967295u)
                {
                    _4184 = float4(0.5, 0.5, 1.0, 1.0);
                    break;
                }
                uint _2481 = _1294._m5.z;
                uint _2485 = _1294._m7.z;
                _4184 = _151[_2481].sample(_160[_2485], in.m_169);
                break;
            } while(false);
            float3 _2425 = (_4184.xyz * 2.0) - float3(1.0);
            float2 _2430 = _2425.xy * _1294._m4.z;
            _4186 = fast::normalize(((_2410 * _2430.x) + ((cross(_2396, _2410) * in.m_996.w) * _2430.y)) + (_2396 * _2425.z));
        }
        else
        {
            _4186 = _2396;
        }
        float3 _4206;
        if (_1294._m9.y != 4294967295u)
        {
            float _4187;
            do
            {
                if (_4075 == 0.0)
                {
                    _4187 = 32.0;
                    break;
                }
                uint _2603 = _1294._m9.y;
                uint _2607 = _1294._m9.w;
                float2 _2613 = float2(int2(_151[_2603].get_width(), _151[_2603].get_height()));
                _4187 = fast::max(log2(_4075 * fast::max(_2613.x, _2613.y)), 0.0);
                break;
            } while(false);
            bool _2640 = _4067.x > 0.0;
            float4 _4196;
            if (_2640)
            {
                uint _2643 = _1294._m9.y;
                uint _2647 = _1294._m9.w;
                _4196 = _151[_2643].sample(_160[_2647], float2(_4084.z, -_4084.y), gradient2d(float2(_4081.z, -_4081.y), float2(_4078.z, -_4078.y)));
            }
            else
            {
                _4196 = float4(0.0);
            }
            bool _2665 = _4067.y > 0.0;
            float4 _4192;
            if (_2665)
            {
                uint _2668 = _1294._m9.y;
                uint _2672 = _1294._m9.w;
                _4192 = _151[_2668].sample(_160[_2672], float2(_4084.x, -_4084.z), gradient2d(float2(_4081.x, -_4081.z), float2(_4078.x, -_4078.z)));
            }
            else
            {
                _4192 = float4(0.0);
            }
            bool _2690 = _4067.z > 0.0;
            float4 _4188;
            if (_2690)
            {
                uint _2693 = _1294._m9.y;
                uint _2697 = _1294._m9.w;
                _4188 = _151[_2693].sample(_160[_2697], float2(_4084.x, -_4084.y), gradient2d(float2(_4081.x, -_4081.y), float2(_4078.x, -_4078.y)));
            }
            else
            {
                _4188 = float4(0.0);
            }
            float4 _4205;
            if (_2640)
            {
                uint _2800 = _1294._m9.y;
                uint _2804 = _1294._m9.w;
                _4205 = _151[_2800].sample(_160[_2804], float2(_4084.z, -_4084.y), level(_4187));
            }
            else
            {
                _4205 = float4(0.0);
            }
            float4 _4201;
            if (_2665)
            {
                uint _2820 = _1294._m9.y;
                uint _2824 = _1294._m9.w;
                _4201 = _151[_2820].sample(_160[_2824], float2(_4084.x, -_4084.z), level(_4187));
            }
            else
            {
                _4201 = float4(0.0);
            }
            float4 _4197;
            if (_2690)
            {
                uint _2840 = _1294._m9.y;
                uint _2844 = _1294._m9.w;
                _4197 = _151[_2840].sample(_160[_2844], float2(_4084.x, -_4084.y), level(_4187));
            }
            else
            {
                _4197 = float4(0.0);
            }
            float3 _2890 = (_4196.xyz * 2.0) - float3(1.0);
            float3 _2905 = (_4205.xyz * 2.0) - float3(1.0);
            float3 _2920 = (_4192.xyz * 2.0) - float3(1.0);
            float3 _2935 = (_4201.xyz * 2.0) - float3(1.0);
            float2 _2550 = (_2920.xy / float2(fast::max(_2920.z, 0.001000000047497451305389404296875))) - (_2935.xy / float2(fast::max(_2935.z, 0.001000000047497451305389404296875)));
            float3 _2950 = (_4188.xyz * 2.0) - float3(1.0);
            float3 _2965 = (_4197.xyz * 2.0) - float3(1.0);
            _4206 = fast::normalize(_4186 + ((_4063 * (((float3(0.0, ((_2890.xy / float2(fast::max(_2890.z, 0.001000000047497451305389404296875))) - (_2905.xy / float2(fast::max(_2905.z, 0.001000000047497451305389404296875)))).yx) * _4067.x) + (float3(_2550.x, 0.0, _2550.y) * _4067.y)) + (float3((_2950.xy / float2(fast::max(_2950.z, 0.001000000047497451305389404296875))) - (_2965.xy / float2(fast::max(_2965.z, 0.001000000047497451305389404296875))), 0.0) * _4067.z))) * _4071));
        }
        else
        {
            _4206 = _4186;
        }
        float3 _4207;
        if (gl_FrontFacing)
        {
            _4207 = _4206;
        }
        else
        {
            _4207 = -_4206;
        }
        float4 _4208;
        do
        {
            if (_1294._m6.x == 4294967295u)
            {
                _4208 = float4(1.0);
                break;
            }
            uint _2984 = _1294._m6.x;
            uint _2988 = _1294._m8.x;
            _4208 = _151[_2984].sample(_160[_2988], in.m_169);
            break;
        } while(false);
        bool _1398 = _1302._m19 != 0u;
        float3 _4211;
        if (_1398)
        {
            uint _3064 = (in.m_500.x * 747796405u) + 2891336453u;
            uint _3072 = ((_3064 >> ((_3064 >> 28u) + 4u)) ^ _3064) * 277803737u;
            uint _3076 = (_3072 >> 22u) ^ _3072;
            uint _4209;
            if (_1302._m19 == 1u)
            {
                uint _3083 = ((_3076 + in.m_500.y) * 747796405u) + 2891336453u;
                uint _3091 = ((_3083 >> ((_3083 >> 28u) + 4u)) ^ _3083) * 277803737u;
                _4209 = (_3091 >> 22u) ^ _3091;
            }
            else
            {
                _4209 = _3076;
            }
            float3 _3033 = dfdx(in.m_543);
            float3 _3035 = dfdy(in.m_543);
            float3 _3036 = cross(_3033, _3035);
            float _4210;
            if (dot(_3036, _3036) > 0.0)
            {
                _4210 = abs(dot(fast::normalize(_3036), fast::normalize(_1302._m14.xyz)));
            }
            else
            {
                _4210 = 0.0;
            }
            _4211 = (float3(0.20000000298023223876953125) + ((float3(uint3(_4209, _4209 >> 8u, _4209 >> 16u) & uint3(255u)) * 0.800000011920928955078125) * float3(0.0039215688593685626983642578125))) * (0.300000011920928955078125 + (0.699999988079071044921875 * _4210));
        }
        else
        {
            _4211 = float3(0.0);
        }
        float _4260;
        if (_1302._m11 != 0u)
        {
            float _1423 = fwidth(_4221.w);
            float _1427 = fast::clamp(((_4221.w - _1294._m3.w) / fast::max(_1423, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
            if (_1427 <= 0.0)
            {
                discard_fragment();
            }
            _4260 = _1427;
        }
        else
        {
            if (_4221.w < _1294._m3.w)
            {
                discard_fragment();
            }
            _4260 = 1.0;
        }
        if (_1398)
        {
            out.m_1447 = float4(_4211, _4260);
            break;
        }
        float _1461 = fast::clamp(_1294._m4.x * _4112.z, 0.0, 1.0);
        float _1469 = fast::clamp(_1294._m4.y * _4112.y, 0.04500000178813934326171875, 1.0);
        float _1473 = _1469 * _1469;
        float3 _1480 = fast::normalize(_1302._m1.xyz - in.m_543);
        float3 _1489 = (_4221.xyz * _1302._m0.xyz) * (1.0 + (_1294._m4.w * (_4113.x - 1.0)));
        float3 _4255;
        if (_1302._m2.w != 0.0)
        {
            float _4236;
            do
            {
                if (_1302._m6 == 4294967295u)
                {
                    _4236 = 1.0;
                    break;
                }
                if (distance(in.m_543, _1302._m1.xyz) > _1302._m9)
                {
                    _4236 = 1.0;
                    break;
                }
                float4 _3137 = _1302._m7 * float4(in.m_543 + ((_2396 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1302._m8 * 1.5)), 1.0);
                float3 _3143 = _3137.xyz / float3(_3137.w);
                float2 _3148 = (_3143.xy * 0.5) + float2(0.5);
                bool _3151 = any(_3148 < float2(0.0));
                bool _3158;
                if (!_3151)
                {
                    _3158 = any(_3148 > float2(1.0));
                }
                else
                {
                    _3158 = _3151;
                }
                bool _3165;
                if (!_3158)
                {
                    _3165 = _3143.z > 1.0;
                }
                else
                {
                    _3165 = _3158;
                }
                if (_3165)
                {
                    _4236 = 1.0;
                    break;
                }
                float2 _3181 = float2(1.0) / float2(int2(_151[_1302._m6].get_width(), _151[_1302._m6].get_height()));
                int _4231;
                float _4232;
                _4232 = 0.0;
                _4231 = -1;
                float _4235;
                for (; _4231 <= 1; _4232 = _4235, _4231++)
                {
                    _4235 = _4232;
                    for (int _4233 = -1; _4233 <= 1; )
                    {
                        _4235 += float(_3143.z <= _151[_1302._m6].sample(_160[_1302._m10], (_3148 + (float2(float(_4233), float(_4231)) * _3181))).x);
                        _4233++;
                        continue;
                    }
                }
                _4236 = _4232 * 0.111111111938953399658203125;
                break;
            } while(false);
            float3 _4242;
            do
            {
                float _3252 = dot(_4207, _1302._m2.xyz);
                if (_3252 <= 0.0)
                {
                    _4242 = float3(0.0);
                    break;
                }
                float _3260 = fast::max(dot(_4207, _1480), 9.9999997473787516355514526367188e-05);
                float3 _3264 = fast::normalize(_1302._m2.xyz + _1480);
                float3 _3268 = mix(float3(0.039999999105930328369140625), _4221.xyz, float3(_1461));
                float3 _3317 = _3268 + ((float3(1.0) - _3268) * powr(1.0 - fast::max(dot(_1480, _3264), 0.0), 5.0));
                float _3278 = fast::max(dot(_4207, _3264), 0.0);
                float _3324 = _1473 * _1473;
                float _3331 = ((_3278 * _3278) * (_3324 - 1.0)) + 1.0;
                float _3351 = 1.0 - _3324;
                _4242 = ((((((float3(1.0) - _3317) * (1.0 - _1461)) * _4221.xyz) * float3(0.3183098733425140380859375)) + (_3317 * ((_3324 / ((3.1415927410125732421875 * _3331) * _3331)) * (0.5 / ((_3252 * sqrt(((_3260 * _3260) * _3351) + _3324)) + (_3260 * sqrt(((_3252 * _3252) * _3351) + _3324))))))) * (_1302._m3.xyz * _4236)) * _3252;
                break;
            } while(false);
            _4255 = _1489 + _4242;
        }
        else
        {
            _4255 = _1489;
        }
        uint2 _4252;
        if (_1302._m5 > 0u)
        {
            uint2 _1553 = min(uint2(gl_FragCoord.xy / _1302._m15), uint2(15u, 8u));
            float _1562 = dot(_1302._m14.xyz, in.m_543) + _1302._m14.w;
            float _4249;
            if (_1302._m18 != 0u)
            {
                _4249 = log(fast::max(_1562, 9.9999999747524270787835121154785e-07));
            }
            else
            {
                _4249 = _1562;
            }
            _4252 = _1285._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_4249 * _1302._m16) - _1302._m17), 0.0, 23.0)) * 9u) + _1553.y) * 16u) + _1553.x];
        }
        else
        {
            _4252 = uint2(0u);
        }
        float3 _4253;
        _4253 = _4255;
        float3 _1703;
        for (uint _4250 = 0u; _4250 < _4252.y; _4253 = _1703, _4250++)
        {
            uint _1631 = _4252.x + _4250;
            _1635 _1647;
            _1647._m0 = _1285._m3->_m0._m4->_m0[_1285._m3->_m0._m13->_m0[_1631]]._m0;
            _1647._m1 = _1285._m3->_m0._m4->_m0[_1285._m3->_m0._m13->_m0[_1631]]._m1;
            float3 _1653 = _1647._m0.xyz - in.m_543;
            float _1658 = fast::max(dot(_1653, _1653), 9.9999997473787516355514526367188e-05);
            float _1666 = _1658 / (_1647._m0.w * _1647._m0.w);
            float _1672 = fast::clamp(1.0 - (_1666 * _1666), 0.0, 1.0);
            float3 _1686 = _1653 * rsqrt(_1658);
            float3 _4273;
            do
            {
                float _3393 = dot(_4207, _1686);
                if (_3393 <= 0.0)
                {
                    _4273 = float3(0.0);
                    break;
                }
                float _3401 = fast::max(dot(_4207, _1480), 9.9999997473787516355514526367188e-05);
                float3 _3405 = fast::normalize(_1686 + _1480);
                float3 _3409 = mix(float3(0.039999999105930328369140625), _4221.xyz, float3(_1461));
                float3 _3458 = _3409 + ((float3(1.0) - _3409) * powr(1.0 - fast::max(dot(_1480, _3405), 0.0), 5.0));
                float _3419 = fast::max(dot(_4207, _3405), 0.0);
                float _3465 = _1473 * _1473;
                float _3472 = ((_3419 * _3419) * (_3465 - 1.0)) + 1.0;
                float _3492 = 1.0 - _3465;
                _4273 = ((((((float3(1.0) - _3458) * (1.0 - _1461)) * _4221.xyz) * float3(0.3183098733425140380859375)) + (_3458 * ((_3465 / ((3.1415927410125732421875 * _3472) * _3472)) * (0.5 / ((_3393 * sqrt(((_3401 * _3401) * _3492) + _3465)) + (_3401 * sqrt(((_3393 * _3393) * _3492) + _3465))))))) * (_1647._m1.xyz * ((_1672 * _1672) / _1658))) * _3393;
                break;
            } while(false);
            _1703 = _4253 + _4273;
        }
        out.m_1447 = float4(_4253 + (_1294._m3.xyz * _4208.xyz), _4260);
        break;
    } while(false);
    return out;
}

