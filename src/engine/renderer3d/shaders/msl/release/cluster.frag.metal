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
struct _1300;
struct _1291;
struct _1294;
struct _1296;
struct _1298;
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

struct _1275
{
    float4x4 _m0;
    device _1277* _m1;
    device _1281* _m2;
    device _1283* _m3;
    device _1300* _m4;
};

struct _1277
{
    uint2 _m0[1];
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

struct _1288
{
    device _1291* _m0;
    device _1294* _m1;
    device _1296* _m2;
    device _1298* _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
    float _m9;
};

struct _1289
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _1291
{
    _1289 _m0[1];
};

struct _1292
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
    char _m0_final_padding[8];
};

struct _1294
{
    _1292 _m0[1];
};

struct _1296
{
    uint _m0[1];
};

struct _1298
{
    uint _m0[1];
};

struct _1300
{
    _1288 _m0[1];
};

struct _1619
{
    float4 _m0;
    float4 _m1;
};

constant float3x3 _4044 = {};
constant float3 _4048 = {};
constant float _4052 = {};
constant float4 _4260 = {};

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
    float4 m_1431 [[color(0)]];
};

struct main0_in
{
    float3 m_543 [[user(locn0)]];
    float3 m_986 [[user(locn1)]];
    float4 m_996 [[user(locn2)]];
    float2 m_169 [[user(locn3)]];
    uint m_1306 [[user(locn4)]];
    float3 m_1083 [[user(locn5)]];
    uint2 m_500 [[user(locn6)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _1275& _1302 [[buffer(2)]], bool gl_FrontFacing [[front_facing]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _151 {spvDescriptorSet0.m_151};
    spvDescriptorArray<sampler> _160 {spvDescriptorSet1.m_160};

    main0_out out = {};
    do
    {
        _121 _1311;
        _1311._m0 = _1302._m2->_m0[in.m_1306]._m0;
        _1311._m1[0] = _1302._m2->_m0[in.m_1306]._m1[0];
        _1311._m1[1] = _1302._m2->_m0[in.m_1306]._m1[1];
        _1311._m1[2] = _1302._m2->_m0[in.m_1306]._m1[2];
        _1311._m2 = _1302._m2->_m0[in.m_1306]._m2;
        _1311._m3 = _1302._m2->_m0[in.m_1306]._m3;
        _1311._m4 = _1302._m2->_m0[in.m_1306]._m4;
        _1311._m5 = _1302._m2->_m0[in.m_1306]._m5;
        _1311._m6 = _1302._m2->_m0[in.m_1306]._m6;
        _1311._m7 = _1302._m2->_m0[in.m_1306]._m7;
        _1311._m8 = _1302._m2->_m0[in.m_1306]._m8;
        _1311._m9 = _1302._m2->_m0[in.m_1306]._m9;
        _1311._m10 = _1302._m2->_m0[in.m_1306]._m10;
        _51 _1319;
        _1319._m0 = _1302._m3->_m0._m0;
        _1319._m1 = _1302._m3->_m0._m1;
        _1319._m2 = _1302._m3->_m0._m2;
        _1319._m3 = _1302._m3->_m0._m3;
        _1319._m5 = _1302._m3->_m0._m5;
        _1319._m6 = _1302._m3->_m0._m6;
        _1319._m7 = _1302._m3->_m0._m7;
        _1319._m8 = _1302._m3->_m0._m8;
        _1319._m9 = _1302._m3->_m0._m9;
        _1319._m10 = _1302._m3->_m0._m10;
        _1319._m11 = _1302._m3->_m0._m11;
        _1319._m14 = _1302._m3->_m0._m14;
        _1319._m15 = _1302._m3->_m0._m15;
        _1319._m16 = _1302._m3->_m0._m16;
        _1319._m17 = _1302._m3->_m0._m17;
        _1319._m18 = _1302._m3->_m0._m18;
        _1319._m19 = _1302._m3->_m0._m19;
        bool _1322 = _1311._m9.x != 4294967295u;
        bool _1329;
        if (!_1322)
        {
            _1329 = _1311._m9.y != 4294967295u;
        }
        else
        {
            _1329 = _1322;
        }
        float3x3 _4042;
        float3 _4046;
        float _4050;
        float _4054;
        float3 _4057;
        float3 _4060;
        float3 _4063;
        if (_1329)
        {
            float3 _1752 = dfdx(in.m_1083);
            float3 _1754 = dfdy(in.m_1083);
            float _1767 = fast::max(length(_1752), length(_1754));
            float2 _1769 = dfdx(in.m_169);
            float2 _1771 = dfdy(in.m_169);
            bool _1774 = _1311._m5.x != 4294967295u;
            uint _4035;
            if (_1774)
            {
                _4035 = _1311._m5.x;
            }
            else
            {
                _4035 = _1311._m5.z;
            }
            uint _4036;
            if (_1774)
            {
                _4036 = _1311._m7.x;
            }
            else
            {
                _4036 = _1311._m7.z;
            }
            float _4039;
            if (_4035 != 4294967295u)
            {
                uint _1799 = _4035;
                uint _1803 = _4036;
                float2 _1809 = float2(int2(_151[_1799].get_width(), _151[_1799].get_height()));
                _4039 = fast::max(_1767 / fast::max(fast::max(length(_1769 * _1809), length(_1771 * _1809)), 9.9999999392252902907785028219223e-09), _1767) * _1311._m10.x;
            }
            else
            {
                _4039 = 0.0;
            }
            float3x3 _1857 = float3x3(fast::normalize(_1311._m0[0].xyz), fast::normalize(_1311._m0[1].xyz), fast::normalize(_1311._m0[2].xyz));
            float3 _1861 = cross(_1752, _1754);
            float3 _4037;
            if (dot(_1861, _1861) > 0.0)
            {
                _4037 = abs(fast::normalize(_1861));
            }
            else
            {
                _4037 = abs(transpose(_1857) * fast::normalize(in.m_986));
            }
            float3 _1882 = _4037 * _4037;
            float3 _1885 = _1882 * _1882;
            float3 _1900 = fast::max((_1885 / float3((_1885.x + _1885.y) + _1885.z)) - float3(0.0199999995529651641845703125), float3(0.0));
            _4063 = in.m_1083 * _1311._m10.x;
            _4060 = _1752 * _1311._m10.x;
            _4057 = _1754 * _1311._m10.x;
            _4054 = _4039;
            _4050 = _1311._m10.y;
            _4046 = _1900 / float3((_1900.x + _1900.y) + _1900.z);
            _4042 = _1857;
        }
        else
        {
            _4063 = _4048;
            _4060 = _4048;
            _4057 = _4048;
            _4054 = _4052;
            _4050 = _4052;
            _4046 = _4048;
            _4042 = _4044;
        }
        float4 _4040;
        do
        {
            if (_1311._m5.x == 4294967295u)
            {
                _4040 = float4(1.0);
                break;
            }
            uint _1925 = _1311._m5.x;
            uint _1929 = _1311._m7.x;
            _4040 = _151[_1925].sample(_160[_1929], in.m_169);
            break;
        } while(false);
        float4 _1348 = _1311._m2 * _4040;
        float4 _4200;
        if (_1322)
        {
            float _4065;
            do
            {
                if (_4054 == 0.0)
                {
                    _4065 = 32.0;
                    break;
                }
                uint _2003 = _1311._m9.x;
                uint _2007 = _1311._m9.z;
                float2 _2013 = float2(int2(_151[_2003].get_width(), _151[_2003].get_height()));
                _4065 = fast::max(log2(_4054 * fast::max(_2013.x, _2013.y)), 0.0);
                break;
            } while(false);
            bool _2040 = _4046.x > 0.0;
            float4 _4074;
            if (_2040)
            {
                uint _2043 = _1311._m9.x;
                uint _2047 = _1311._m9.z;
                _4074 = _151[_2043].sample(_160[_2047], float2(_4063.z, -_4063.y), gradient2d(float2(_4060.z, -_4060.y), float2(_4057.z, -_4057.y)));
            }
            else
            {
                _4074 = float4(0.0);
            }
            bool _2065 = _4046.y > 0.0;
            float4 _4070;
            if (_2065)
            {
                uint _2068 = _1311._m9.x;
                uint _2072 = _1311._m9.z;
                _4070 = _151[_2068].sample(_160[_2072], float2(_4063.x, -_4063.z), gradient2d(float2(_4060.x, -_4060.z), float2(_4057.x, -_4057.z)));
            }
            else
            {
                _4070 = float4(0.0);
            }
            bool _2090 = _4046.z > 0.0;
            float4 _4066;
            if (_2090)
            {
                uint _2093 = _1311._m9.x;
                uint _2097 = _1311._m9.z;
                _4066 = _151[_2093].sample(_160[_2097], float2(_4063.x, -_4063.y), gradient2d(float2(_4060.x, -_4060.y), float2(_4057.x, -_4057.y)));
            }
            else
            {
                _4066 = float4(0.0);
            }
            float4 _4083;
            if (_2040)
            {
                uint _2219 = _1311._m9.x;
                uint _2223 = _1311._m9.z;
                _4083 = _151[_2219].sample(_160[_2223], float2(_4063.z, -_4063.y), level(_4065));
            }
            else
            {
                _4083 = float4(0.0);
            }
            float4 _4079;
            if (_2065)
            {
                uint _2239 = _1311._m9.x;
                uint _2243 = _1311._m9.z;
                _4079 = _151[_2239].sample(_160[_2243], float2(_4063.x, -_4063.z), level(_4065));
            }
            else
            {
                _4079 = float4(0.0);
            }
            float4 _4075;
            if (_2090)
            {
                uint _2259 = _1311._m9.x;
                uint _2263 = _1311._m9.z;
                _4075 = _151[_2259].sample(_160[_2263], float2(_4063.x, -_4063.y), level(_4065));
            }
            else
            {
                _4075 = float4(0.0);
            }
            float3 _1361 = _1348.xyz * mix(float3(1.0), (((_4074 * _4046.x) + (_4070 * _4046.y)) + (_4066 * _4046.z)).xyz / fast::max((((_4083 * _4046.x) + (_4079 * _4046.y)) + (_4075 * _4046.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_4050));
            float4 _3943;
            _3943.x = _1361.x;
            _3943.y = _1361.y;
            _3943.z = _1361.z;
            _4200 = _3943;
        }
        else
        {
            _4200 = _1348;
        }
        float4 _4091;
        do
        {
            if (_1311._m5.y == 4294967295u)
            {
                _4091 = float4(1.0);
                break;
            }
            uint _2332 = _1311._m5.y;
            uint _2336 = _1311._m7.y;
            _4091 = _151[_2332].sample(_160[_2336], in.m_169);
            break;
        } while(false);
        float4 _4092;
        do
        {
            if (_1311._m5.w == 4294967295u)
            {
                _4092 = float4(1.0);
                break;
            }
            uint _2355 = _1311._m5.w;
            uint _2359 = _1311._m7.w;
            _4092 = _151[_2355].sample(_160[_2359], in.m_169);
            break;
        } while(false);
        float3 _2380 = fast::normalize(in.m_986);
        float3 _4165;
        if (_1311._m5.z != 4294967295u)
        {
            float3 _2394 = fast::normalize(in.m_996.xyz - (_2380 * dot(_2380, in.m_996.xyz)));
            float4 _4163;
            do
            {
                if (_1311._m5.z == 4294967295u)
                {
                    _4163 = float4(0.5, 0.5, 1.0, 1.0);
                    break;
                }
                uint _2465 = _1311._m5.z;
                uint _2469 = _1311._m7.z;
                _4163 = _151[_2465].sample(_160[_2469], in.m_169);
                break;
            } while(false);
            float3 _2409 = (_4163.xyz * 2.0) - float3(1.0);
            float2 _2414 = _2409.xy * _1311._m4.z;
            _4165 = fast::normalize(((_2394 * _2414.x) + ((cross(_2380, _2394) * in.m_996.w) * _2414.y)) + (_2380 * _2409.z));
        }
        else
        {
            _4165 = _2380;
        }
        float3 _4185;
        if (_1311._m9.y != 4294967295u)
        {
            float _4166;
            do
            {
                if (_4054 == 0.0)
                {
                    _4166 = 32.0;
                    break;
                }
                uint _2587 = _1311._m9.y;
                uint _2591 = _1311._m9.w;
                float2 _2597 = float2(int2(_151[_2587].get_width(), _151[_2587].get_height()));
                _4166 = fast::max(log2(_4054 * fast::max(_2597.x, _2597.y)), 0.0);
                break;
            } while(false);
            bool _2624 = _4046.x > 0.0;
            float4 _4175;
            if (_2624)
            {
                uint _2627 = _1311._m9.y;
                uint _2631 = _1311._m9.w;
                _4175 = _151[_2627].sample(_160[_2631], float2(_4063.z, -_4063.y), gradient2d(float2(_4060.z, -_4060.y), float2(_4057.z, -_4057.y)));
            }
            else
            {
                _4175 = float4(0.0);
            }
            bool _2649 = _4046.y > 0.0;
            float4 _4171;
            if (_2649)
            {
                uint _2652 = _1311._m9.y;
                uint _2656 = _1311._m9.w;
                _4171 = _151[_2652].sample(_160[_2656], float2(_4063.x, -_4063.z), gradient2d(float2(_4060.x, -_4060.z), float2(_4057.x, -_4057.z)));
            }
            else
            {
                _4171 = float4(0.0);
            }
            bool _2674 = _4046.z > 0.0;
            float4 _4167;
            if (_2674)
            {
                uint _2677 = _1311._m9.y;
                uint _2681 = _1311._m9.w;
                _4167 = _151[_2677].sample(_160[_2681], float2(_4063.x, -_4063.y), gradient2d(float2(_4060.x, -_4060.y), float2(_4057.x, -_4057.y)));
            }
            else
            {
                _4167 = float4(0.0);
            }
            float4 _4184;
            if (_2624)
            {
                uint _2784 = _1311._m9.y;
                uint _2788 = _1311._m9.w;
                _4184 = _151[_2784].sample(_160[_2788], float2(_4063.z, -_4063.y), level(_4166));
            }
            else
            {
                _4184 = float4(0.0);
            }
            float4 _4180;
            if (_2649)
            {
                uint _2804 = _1311._m9.y;
                uint _2808 = _1311._m9.w;
                _4180 = _151[_2804].sample(_160[_2808], float2(_4063.x, -_4063.z), level(_4166));
            }
            else
            {
                _4180 = float4(0.0);
            }
            float4 _4176;
            if (_2674)
            {
                uint _2824 = _1311._m9.y;
                uint _2828 = _1311._m9.w;
                _4176 = _151[_2824].sample(_160[_2828], float2(_4063.x, -_4063.y), level(_4166));
            }
            else
            {
                _4176 = float4(0.0);
            }
            float3 _2874 = (_4175.xyz * 2.0) - float3(1.0);
            float3 _2889 = (_4184.xyz * 2.0) - float3(1.0);
            float3 _2904 = (_4171.xyz * 2.0) - float3(1.0);
            float3 _2919 = (_4180.xyz * 2.0) - float3(1.0);
            float2 _2534 = (_2904.xy / float2(fast::max(_2904.z, 0.001000000047497451305389404296875))) - (_2919.xy / float2(fast::max(_2919.z, 0.001000000047497451305389404296875)));
            float3 _2934 = (_4167.xyz * 2.0) - float3(1.0);
            float3 _2949 = (_4176.xyz * 2.0) - float3(1.0);
            _4185 = fast::normalize(_4165 + ((_4042 * (((float3(0.0, ((_2874.xy / float2(fast::max(_2874.z, 0.001000000047497451305389404296875))) - (_2889.xy / float2(fast::max(_2889.z, 0.001000000047497451305389404296875)))).yx) * _4046.x) + (float3(_2534.x, 0.0, _2534.y) * _4046.y)) + (float3((_2934.xy / float2(fast::max(_2934.z, 0.001000000047497451305389404296875))) - (_2949.xy / float2(fast::max(_2949.z, 0.001000000047497451305389404296875))), 0.0) * _4046.z))) * _4050));
        }
        else
        {
            _4185 = _4165;
        }
        float3 _4186;
        if (gl_FrontFacing)
        {
            _4186 = _4185;
        }
        else
        {
            _4186 = -_4185;
        }
        float4 _4187;
        do
        {
            if (_1311._m6.x == 4294967295u)
            {
                _4187 = float4(1.0);
                break;
            }
            uint _2968 = _1311._m6.x;
            uint _2972 = _1311._m8.x;
            _4187 = _151[_2968].sample(_160[_2972], in.m_169);
            break;
        } while(false);
        bool _1415 = _1319._m19 != 0u;
        float3 _4190;
        if (_1415)
        {
            uint _3048 = (in.m_500.x * 747796405u) + 2891336453u;
            uint _3056 = ((_3048 >> ((_3048 >> 28u) + 4u)) ^ _3048) * 277803737u;
            uint _3060 = (_3056 >> 22u) ^ _3056;
            uint _4188;
            if (_1319._m19 == 1u)
            {
                uint _3067 = ((_3060 + in.m_500.y) * 747796405u) + 2891336453u;
                uint _3075 = ((_3067 >> ((_3067 >> 28u) + 4u)) ^ _3067) * 277803737u;
                _4188 = (_3075 >> 22u) ^ _3075;
            }
            else
            {
                _4188 = _3060;
            }
            float3 _3017 = dfdx(in.m_543);
            float3 _3019 = dfdy(in.m_543);
            float3 _3020 = cross(_3017, _3019);
            float _4189;
            if (dot(_3020, _3020) > 0.0)
            {
                _4189 = abs(dot(fast::normalize(_3020), fast::normalize(_1319._m14.xyz)));
            }
            else
            {
                _4189 = 0.0;
            }
            _4190 = (float3(0.20000000298023223876953125) + ((float3(uint3(_4188, _4188 >> 8u, _4188 >> 16u) & uint3(255u)) * 0.800000011920928955078125) * float3(0.0039215688593685626983642578125))) * (0.300000011920928955078125 + (0.699999988079071044921875 * _4189));
        }
        else
        {
            _4190 = float3(0.0);
        }
        if (_1415)
        {
            out.m_1431 = float4(_4190, 1.0);
            break;
        }
        float _1445 = fast::clamp(_1311._m4.x * _4091.z, 0.0, 1.0);
        float _1453 = fast::clamp(_1311._m4.y * _4091.y, 0.04500000178813934326171875, 1.0);
        float _1457 = _1453 * _1453;
        float3 _1464 = fast::normalize(_1319._m1.xyz - in.m_543);
        float3 _1473 = (_4200.xyz * _1319._m0.xyz) * (1.0 + (_1311._m4.w * (_4092.x - 1.0)));
        float3 _4233;
        if (_1319._m2.w != 0.0)
        {
            float _4214;
            do
            {
                if (_1319._m6 == 4294967295u)
                {
                    _4214 = 1.0;
                    break;
                }
                if (distance(in.m_543, _1319._m1.xyz) > _1319._m9)
                {
                    _4214 = 1.0;
                    break;
                }
                float4 _3121 = _1319._m7 * float4(in.m_543 + ((_2380 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1319._m8 * 1.5)), 1.0);
                float3 _3127 = _3121.xyz / float3(_3121.w);
                float2 _3132 = (_3127.xy * 0.5) + float2(0.5);
                bool _3135 = any(_3132 < float2(0.0));
                bool _3142;
                if (!_3135)
                {
                    _3142 = any(_3132 > float2(1.0));
                }
                else
                {
                    _3142 = _3135;
                }
                bool _3149;
                if (!_3142)
                {
                    _3149 = _3127.z > 1.0;
                }
                else
                {
                    _3149 = _3142;
                }
                if (_3149)
                {
                    _4214 = 1.0;
                    break;
                }
                float2 _3165 = float2(1.0) / float2(int2(_151[_1319._m6].get_width(), _151[_1319._m6].get_height()));
                int _4209;
                float _4210;
                _4210 = 0.0;
                _4209 = -1;
                float _4213;
                for (; _4209 <= 1; _4210 = _4213, _4209++)
                {
                    _4213 = _4210;
                    for (int _4211 = -1; _4211 <= 1; )
                    {
                        _4213 += float(_3127.z <= _151[_1319._m6].sample(_160[_1319._m10], (_3132 + (float2(float(_4211), float(_4209)) * _3165))).x);
                        _4211++;
                        continue;
                    }
                }
                _4214 = _4210 * 0.111111111938953399658203125;
                break;
            } while(false);
            float3 _4220;
            do
            {
                float _3236 = dot(_4186, _1319._m2.xyz);
                if (_3236 <= 0.0)
                {
                    _4220 = float3(0.0);
                    break;
                }
                float _3244 = fast::max(dot(_4186, _1464), 9.9999997473787516355514526367188e-05);
                float3 _3248 = fast::normalize(_1319._m2.xyz + _1464);
                float3 _3252 = mix(float3(0.039999999105930328369140625), _4200.xyz, float3(_1445));
                float3 _3301 = _3252 + ((float3(1.0) - _3252) * powr(1.0 - fast::max(dot(_1464, _3248), 0.0), 5.0));
                float _3262 = fast::max(dot(_4186, _3248), 0.0);
                float _3308 = _1457 * _1457;
                float _3315 = ((_3262 * _3262) * (_3308 - 1.0)) + 1.0;
                float _3335 = 1.0 - _3308;
                _4220 = ((((((float3(1.0) - _3301) * (1.0 - _1445)) * _4200.xyz) * float3(0.3183098733425140380859375)) + (_3301 * ((_3308 / ((3.1415927410125732421875 * _3315) * _3315)) * (0.5 / ((_3236 * sqrt(((_3244 * _3244) * _3335) + _3308)) + (_3244 * sqrt(((_3236 * _3236) * _3335) + _3308))))))) * (_1319._m3.xyz * _4214)) * _3236;
                break;
            } while(false);
            _4233 = _1473 + _4220;
        }
        else
        {
            _4233 = _1473;
        }
        uint2 _4230;
        if (_1319._m5 > 0u)
        {
            uint2 _1537 = min(uint2(gl_FragCoord.xy / _1319._m15), uint2(15u, 8u));
            float _1546 = dot(_1319._m14.xyz, in.m_543) + _1319._m14.w;
            float _4227;
            if (_1319._m18 != 0u)
            {
                _4227 = log(fast::max(_1546, 9.9999999747524270787835121154785e-07));
            }
            else
            {
                _4227 = _1546;
            }
            _4230 = _1302._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_4227 * _1319._m16) - _1319._m17), 0.0, 23.0)) * 9u) + _1537.y) * 16u) + _1537.x];
        }
        else
        {
            _4230 = uint2(0u);
        }
        float3 _4231;
        _4231 = _4233;
        float3 _1687;
        for (uint _4228 = 0u; _4228 < _4230.y; _4231 = _1687, _4228++)
        {
            uint _1615 = _4230.x + _4228;
            _1619 _1631;
            _1631._m0 = _1302._m3->_m0._m4->_m0[_1302._m3->_m0._m13->_m0[_1615]]._m0;
            _1631._m1 = _1302._m3->_m0._m4->_m0[_1302._m3->_m0._m13->_m0[_1615]]._m1;
            float3 _1637 = _1631._m0.xyz - in.m_543;
            float _1642 = fast::max(dot(_1637, _1637), 9.9999997473787516355514526367188e-05);
            float _1650 = _1642 / (_1631._m0.w * _1631._m0.w);
            float _1656 = fast::clamp(1.0 - (_1650 * _1650), 0.0, 1.0);
            float3 _1670 = _1637 * rsqrt(_1642);
            float3 _4240;
            do
            {
                float _3377 = dot(_4186, _1670);
                if (_3377 <= 0.0)
                {
                    _4240 = float3(0.0);
                    break;
                }
                float _3385 = fast::max(dot(_4186, _1464), 9.9999997473787516355514526367188e-05);
                float3 _3389 = fast::normalize(_1670 + _1464);
                float3 _3393 = mix(float3(0.039999999105930328369140625), _4200.xyz, float3(_1445));
                float3 _3442 = _3393 + ((float3(1.0) - _3393) * powr(1.0 - fast::max(dot(_1464, _3389), 0.0), 5.0));
                float _3403 = fast::max(dot(_4186, _3389), 0.0);
                float _3449 = _1457 * _1457;
                float _3456 = ((_3403 * _3403) * (_3449 - 1.0)) + 1.0;
                float _3476 = 1.0 - _3449;
                _4240 = ((((((float3(1.0) - _3442) * (1.0 - _1445)) * _4200.xyz) * float3(0.3183098733425140380859375)) + (_3442 * ((_3449 / ((3.1415927410125732421875 * _3456) * _3456)) * (0.5 / ((_3377 * sqrt(((_3385 * _3385) * _3476) + _3449)) + (_3385 * sqrt(((_3377 * _3377) * _3476) + _3449))))))) * (_1631._m1.xyz * ((_1656 * _1656) / _1642))) * _3377;
                break;
            } while(false);
            _1687 = _4231 + _4240;
        }
        out.m_1431 = float4(_4231 + (_1311._m3.xyz * _4187.xyz), 1.0);
        break;
    } while(false);
    return out;
}

