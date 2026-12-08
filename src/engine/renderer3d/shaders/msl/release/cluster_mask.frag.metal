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

struct _1652
{
    float4 _m0;
    float4 _m1;
};

constant float3x3 _4082 = {};
constant float3 _4086 = {};
constant float _4090 = {};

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
    float4 m_1464 [[color(0)]];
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
        float3x3 _4080;
        float3 _4084;
        float _4088;
        float _4092;
        float3 _4095;
        float3 _4098;
        float3 _4101;
        if (_1329)
        {
            float3 _1785 = dfdx(in.m_1083);
            float3 _1787 = dfdy(in.m_1083);
            float _1800 = fast::max(length(_1785), length(_1787));
            float2 _1802 = dfdx(in.m_169);
            float2 _1804 = dfdy(in.m_169);
            bool _1807 = _1311._m5.x != 4294967295u;
            uint _4073;
            if (_1807)
            {
                _4073 = _1311._m5.x;
            }
            else
            {
                _4073 = _1311._m5.z;
            }
            uint _4074;
            if (_1807)
            {
                _4074 = _1311._m7.x;
            }
            else
            {
                _4074 = _1311._m7.z;
            }
            float _4077;
            if (_4073 != 4294967295u)
            {
                uint _1832 = _4073;
                uint _1836 = _4074;
                float2 _1842 = float2(int2(_151[_1832].get_width(), _151[_1832].get_height()));
                _4077 = fast::max(_1800 / fast::max(fast::max(length(_1802 * _1842), length(_1804 * _1842)), 9.9999999392252902907785028219223e-09), _1800) * _1311._m10.x;
            }
            else
            {
                _4077 = 0.0;
            }
            float3x3 _1890 = float3x3(fast::normalize(_1311._m0[0].xyz), fast::normalize(_1311._m0[1].xyz), fast::normalize(_1311._m0[2].xyz));
            float3 _1894 = cross(_1785, _1787);
            float3 _4075;
            if (dot(_1894, _1894) > 0.0)
            {
                _4075 = abs(fast::normalize(_1894));
            }
            else
            {
                _4075 = abs(transpose(_1890) * fast::normalize(in.m_986));
            }
            float3 _1915 = _4075 * _4075;
            float3 _1918 = _1915 * _1915;
            float3 _1933 = fast::max((_1918 / float3((_1918.x + _1918.y) + _1918.z)) - float3(0.0199999995529651641845703125), float3(0.0));
            _4101 = in.m_1083 * _1311._m10.x;
            _4098 = _1785 * _1311._m10.x;
            _4095 = _1787 * _1311._m10.x;
            _4092 = _4077;
            _4088 = _1311._m10.y;
            _4084 = _1933 / float3((_1933.x + _1933.y) + _1933.z);
            _4080 = _1890;
        }
        else
        {
            _4101 = _4086;
            _4098 = _4086;
            _4095 = _4086;
            _4092 = _4090;
            _4088 = _4090;
            _4084 = _4086;
            _4080 = _4082;
        }
        float4 _4078;
        do
        {
            if (_1311._m5.x == 4294967295u)
            {
                _4078 = float4(1.0);
                break;
            }
            uint _1958 = _1311._m5.x;
            uint _1962 = _1311._m7.x;
            _4078 = _151[_1958].sample(_160[_1962], in.m_169);
            break;
        } while(false);
        float4 _1348 = _1311._m2 * _4078;
        float4 _4238;
        if (_1322)
        {
            float _4103;
            do
            {
                if (_4092 == 0.0)
                {
                    _4103 = 32.0;
                    break;
                }
                uint _2036 = _1311._m9.x;
                uint _2040 = _1311._m9.z;
                float2 _2046 = float2(int2(_151[_2036].get_width(), _151[_2036].get_height()));
                _4103 = fast::max(log2(_4092 * fast::max(_2046.x, _2046.y)), 0.0);
                break;
            } while(false);
            bool _2073 = _4084.x > 0.0;
            float4 _4112;
            if (_2073)
            {
                uint _2076 = _1311._m9.x;
                uint _2080 = _1311._m9.z;
                _4112 = _151[_2076].sample(_160[_2080], float2(_4101.z, -_4101.y), gradient2d(float2(_4098.z, -_4098.y), float2(_4095.z, -_4095.y)));
            }
            else
            {
                _4112 = float4(0.0);
            }
            bool _2098 = _4084.y > 0.0;
            float4 _4108;
            if (_2098)
            {
                uint _2101 = _1311._m9.x;
                uint _2105 = _1311._m9.z;
                _4108 = _151[_2101].sample(_160[_2105], float2(_4101.x, -_4101.z), gradient2d(float2(_4098.x, -_4098.z), float2(_4095.x, -_4095.z)));
            }
            else
            {
                _4108 = float4(0.0);
            }
            bool _2123 = _4084.z > 0.0;
            float4 _4104;
            if (_2123)
            {
                uint _2126 = _1311._m9.x;
                uint _2130 = _1311._m9.z;
                _4104 = _151[_2126].sample(_160[_2130], float2(_4101.x, -_4101.y), gradient2d(float2(_4098.x, -_4098.y), float2(_4095.x, -_4095.y)));
            }
            else
            {
                _4104 = float4(0.0);
            }
            float4 _4121;
            if (_2073)
            {
                uint _2252 = _1311._m9.x;
                uint _2256 = _1311._m9.z;
                _4121 = _151[_2252].sample(_160[_2256], float2(_4101.z, -_4101.y), level(_4103));
            }
            else
            {
                _4121 = float4(0.0);
            }
            float4 _4117;
            if (_2098)
            {
                uint _2272 = _1311._m9.x;
                uint _2276 = _1311._m9.z;
                _4117 = _151[_2272].sample(_160[_2276], float2(_4101.x, -_4101.z), level(_4103));
            }
            else
            {
                _4117 = float4(0.0);
            }
            float4 _4113;
            if (_2123)
            {
                uint _2292 = _1311._m9.x;
                uint _2296 = _1311._m9.z;
                _4113 = _151[_2292].sample(_160[_2296], float2(_4101.x, -_4101.y), level(_4103));
            }
            else
            {
                _4113 = float4(0.0);
            }
            float3 _1361 = _1348.xyz * mix(float3(1.0), (((_4112 * _4084.x) + (_4108 * _4084.y)) + (_4104 * _4084.z)).xyz / fast::max((((_4121 * _4084.x) + (_4117 * _4084.y)) + (_4113 * _4084.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_4088));
            float4 _3977 = _1348;
            _3977.x = _1361.x;
            _3977.y = _1361.y;
            _3977.z = _1361.z;
            _4238 = _3977;
        }
        else
        {
            _4238 = _1348;
        }
        float4 _4129;
        do
        {
            if (_1311._m5.y == 4294967295u)
            {
                _4129 = float4(1.0);
                break;
            }
            uint _2365 = _1311._m5.y;
            uint _2369 = _1311._m7.y;
            _4129 = _151[_2365].sample(_160[_2369], in.m_169);
            break;
        } while(false);
        float4 _4130;
        do
        {
            if (_1311._m5.w == 4294967295u)
            {
                _4130 = float4(1.0);
                break;
            }
            uint _2388 = _1311._m5.w;
            uint _2392 = _1311._m7.w;
            _4130 = _151[_2388].sample(_160[_2392], in.m_169);
            break;
        } while(false);
        float3 _2413 = fast::normalize(in.m_986);
        float3 _4203;
        if (_1311._m5.z != 4294967295u)
        {
            float3 _2427 = fast::normalize(in.m_996.xyz - (_2413 * dot(_2413, in.m_996.xyz)));
            float4 _4201;
            do
            {
                if (_1311._m5.z == 4294967295u)
                {
                    _4201 = float4(0.5, 0.5, 1.0, 1.0);
                    break;
                }
                uint _2498 = _1311._m5.z;
                uint _2502 = _1311._m7.z;
                _4201 = _151[_2498].sample(_160[_2502], in.m_169);
                break;
            } while(false);
            float3 _2442 = (_4201.xyz * 2.0) - float3(1.0);
            float2 _2447 = _2442.xy * _1311._m4.z;
            _4203 = fast::normalize(((_2427 * _2447.x) + ((cross(_2413, _2427) * in.m_996.w) * _2447.y)) + (_2413 * _2442.z));
        }
        else
        {
            _4203 = _2413;
        }
        float3 _4223;
        if (_1311._m9.y != 4294967295u)
        {
            float _4204;
            do
            {
                if (_4092 == 0.0)
                {
                    _4204 = 32.0;
                    break;
                }
                uint _2620 = _1311._m9.y;
                uint _2624 = _1311._m9.w;
                float2 _2630 = float2(int2(_151[_2620].get_width(), _151[_2620].get_height()));
                _4204 = fast::max(log2(_4092 * fast::max(_2630.x, _2630.y)), 0.0);
                break;
            } while(false);
            bool _2657 = _4084.x > 0.0;
            float4 _4213;
            if (_2657)
            {
                uint _2660 = _1311._m9.y;
                uint _2664 = _1311._m9.w;
                _4213 = _151[_2660].sample(_160[_2664], float2(_4101.z, -_4101.y), gradient2d(float2(_4098.z, -_4098.y), float2(_4095.z, -_4095.y)));
            }
            else
            {
                _4213 = float4(0.0);
            }
            bool _2682 = _4084.y > 0.0;
            float4 _4209;
            if (_2682)
            {
                uint _2685 = _1311._m9.y;
                uint _2689 = _1311._m9.w;
                _4209 = _151[_2685].sample(_160[_2689], float2(_4101.x, -_4101.z), gradient2d(float2(_4098.x, -_4098.z), float2(_4095.x, -_4095.z)));
            }
            else
            {
                _4209 = float4(0.0);
            }
            bool _2707 = _4084.z > 0.0;
            float4 _4205;
            if (_2707)
            {
                uint _2710 = _1311._m9.y;
                uint _2714 = _1311._m9.w;
                _4205 = _151[_2710].sample(_160[_2714], float2(_4101.x, -_4101.y), gradient2d(float2(_4098.x, -_4098.y), float2(_4095.x, -_4095.y)));
            }
            else
            {
                _4205 = float4(0.0);
            }
            float4 _4222;
            if (_2657)
            {
                uint _2817 = _1311._m9.y;
                uint _2821 = _1311._m9.w;
                _4222 = _151[_2817].sample(_160[_2821], float2(_4101.z, -_4101.y), level(_4204));
            }
            else
            {
                _4222 = float4(0.0);
            }
            float4 _4218;
            if (_2682)
            {
                uint _2837 = _1311._m9.y;
                uint _2841 = _1311._m9.w;
                _4218 = _151[_2837].sample(_160[_2841], float2(_4101.x, -_4101.z), level(_4204));
            }
            else
            {
                _4218 = float4(0.0);
            }
            float4 _4214;
            if (_2707)
            {
                uint _2857 = _1311._m9.y;
                uint _2861 = _1311._m9.w;
                _4214 = _151[_2857].sample(_160[_2861], float2(_4101.x, -_4101.y), level(_4204));
            }
            else
            {
                _4214 = float4(0.0);
            }
            float3 _2907 = (_4213.xyz * 2.0) - float3(1.0);
            float3 _2922 = (_4222.xyz * 2.0) - float3(1.0);
            float3 _2937 = (_4209.xyz * 2.0) - float3(1.0);
            float3 _2952 = (_4218.xyz * 2.0) - float3(1.0);
            float2 _2567 = (_2937.xy / float2(fast::max(_2937.z, 0.001000000047497451305389404296875))) - (_2952.xy / float2(fast::max(_2952.z, 0.001000000047497451305389404296875)));
            float3 _2967 = (_4205.xyz * 2.0) - float3(1.0);
            float3 _2982 = (_4214.xyz * 2.0) - float3(1.0);
            _4223 = fast::normalize(_4203 + ((_4080 * (((float3(0.0, ((_2907.xy / float2(fast::max(_2907.z, 0.001000000047497451305389404296875))) - (_2922.xy / float2(fast::max(_2922.z, 0.001000000047497451305389404296875)))).yx) * _4084.x) + (float3(_2567.x, 0.0, _2567.y) * _4084.y)) + (float3((_2967.xy / float2(fast::max(_2967.z, 0.001000000047497451305389404296875))) - (_2982.xy / float2(fast::max(_2982.z, 0.001000000047497451305389404296875))), 0.0) * _4084.z))) * _4088));
        }
        else
        {
            _4223 = _4203;
        }
        float3 _4224;
        if (gl_FrontFacing)
        {
            _4224 = _4223;
        }
        else
        {
            _4224 = -_4223;
        }
        float4 _4225;
        do
        {
            if (_1311._m6.x == 4294967295u)
            {
                _4225 = float4(1.0);
                break;
            }
            uint _3001 = _1311._m6.x;
            uint _3005 = _1311._m8.x;
            _4225 = _151[_3001].sample(_160[_3005], in.m_169);
            break;
        } while(false);
        bool _1415 = _1319._m19 != 0u;
        float3 _4228;
        if (_1415)
        {
            uint _3081 = (in.m_500.x * 747796405u) + 2891336453u;
            uint _3089 = ((_3081 >> ((_3081 >> 28u) + 4u)) ^ _3081) * 277803737u;
            uint _3093 = (_3089 >> 22u) ^ _3089;
            uint _4226;
            if (_1319._m19 == 1u)
            {
                uint _3100 = ((_3093 + in.m_500.y) * 747796405u) + 2891336453u;
                uint _3108 = ((_3100 >> ((_3100 >> 28u) + 4u)) ^ _3100) * 277803737u;
                _4226 = (_3108 >> 22u) ^ _3108;
            }
            else
            {
                _4226 = _3093;
            }
            float3 _3050 = dfdx(in.m_543);
            float3 _3052 = dfdy(in.m_543);
            float3 _3053 = cross(_3050, _3052);
            float _4227;
            if (dot(_3053, _3053) > 0.0)
            {
                _4227 = abs(dot(fast::normalize(_3053), fast::normalize(_1319._m14.xyz)));
            }
            else
            {
                _4227 = 0.0;
            }
            _4228 = (float3(0.20000000298023223876953125) + ((float3(uint3(_4226, _4226 >> 8u, _4226 >> 16u) & uint3(255u)) * 0.800000011920928955078125) * float3(0.0039215688593685626983642578125))) * (0.300000011920928955078125 + (0.699999988079071044921875 * _4227));
        }
        else
        {
            _4228 = float3(0.0);
        }
        float _4277;
        if (_1319._m11 != 0u)
        {
            float _1440 = fwidth(_4238.w);
            float _1444 = fast::clamp(((_4238.w - _1311._m3.w) / fast::max(_1440, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
            if (_1444 <= 0.0)
            {
                discard_fragment();
            }
            _4277 = _1444;
        }
        else
        {
            if (_4238.w < _1311._m3.w)
            {
                discard_fragment();
            }
            _4277 = 1.0;
        }
        if (_1415)
        {
            out.m_1464 = float4(_4228, _4277);
            break;
        }
        float _1478 = fast::clamp(_1311._m4.x * _4129.z, 0.0, 1.0);
        float _1486 = fast::clamp(_1311._m4.y * _4129.y, 0.04500000178813934326171875, 1.0);
        float _1490 = _1486 * _1486;
        float3 _1497 = fast::normalize(_1319._m1.xyz - in.m_543);
        float3 _1506 = (_4238.xyz * _1319._m0.xyz) * (1.0 + (_1311._m4.w * (_4130.x - 1.0)));
        float3 _4272;
        if (_1319._m2.w != 0.0)
        {
            float _4253;
            do
            {
                if (_1319._m6 == 4294967295u)
                {
                    _4253 = 1.0;
                    break;
                }
                if (distance(in.m_543, _1319._m1.xyz) > _1319._m9)
                {
                    _4253 = 1.0;
                    break;
                }
                float4 _3154 = _1319._m7 * float4(in.m_543 + ((_2413 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1319._m8 * 1.5)), 1.0);
                float3 _3160 = _3154.xyz / float3(_3154.w);
                float2 _3165 = (_3160.xy * 0.5) + float2(0.5);
                bool _3168 = any(_3165 < float2(0.0));
                bool _3175;
                if (!_3168)
                {
                    _3175 = any(_3165 > float2(1.0));
                }
                else
                {
                    _3175 = _3168;
                }
                bool _3182;
                if (!_3175)
                {
                    _3182 = _3160.z > 1.0;
                }
                else
                {
                    _3182 = _3175;
                }
                if (_3182)
                {
                    _4253 = 1.0;
                    break;
                }
                float2 _3198 = float2(1.0) / float2(int2(_151[_1319._m6].get_width(), _151[_1319._m6].get_height()));
                int _4248;
                float _4249;
                _4249 = 0.0;
                _4248 = -1;
                float _4252;
                for (; _4248 <= 1; _4249 = _4252, _4248++)
                {
                    _4252 = _4249;
                    for (int _4250 = -1; _4250 <= 1; )
                    {
                        _4252 += float(_3160.z <= _151[_1319._m6].sample(_160[_1319._m10], (_3165 + (float2(float(_4250), float(_4248)) * _3198))).x);
                        _4250++;
                        continue;
                    }
                }
                _4253 = _4249 * 0.111111111938953399658203125;
                break;
            } while(false);
            float3 _4259;
            do
            {
                float _3269 = dot(_4224, _1319._m2.xyz);
                if (_3269 <= 0.0)
                {
                    _4259 = float3(0.0);
                    break;
                }
                float _3277 = fast::max(dot(_4224, _1497), 9.9999997473787516355514526367188e-05);
                float3 _3281 = fast::normalize(_1319._m2.xyz + _1497);
                float3 _3285 = mix(float3(0.039999999105930328369140625), _4238.xyz, float3(_1478));
                float3 _3334 = _3285 + ((float3(1.0) - _3285) * powr(1.0 - fast::max(dot(_1497, _3281), 0.0), 5.0));
                float _3295 = fast::max(dot(_4224, _3281), 0.0);
                float _3341 = _1490 * _1490;
                float _3348 = ((_3295 * _3295) * (_3341 - 1.0)) + 1.0;
                float _3368 = 1.0 - _3341;
                _4259 = ((((((float3(1.0) - _3334) * (1.0 - _1478)) * _4238.xyz) * float3(0.3183098733425140380859375)) + (_3334 * ((_3341 / ((3.1415927410125732421875 * _3348) * _3348)) * (0.5 / ((_3269 * sqrt(((_3277 * _3277) * _3368) + _3341)) + (_3277 * sqrt(((_3269 * _3269) * _3368) + _3341))))))) * (_1319._m3.xyz * _4253)) * _3269;
                break;
            } while(false);
            _4272 = _1506 + _4259;
        }
        else
        {
            _4272 = _1506;
        }
        uint2 _4269;
        if (_1319._m5 > 0u)
        {
            uint2 _1570 = min(uint2(gl_FragCoord.xy / _1319._m15), uint2(15u, 8u));
            float _1579 = dot(_1319._m14.xyz, in.m_543) + _1319._m14.w;
            float _4266;
            if (_1319._m18 != 0u)
            {
                _4266 = log(fast::max(_1579, 9.9999999747524270787835121154785e-07));
            }
            else
            {
                _4266 = _1579;
            }
            _4269 = _1302._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_4266 * _1319._m16) - _1319._m17), 0.0, 23.0)) * 9u) + _1570.y) * 16u) + _1570.x];
        }
        else
        {
            _4269 = uint2(0u);
        }
        float3 _4270;
        _4270 = _4272;
        float3 _1720;
        for (uint _4267 = 0u; _4267 < _4269.y; _4270 = _1720, _4267++)
        {
            uint _1648 = _4269.x + _4267;
            _1652 _1664;
            _1664._m0 = _1302._m3->_m0._m4->_m0[_1302._m3->_m0._m13->_m0[_1648]]._m0;
            _1664._m1 = _1302._m3->_m0._m4->_m0[_1302._m3->_m0._m13->_m0[_1648]]._m1;
            float3 _1670 = _1664._m0.xyz - in.m_543;
            float _1675 = fast::max(dot(_1670, _1670), 9.9999997473787516355514526367188e-05);
            float _1683 = _1675 / (_1664._m0.w * _1664._m0.w);
            float _1689 = fast::clamp(1.0 - (_1683 * _1683), 0.0, 1.0);
            float3 _1703 = _1670 * rsqrt(_1675);
            float3 _4290;
            do
            {
                float _3410 = dot(_4224, _1703);
                if (_3410 <= 0.0)
                {
                    _4290 = float3(0.0);
                    break;
                }
                float _3418 = fast::max(dot(_4224, _1497), 9.9999997473787516355514526367188e-05);
                float3 _3422 = fast::normalize(_1703 + _1497);
                float3 _3426 = mix(float3(0.039999999105930328369140625), _4238.xyz, float3(_1478));
                float3 _3475 = _3426 + ((float3(1.0) - _3426) * powr(1.0 - fast::max(dot(_1497, _3422), 0.0), 5.0));
                float _3436 = fast::max(dot(_4224, _3422), 0.0);
                float _3482 = _1490 * _1490;
                float _3489 = ((_3436 * _3436) * (_3482 - 1.0)) + 1.0;
                float _3509 = 1.0 - _3482;
                _4290 = ((((((float3(1.0) - _3475) * (1.0 - _1478)) * _4238.xyz) * float3(0.3183098733425140380859375)) + (_3475 * ((_3482 / ((3.1415927410125732421875 * _3489) * _3489)) * (0.5 / ((_3410 * sqrt(((_3418 * _3418) * _3509) + _3482)) + (_3418 * sqrt(((_3410 * _3410) * _3509) + _3482))))))) * (_1664._m1.xyz * ((_1689 * _1689) / _1675))) * _3410;
                break;
            } while(false);
            _1720 = _4270 + _4290;
        }
        out.m_1464 = float4(_4270 + (_1311._m3.xyz * _4225.xyz), _4277);
        break;
    } while(false);
    return out;
}

