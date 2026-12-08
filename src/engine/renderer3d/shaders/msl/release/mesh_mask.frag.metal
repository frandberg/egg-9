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

constant float3x3 _4066 = {};
constant float3 _4070 = {};
constant float _4074 = {};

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
        float3x3 _4064;
        float3 _4068;
        float _4072;
        float _4076;
        float3 _4079;
        float3 _4082;
        float3 _4085;
        if (_1312)
        {
            float3 _1769 = dfdx(in.m_1083);
            float3 _1771 = dfdy(in.m_1083);
            float _1784 = fast::max(length(_1769), length(_1771));
            float2 _1786 = dfdx(in.m_169);
            float2 _1788 = dfdy(in.m_169);
            bool _1791 = _1294._m5.x != 4294967295u;
            uint _4057;
            if (_1791)
            {
                _4057 = _1294._m5.x;
            }
            else
            {
                _4057 = _1294._m5.z;
            }
            uint _4058;
            if (_1791)
            {
                _4058 = _1294._m7.x;
            }
            else
            {
                _4058 = _1294._m7.z;
            }
            float _4061;
            if (_4057 != 4294967295u)
            {
                uint _1816 = _4057;
                uint _1820 = _4058;
                float2 _1826 = float2(int2(_151[_1816].get_width(), _151[_1816].get_height()));
                _4061 = fast::max(_1784 / fast::max(fast::max(length(_1786 * _1826), length(_1788 * _1826)), 9.9999999392252902907785028219223e-09), _1784) * _1294._m10.x;
            }
            else
            {
                _4061 = 0.0;
            }
            float3x3 _1874 = float3x3(fast::normalize(_1294._m0[0].xyz), fast::normalize(_1294._m0[1].xyz), fast::normalize(_1294._m0[2].xyz));
            float3 _1878 = cross(_1769, _1771);
            float3 _4059;
            if (dot(_1878, _1878) > 0.0)
            {
                _4059 = abs(fast::normalize(_1878));
            }
            else
            {
                _4059 = abs(transpose(_1874) * fast::normalize(in.m_986));
            }
            float3 _1899 = _4059 * _4059;
            float3 _1902 = _1899 * _1899;
            float3 _1917 = fast::max((_1902 / float3((_1902.x + _1902.y) + _1902.z)) - float3(0.0199999995529651641845703125), float3(0.0));
            _4085 = in.m_1083 * _1294._m10.x;
            _4082 = _1769 * _1294._m10.x;
            _4079 = _1771 * _1294._m10.x;
            _4076 = _4061;
            _4072 = _1294._m10.y;
            _4068 = _1917 / float3((_1917.x + _1917.y) + _1917.z);
            _4064 = _1874;
        }
        else
        {
            _4085 = _4070;
            _4082 = _4070;
            _4079 = _4070;
            _4076 = _4074;
            _4072 = _4074;
            _4068 = _4070;
            _4064 = _4066;
        }
        float4 _4062;
        do
        {
            if (_1294._m5.x == 4294967295u)
            {
                _4062 = float4(1.0);
                break;
            }
            uint _1942 = _1294._m5.x;
            uint _1946 = _1294._m7.x;
            _4062 = _151[_1942].sample(_160[_1946], in.m_169);
            break;
        } while(false);
        float4 _1331 = _1294._m2 * _4062;
        float4 _4222;
        if (_1305)
        {
            float _4087;
            do
            {
                if (_4076 == 0.0)
                {
                    _4087 = 32.0;
                    break;
                }
                uint _2020 = _1294._m9.x;
                uint _2024 = _1294._m9.z;
                float2 _2030 = float2(int2(_151[_2020].get_width(), _151[_2020].get_height()));
                _4087 = fast::max(log2(_4076 * fast::max(_2030.x, _2030.y)), 0.0);
                break;
            } while(false);
            bool _2057 = _4068.x > 0.0;
            float4 _4096;
            if (_2057)
            {
                uint _2060 = _1294._m9.x;
                uint _2064 = _1294._m9.z;
                _4096 = _151[_2060].sample(_160[_2064], float2(_4085.z, -_4085.y), gradient2d(float2(_4082.z, -_4082.y), float2(_4079.z, -_4079.y)));
            }
            else
            {
                _4096 = float4(0.0);
            }
            bool _2082 = _4068.y > 0.0;
            float4 _4092;
            if (_2082)
            {
                uint _2085 = _1294._m9.x;
                uint _2089 = _1294._m9.z;
                _4092 = _151[_2085].sample(_160[_2089], float2(_4085.x, -_4085.z), gradient2d(float2(_4082.x, -_4082.z), float2(_4079.x, -_4079.z)));
            }
            else
            {
                _4092 = float4(0.0);
            }
            bool _2107 = _4068.z > 0.0;
            float4 _4088;
            if (_2107)
            {
                uint _2110 = _1294._m9.x;
                uint _2114 = _1294._m9.z;
                _4088 = _151[_2110].sample(_160[_2114], float2(_4085.x, -_4085.y), gradient2d(float2(_4082.x, -_4082.y), float2(_4079.x, -_4079.y)));
            }
            else
            {
                _4088 = float4(0.0);
            }
            float4 _4105;
            if (_2057)
            {
                uint _2236 = _1294._m9.x;
                uint _2240 = _1294._m9.z;
                _4105 = _151[_2236].sample(_160[_2240], float2(_4085.z, -_4085.y), level(_4087));
            }
            else
            {
                _4105 = float4(0.0);
            }
            float4 _4101;
            if (_2082)
            {
                uint _2256 = _1294._m9.x;
                uint _2260 = _1294._m9.z;
                _4101 = _151[_2256].sample(_160[_2260], float2(_4085.x, -_4085.z), level(_4087));
            }
            else
            {
                _4101 = float4(0.0);
            }
            float4 _4097;
            if (_2107)
            {
                uint _2276 = _1294._m9.x;
                uint _2280 = _1294._m9.z;
                _4097 = _151[_2276].sample(_160[_2280], float2(_4085.x, -_4085.y), level(_4087));
            }
            else
            {
                _4097 = float4(0.0);
            }
            float3 _1344 = _1331.xyz * mix(float3(1.0), (((_4096 * _4068.x) + (_4092 * _4068.y)) + (_4088 * _4068.z)).xyz / fast::max((((_4105 * _4068.x) + (_4101 * _4068.y)) + (_4097 * _4068.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_4072));
            float4 _3961 = _1331;
            _3961.x = _1344.x;
            _3961.y = _1344.y;
            _3961.z = _1344.z;
            _4222 = _3961;
        }
        else
        {
            _4222 = _1331;
        }
        float4 _4113;
        do
        {
            if (_1294._m5.y == 4294967295u)
            {
                _4113 = float4(1.0);
                break;
            }
            uint _2349 = _1294._m5.y;
            uint _2353 = _1294._m7.y;
            _4113 = _151[_2349].sample(_160[_2353], in.m_169);
            break;
        } while(false);
        float4 _4114;
        do
        {
            if (_1294._m5.w == 4294967295u)
            {
                _4114 = float4(1.0);
                break;
            }
            uint _2372 = _1294._m5.w;
            uint _2376 = _1294._m7.w;
            _4114 = _151[_2372].sample(_160[_2376], in.m_169);
            break;
        } while(false);
        float3 _2397 = fast::normalize(in.m_986);
        float3 _4187;
        if (_1294._m5.z != 4294967295u)
        {
            float3 _2411 = fast::normalize(in.m_996.xyz - (_2397 * dot(_2397, in.m_996.xyz)));
            float4 _4185;
            do
            {
                if (_1294._m5.z == 4294967295u)
                {
                    _4185 = float4(0.5, 0.5, 1.0, 1.0);
                    break;
                }
                uint _2482 = _1294._m5.z;
                uint _2486 = _1294._m7.z;
                _4185 = _151[_2482].sample(_160[_2486], in.m_169);
                break;
            } while(false);
            float3 _2426 = (_4185.xyz * 2.0) - float3(1.0);
            float2 _2431 = _2426.xy * _1294._m4.z;
            _4187 = fast::normalize(((_2411 * _2431.x) + ((cross(_2397, _2411) * in.m_996.w) * _2431.y)) + (_2397 * _2426.z));
        }
        else
        {
            _4187 = _2397;
        }
        float3 _4207;
        if (_1294._m9.y != 4294967295u)
        {
            float _4188;
            do
            {
                if (_4076 == 0.0)
                {
                    _4188 = 32.0;
                    break;
                }
                uint _2604 = _1294._m9.y;
                uint _2608 = _1294._m9.w;
                float2 _2614 = float2(int2(_151[_2604].get_width(), _151[_2604].get_height()));
                _4188 = fast::max(log2(_4076 * fast::max(_2614.x, _2614.y)), 0.0);
                break;
            } while(false);
            bool _2641 = _4068.x > 0.0;
            float4 _4197;
            if (_2641)
            {
                uint _2644 = _1294._m9.y;
                uint _2648 = _1294._m9.w;
                _4197 = _151[_2644].sample(_160[_2648], float2(_4085.z, -_4085.y), gradient2d(float2(_4082.z, -_4082.y), float2(_4079.z, -_4079.y)));
            }
            else
            {
                _4197 = float4(0.0);
            }
            bool _2666 = _4068.y > 0.0;
            float4 _4193;
            if (_2666)
            {
                uint _2669 = _1294._m9.y;
                uint _2673 = _1294._m9.w;
                _4193 = _151[_2669].sample(_160[_2673], float2(_4085.x, -_4085.z), gradient2d(float2(_4082.x, -_4082.z), float2(_4079.x, -_4079.z)));
            }
            else
            {
                _4193 = float4(0.0);
            }
            bool _2691 = _4068.z > 0.0;
            float4 _4189;
            if (_2691)
            {
                uint _2694 = _1294._m9.y;
                uint _2698 = _1294._m9.w;
                _4189 = _151[_2694].sample(_160[_2698], float2(_4085.x, -_4085.y), gradient2d(float2(_4082.x, -_4082.y), float2(_4079.x, -_4079.y)));
            }
            else
            {
                _4189 = float4(0.0);
            }
            float4 _4206;
            if (_2641)
            {
                uint _2801 = _1294._m9.y;
                uint _2805 = _1294._m9.w;
                _4206 = _151[_2801].sample(_160[_2805], float2(_4085.z, -_4085.y), level(_4188));
            }
            else
            {
                _4206 = float4(0.0);
            }
            float4 _4202;
            if (_2666)
            {
                uint _2821 = _1294._m9.y;
                uint _2825 = _1294._m9.w;
                _4202 = _151[_2821].sample(_160[_2825], float2(_4085.x, -_4085.z), level(_4188));
            }
            else
            {
                _4202 = float4(0.0);
            }
            float4 _4198;
            if (_2691)
            {
                uint _2841 = _1294._m9.y;
                uint _2845 = _1294._m9.w;
                _4198 = _151[_2841].sample(_160[_2845], float2(_4085.x, -_4085.y), level(_4188));
            }
            else
            {
                _4198 = float4(0.0);
            }
            float3 _2891 = (_4197.xyz * 2.0) - float3(1.0);
            float3 _2906 = (_4206.xyz * 2.0) - float3(1.0);
            float3 _2921 = (_4193.xyz * 2.0) - float3(1.0);
            float3 _2936 = (_4202.xyz * 2.0) - float3(1.0);
            float2 _2551 = (_2921.xy / float2(fast::max(_2921.z, 0.001000000047497451305389404296875))) - (_2936.xy / float2(fast::max(_2936.z, 0.001000000047497451305389404296875)));
            float3 _2951 = (_4189.xyz * 2.0) - float3(1.0);
            float3 _2966 = (_4198.xyz * 2.0) - float3(1.0);
            _4207 = fast::normalize(_4187 + ((_4064 * (((float3(0.0, ((_2891.xy / float2(fast::max(_2891.z, 0.001000000047497451305389404296875))) - (_2906.xy / float2(fast::max(_2906.z, 0.001000000047497451305389404296875)))).yx) * _4068.x) + (float3(_2551.x, 0.0, _2551.y) * _4068.y)) + (float3((_2951.xy / float2(fast::max(_2951.z, 0.001000000047497451305389404296875))) - (_2966.xy / float2(fast::max(_2966.z, 0.001000000047497451305389404296875))), 0.0) * _4068.z))) * _4072));
        }
        else
        {
            _4207 = _4187;
        }
        float3 _4208;
        if (gl_FrontFacing)
        {
            _4208 = _4207;
        }
        else
        {
            _4208 = -_4207;
        }
        float4 _4209;
        do
        {
            if (_1294._m6.x == 4294967295u)
            {
                _4209 = float4(1.0);
                break;
            }
            uint _2985 = _1294._m6.x;
            uint _2989 = _1294._m8.x;
            _4209 = _151[_2985].sample(_160[_2989], in.m_169);
            break;
        } while(false);
        bool _1398 = _1302._m19 != 0u;
        float3 _4212;
        if (_1398)
        {
            uint _3065 = (in.m_500.x * 747796405u) + 2891336453u;
            uint _3073 = ((_3065 >> ((_3065 >> 28u) + 4u)) ^ _3065) * 277803737u;
            uint _3077 = (_3073 >> 22u) ^ _3073;
            uint _4210;
            if (_1302._m19 == 1u)
            {
                uint _3084 = ((_3077 + in.m_500.y) * 747796405u) + 2891336453u;
                uint _3092 = ((_3084 >> ((_3084 >> 28u) + 4u)) ^ _3084) * 277803737u;
                _4210 = (_3092 >> 22u) ^ _3092;
            }
            else
            {
                _4210 = _3077;
            }
            float3 _3034 = dfdx(in.m_543);
            float3 _3036 = dfdy(in.m_543);
            float3 _3037 = cross(_3034, _3036);
            float _4211;
            if (dot(_3037, _3037) > 0.0)
            {
                _4211 = abs(dot(fast::normalize(_3037), fast::normalize(_1302._m14.xyz)));
            }
            else
            {
                _4211 = 0.0;
            }
            _4212 = (float3(0.20000000298023223876953125) + ((float3(uint3(_4210, _4210 >> 8u, _4210 >> 16u) & uint3(255u)) * 0.800000011920928955078125) * float3(0.0039215688593685626983642578125))) * (0.300000011920928955078125 + (0.699999988079071044921875 * _4211));
        }
        else
        {
            _4212 = float3(0.0);
        }
        float _4261;
        if (_1302._m11 != 0u)
        {
            float _1423 = fwidth(_4222.w);
            float _1427 = fast::clamp(((_4222.w - _1294._m3.w) / fast::max(_1423, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
            if (_1427 <= 0.0)
            {
                discard_fragment();
            }
            _4261 = _1427;
        }
        else
        {
            if (_4222.w < _1294._m3.w)
            {
                discard_fragment();
            }
            _4261 = 1.0;
        }
        if (_1398)
        {
            out.m_1447 = float4(_4212, _4261);
            break;
        }
        float _1461 = fast::clamp(_1294._m4.x * _4113.z, 0.0, 1.0);
        float _1469 = fast::clamp(_1294._m4.y * _4113.y, 0.04500000178813934326171875, 1.0);
        float _1473 = _1469 * _1469;
        float3 _1480 = fast::normalize(_1302._m1.xyz - in.m_543);
        float3 _1489 = (_4222.xyz * _1302._m0.xyz) * (1.0 + (_1294._m4.w * (_4114.x - 1.0)));
        float3 _4256;
        if (_1302._m2.w != 0.0)
        {
            float _4237;
            do
            {
                if (_1302._m6 == 4294967295u)
                {
                    _4237 = 1.0;
                    break;
                }
                if (distance(in.m_543, _1302._m1.xyz) > _1302._m9)
                {
                    _4237 = 1.0;
                    break;
                }
                float4 _3138 = _1302._m7 * float4(in.m_543 + ((_2397 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1302._m8 * 1.5)), 1.0);
                float3 _3144 = _3138.xyz / float3(_3138.w);
                float2 _3149 = (_3144.xy * 0.5) + float2(0.5);
                bool _3152 = any(_3149 < float2(0.0));
                bool _3159;
                if (!_3152)
                {
                    _3159 = any(_3149 > float2(1.0));
                }
                else
                {
                    _3159 = _3152;
                }
                bool _3166;
                if (!_3159)
                {
                    _3166 = _3144.z > 1.0;
                }
                else
                {
                    _3166 = _3159;
                }
                if (_3166)
                {
                    _4237 = 1.0;
                    break;
                }
                float2 _3182 = float2(1.0) / float2(int2(_151[_1302._m6].get_width(), _151[_1302._m6].get_height()));
                int _4232;
                float _4233;
                _4233 = 0.0;
                _4232 = -1;
                float _4236;
                for (; _4232 <= 1; _4233 = _4236, _4232++)
                {
                    _4236 = _4233;
                    for (int _4234 = -1; _4234 <= 1; )
                    {
                        _4236 += float(_3144.z <= _151[_1302._m6].sample(_160[_1302._m10], (_3149 + (float2(float(_4234), float(_4232)) * _3182))).x);
                        _4234++;
                        continue;
                    }
                }
                _4237 = _4233 * 0.111111111938953399658203125;
                break;
            } while(false);
            float3 _4243;
            do
            {
                float _3253 = dot(_4208, _1302._m2.xyz);
                if (_3253 <= 0.0)
                {
                    _4243 = float3(0.0);
                    break;
                }
                float _3261 = fast::max(dot(_4208, _1480), 9.9999997473787516355514526367188e-05);
                float3 _3265 = fast::normalize(_1302._m2.xyz + _1480);
                float3 _3269 = mix(float3(0.039999999105930328369140625), _4222.xyz, float3(_1461));
                float3 _3318 = _3269 + ((float3(1.0) - _3269) * powr(1.0 - fast::max(dot(_1480, _3265), 0.0), 5.0));
                float _3279 = fast::max(dot(_4208, _3265), 0.0);
                float _3325 = _1473 * _1473;
                float _3332 = ((_3279 * _3279) * (_3325 - 1.0)) + 1.0;
                float _3352 = 1.0 - _3325;
                _4243 = ((((((float3(1.0) - _3318) * (1.0 - _1461)) * _4222.xyz) * float3(0.3183098733425140380859375)) + (_3318 * ((_3325 / ((3.1415927410125732421875 * _3332) * _3332)) * (0.5 / ((_3253 * sqrt(((_3261 * _3261) * _3352) + _3325)) + (_3261 * sqrt(((_3253 * _3253) * _3352) + _3325))))))) * (_1302._m3.xyz * _4237)) * _3253;
                break;
            } while(false);
            _4256 = _1489 + _4243;
        }
        else
        {
            _4256 = _1489;
        }
        uint2 _4253;
        if (_1302._m5 > 0u)
        {
            uint2 _1553 = min(uint2(gl_FragCoord.xy / _1302._m15), uint2(15u, 8u));
            float _1562 = dot(_1302._m14.xyz, in.m_543) + _1302._m14.w;
            float _4250;
            if (_1302._m18 != 0u)
            {
                _4250 = log(fast::max(_1562, 9.9999999747524270787835121154785e-07));
            }
            else
            {
                _4250 = _1562;
            }
            _4253 = _1285._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_4250 * _1302._m16) - _1302._m17), 0.0, 23.0)) * 9u) + _1553.y) * 16u) + _1553.x];
        }
        else
        {
            _4253 = uint2(0u);
        }
        float3 _4254;
        _4254 = _4256;
        float3 _1703;
        for (uint _4251 = 0u; _4251 < _4253.y; _4254 = _1703, _4251++)
        {
            uint _1631 = _4253.x + _4251;
            _1635 _1647;
            _1647._m0 = _1285._m3->_m0._m4->_m0[_1285._m3->_m0._m13->_m0[_1631]]._m0;
            _1647._m1 = _1285._m3->_m0._m4->_m0[_1285._m3->_m0._m13->_m0[_1631]]._m1;
            float3 _1653 = _1647._m0.xyz - in.m_543;
            float _1658 = fast::max(dot(_1653, _1653), 9.9999997473787516355514526367188e-05);
            float _1666 = _1658 / (_1647._m0.w * _1647._m0.w);
            float _1672 = fast::clamp(1.0 - (_1666 * _1666), 0.0, 1.0);
            float3 _1686 = _1653 * rsqrt(_1658);
            float3 _4274;
            do
            {
                float _3394 = dot(_4208, _1686);
                if (_3394 <= 0.0)
                {
                    _4274 = float3(0.0);
                    break;
                }
                float _3402 = fast::max(dot(_4208, _1480), 9.9999997473787516355514526367188e-05);
                float3 _3406 = fast::normalize(_1686 + _1480);
                float3 _3410 = mix(float3(0.039999999105930328369140625), _4222.xyz, float3(_1461));
                float3 _3459 = _3410 + ((float3(1.0) - _3410) * powr(1.0 - fast::max(dot(_1480, _3406), 0.0), 5.0));
                float _3420 = fast::max(dot(_4208, _3406), 0.0);
                float _3466 = _1473 * _1473;
                float _3473 = ((_3420 * _3420) * (_3466 - 1.0)) + 1.0;
                float _3493 = 1.0 - _3466;
                _4274 = ((((((float3(1.0) - _3459) * (1.0 - _1461)) * _4222.xyz) * float3(0.3183098733425140380859375)) + (_3459 * ((_3466 / ((3.1415927410125732421875 * _3473) * _3473)) * (0.5 / ((_3394 * sqrt(((_3402 * _3402) * _3493) + _3466)) + (_3402 * sqrt(((_3394 * _3394) * _3493) + _3466))))))) * (_1647._m1.xyz * ((_1672 * _1672) / _1658))) * _3394;
                break;
            } while(false);
            _1703 = _4254 + _4274;
        }
        out.m_1447 = float4(_4254 + (_1294._m3.xyz * _4209.xyz), _4261);
        break;
    } while(false);
    return out;
}

