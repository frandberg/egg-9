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

constant float3x3 _4027 = {};
constant float3 _4031 = {};
constant float _4035 = {};
constant float4 _4243 = {};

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
        float3x3 _4025;
        float3 _4029;
        float _4033;
        float _4037;
        float3 _4040;
        float3 _4043;
        float3 _4046;
        if (_1312)
        {
            float3 _1735 = dfdx(in.m_1083);
            float3 _1737 = dfdy(in.m_1083);
            float _1750 = fast::max(length(_1735), length(_1737));
            float2 _1752 = dfdx(in.m_169);
            float2 _1754 = dfdy(in.m_169);
            bool _1757 = _1294._m5.x != 4294967295u;
            uint _4018;
            if (_1757)
            {
                _4018 = _1294._m5.x;
            }
            else
            {
                _4018 = _1294._m5.z;
            }
            uint _4019;
            if (_1757)
            {
                _4019 = _1294._m7.x;
            }
            else
            {
                _4019 = _1294._m7.z;
            }
            float _4022;
            if (_4018 != 4294967295u)
            {
                uint _1782 = _4018;
                uint _1786 = _4019;
                float2 _1792 = float2(int2(_151[_1782].get_width(), _151[_1782].get_height()));
                _4022 = fast::max(_1750 / fast::max(fast::max(length(_1752 * _1792), length(_1754 * _1792)), 9.9999999392252902907785028219223e-09), _1750) * _1294._m10.x;
            }
            else
            {
                _4022 = 0.0;
            }
            float3x3 _1840 = float3x3(fast::normalize(_1294._m0[0].xyz), fast::normalize(_1294._m0[1].xyz), fast::normalize(_1294._m0[2].xyz));
            float3 _1844 = cross(_1735, _1737);
            float3 _4020;
            if (dot(_1844, _1844) > 0.0)
            {
                _4020 = abs(fast::normalize(_1844));
            }
            else
            {
                _4020 = abs(transpose(_1840) * fast::normalize(in.m_986));
            }
            float3 _1865 = _4020 * _4020;
            float3 _1868 = _1865 * _1865;
            float3 _1883 = fast::max((_1868 / float3((_1868.x + _1868.y) + _1868.z)) - float3(0.0199999995529651641845703125), float3(0.0));
            _4046 = in.m_1083 * _1294._m10.x;
            _4043 = _1735 * _1294._m10.x;
            _4040 = _1737 * _1294._m10.x;
            _4037 = _4022;
            _4033 = _1294._m10.y;
            _4029 = _1883 / float3((_1883.x + _1883.y) + _1883.z);
            _4025 = _1840;
        }
        else
        {
            _4046 = _4031;
            _4043 = _4031;
            _4040 = _4031;
            _4037 = _4035;
            _4033 = _4035;
            _4029 = _4031;
            _4025 = _4027;
        }
        float4 _4023;
        do
        {
            if (_1294._m5.x == 4294967295u)
            {
                _4023 = float4(1.0);
                break;
            }
            uint _1908 = _1294._m5.x;
            uint _1912 = _1294._m7.x;
            _4023 = _151[_1908].sample(_160[_1912], in.m_169);
            break;
        } while(false);
        float4 _1331 = _1294._m2 * _4023;
        float4 _4183;
        if (_1305)
        {
            float _4048;
            do
            {
                if (_4037 == 0.0)
                {
                    _4048 = 32.0;
                    break;
                }
                uint _1986 = _1294._m9.x;
                uint _1990 = _1294._m9.z;
                float2 _1996 = float2(int2(_151[_1986].get_width(), _151[_1986].get_height()));
                _4048 = fast::max(log2(_4037 * fast::max(_1996.x, _1996.y)), 0.0);
                break;
            } while(false);
            bool _2023 = _4029.x > 0.0;
            float4 _4057;
            if (_2023)
            {
                uint _2026 = _1294._m9.x;
                uint _2030 = _1294._m9.z;
                _4057 = _151[_2026].sample(_160[_2030], float2(_4046.z, -_4046.y), gradient2d(float2(_4043.z, -_4043.y), float2(_4040.z, -_4040.y)));
            }
            else
            {
                _4057 = float4(0.0);
            }
            bool _2048 = _4029.y > 0.0;
            float4 _4053;
            if (_2048)
            {
                uint _2051 = _1294._m9.x;
                uint _2055 = _1294._m9.z;
                _4053 = _151[_2051].sample(_160[_2055], float2(_4046.x, -_4046.z), gradient2d(float2(_4043.x, -_4043.z), float2(_4040.x, -_4040.z)));
            }
            else
            {
                _4053 = float4(0.0);
            }
            bool _2073 = _4029.z > 0.0;
            float4 _4049;
            if (_2073)
            {
                uint _2076 = _1294._m9.x;
                uint _2080 = _1294._m9.z;
                _4049 = _151[_2076].sample(_160[_2080], float2(_4046.x, -_4046.y), gradient2d(float2(_4043.x, -_4043.y), float2(_4040.x, -_4040.y)));
            }
            else
            {
                _4049 = float4(0.0);
            }
            float4 _4066;
            if (_2023)
            {
                uint _2202 = _1294._m9.x;
                uint _2206 = _1294._m9.z;
                _4066 = _151[_2202].sample(_160[_2206], float2(_4046.z, -_4046.y), level(_4048));
            }
            else
            {
                _4066 = float4(0.0);
            }
            float4 _4062;
            if (_2048)
            {
                uint _2222 = _1294._m9.x;
                uint _2226 = _1294._m9.z;
                _4062 = _151[_2222].sample(_160[_2226], float2(_4046.x, -_4046.z), level(_4048));
            }
            else
            {
                _4062 = float4(0.0);
            }
            float4 _4058;
            if (_2073)
            {
                uint _2242 = _1294._m9.x;
                uint _2246 = _1294._m9.z;
                _4058 = _151[_2242].sample(_160[_2246], float2(_4046.x, -_4046.y), level(_4048));
            }
            else
            {
                _4058 = float4(0.0);
            }
            float3 _1344 = _1331.xyz * mix(float3(1.0), (((_4057 * _4029.x) + (_4053 * _4029.y)) + (_4049 * _4029.z)).xyz / fast::max((((_4066 * _4029.x) + (_4062 * _4029.y)) + (_4058 * _4029.z)).xyz, float3(9.9999997473787516355514526367188e-05)), float3(_4033));
            float4 _3926;
            _3926.x = _1344.x;
            _3926.y = _1344.y;
            _3926.z = _1344.z;
            _4183 = _3926;
        }
        else
        {
            _4183 = _1331;
        }
        float4 _4074;
        do
        {
            if (_1294._m5.y == 4294967295u)
            {
                _4074 = float4(1.0);
                break;
            }
            uint _2315 = _1294._m5.y;
            uint _2319 = _1294._m7.y;
            _4074 = _151[_2315].sample(_160[_2319], in.m_169);
            break;
        } while(false);
        float4 _4075;
        do
        {
            if (_1294._m5.w == 4294967295u)
            {
                _4075 = float4(1.0);
                break;
            }
            uint _2338 = _1294._m5.w;
            uint _2342 = _1294._m7.w;
            _4075 = _151[_2338].sample(_160[_2342], in.m_169);
            break;
        } while(false);
        float3 _2363 = fast::normalize(in.m_986);
        float3 _4148;
        if (_1294._m5.z != 4294967295u)
        {
            float3 _2377 = fast::normalize(in.m_996.xyz - (_2363 * dot(_2363, in.m_996.xyz)));
            float4 _4146;
            do
            {
                if (_1294._m5.z == 4294967295u)
                {
                    _4146 = float4(0.5, 0.5, 1.0, 1.0);
                    break;
                }
                uint _2448 = _1294._m5.z;
                uint _2452 = _1294._m7.z;
                _4146 = _151[_2448].sample(_160[_2452], in.m_169);
                break;
            } while(false);
            float3 _2392 = (_4146.xyz * 2.0) - float3(1.0);
            float2 _2397 = _2392.xy * _1294._m4.z;
            _4148 = fast::normalize(((_2377 * _2397.x) + ((cross(_2363, _2377) * in.m_996.w) * _2397.y)) + (_2363 * _2392.z));
        }
        else
        {
            _4148 = _2363;
        }
        float3 _4168;
        if (_1294._m9.y != 4294967295u)
        {
            float _4149;
            do
            {
                if (_4037 == 0.0)
                {
                    _4149 = 32.0;
                    break;
                }
                uint _2570 = _1294._m9.y;
                uint _2574 = _1294._m9.w;
                float2 _2580 = float2(int2(_151[_2570].get_width(), _151[_2570].get_height()));
                _4149 = fast::max(log2(_4037 * fast::max(_2580.x, _2580.y)), 0.0);
                break;
            } while(false);
            bool _2607 = _4029.x > 0.0;
            float4 _4158;
            if (_2607)
            {
                uint _2610 = _1294._m9.y;
                uint _2614 = _1294._m9.w;
                _4158 = _151[_2610].sample(_160[_2614], float2(_4046.z, -_4046.y), gradient2d(float2(_4043.z, -_4043.y), float2(_4040.z, -_4040.y)));
            }
            else
            {
                _4158 = float4(0.0);
            }
            bool _2632 = _4029.y > 0.0;
            float4 _4154;
            if (_2632)
            {
                uint _2635 = _1294._m9.y;
                uint _2639 = _1294._m9.w;
                _4154 = _151[_2635].sample(_160[_2639], float2(_4046.x, -_4046.z), gradient2d(float2(_4043.x, -_4043.z), float2(_4040.x, -_4040.z)));
            }
            else
            {
                _4154 = float4(0.0);
            }
            bool _2657 = _4029.z > 0.0;
            float4 _4150;
            if (_2657)
            {
                uint _2660 = _1294._m9.y;
                uint _2664 = _1294._m9.w;
                _4150 = _151[_2660].sample(_160[_2664], float2(_4046.x, -_4046.y), gradient2d(float2(_4043.x, -_4043.y), float2(_4040.x, -_4040.y)));
            }
            else
            {
                _4150 = float4(0.0);
            }
            float4 _4167;
            if (_2607)
            {
                uint _2767 = _1294._m9.y;
                uint _2771 = _1294._m9.w;
                _4167 = _151[_2767].sample(_160[_2771], float2(_4046.z, -_4046.y), level(_4149));
            }
            else
            {
                _4167 = float4(0.0);
            }
            float4 _4163;
            if (_2632)
            {
                uint _2787 = _1294._m9.y;
                uint _2791 = _1294._m9.w;
                _4163 = _151[_2787].sample(_160[_2791], float2(_4046.x, -_4046.z), level(_4149));
            }
            else
            {
                _4163 = float4(0.0);
            }
            float4 _4159;
            if (_2657)
            {
                uint _2807 = _1294._m9.y;
                uint _2811 = _1294._m9.w;
                _4159 = _151[_2807].sample(_160[_2811], float2(_4046.x, -_4046.y), level(_4149));
            }
            else
            {
                _4159 = float4(0.0);
            }
            float3 _2857 = (_4158.xyz * 2.0) - float3(1.0);
            float3 _2872 = (_4167.xyz * 2.0) - float3(1.0);
            float3 _2887 = (_4154.xyz * 2.0) - float3(1.0);
            float3 _2902 = (_4163.xyz * 2.0) - float3(1.0);
            float2 _2517 = (_2887.xy / float2(fast::max(_2887.z, 0.001000000047497451305389404296875))) - (_2902.xy / float2(fast::max(_2902.z, 0.001000000047497451305389404296875)));
            float3 _2917 = (_4150.xyz * 2.0) - float3(1.0);
            float3 _2932 = (_4159.xyz * 2.0) - float3(1.0);
            _4168 = fast::normalize(_4148 + ((_4025 * (((float3(0.0, ((_2857.xy / float2(fast::max(_2857.z, 0.001000000047497451305389404296875))) - (_2872.xy / float2(fast::max(_2872.z, 0.001000000047497451305389404296875)))).yx) * _4029.x) + (float3(_2517.x, 0.0, _2517.y) * _4029.y)) + (float3((_2917.xy / float2(fast::max(_2917.z, 0.001000000047497451305389404296875))) - (_2932.xy / float2(fast::max(_2932.z, 0.001000000047497451305389404296875))), 0.0) * _4029.z))) * _4033));
        }
        else
        {
            _4168 = _4148;
        }
        float3 _4169;
        if (gl_FrontFacing)
        {
            _4169 = _4168;
        }
        else
        {
            _4169 = -_4168;
        }
        float4 _4170;
        do
        {
            if (_1294._m6.x == 4294967295u)
            {
                _4170 = float4(1.0);
                break;
            }
            uint _2951 = _1294._m6.x;
            uint _2955 = _1294._m8.x;
            _4170 = _151[_2951].sample(_160[_2955], in.m_169);
            break;
        } while(false);
        bool _1398 = _1302._m19 != 0u;
        float3 _4173;
        if (_1398)
        {
            uint _3031 = (in.m_500.x * 747796405u) + 2891336453u;
            uint _3039 = ((_3031 >> ((_3031 >> 28u) + 4u)) ^ _3031) * 277803737u;
            uint _3043 = (_3039 >> 22u) ^ _3039;
            uint _4171;
            if (_1302._m19 == 1u)
            {
                uint _3050 = ((_3043 + in.m_500.y) * 747796405u) + 2891336453u;
                uint _3058 = ((_3050 >> ((_3050 >> 28u) + 4u)) ^ _3050) * 277803737u;
                _4171 = (_3058 >> 22u) ^ _3058;
            }
            else
            {
                _4171 = _3043;
            }
            float3 _3000 = dfdx(in.m_543);
            float3 _3002 = dfdy(in.m_543);
            float3 _3003 = cross(_3000, _3002);
            float _4172;
            if (dot(_3003, _3003) > 0.0)
            {
                _4172 = abs(dot(fast::normalize(_3003), fast::normalize(_1302._m14.xyz)));
            }
            else
            {
                _4172 = 0.0;
            }
            _4173 = (float3(0.20000000298023223876953125) + ((float3(uint3(_4171, _4171 >> 8u, _4171 >> 16u) & uint3(255u)) * 0.800000011920928955078125) * float3(0.0039215688593685626983642578125))) * (0.300000011920928955078125 + (0.699999988079071044921875 * _4172));
        }
        else
        {
            _4173 = float3(0.0);
        }
        if (_1398)
        {
            out.m_1414 = float4(_4173, 1.0);
            break;
        }
        float _1428 = fast::clamp(_1294._m4.x * _4074.z, 0.0, 1.0);
        float _1436 = fast::clamp(_1294._m4.y * _4074.y, 0.04500000178813934326171875, 1.0);
        float _1440 = _1436 * _1436;
        float3 _1447 = fast::normalize(_1302._m1.xyz - in.m_543);
        float3 _1456 = (_4183.xyz * _1302._m0.xyz) * (1.0 + (_1294._m4.w * (_4075.x - 1.0)));
        float3 _4216;
        if (_1302._m2.w != 0.0)
        {
            float _4197;
            do
            {
                if (_1302._m6 == 4294967295u)
                {
                    _4197 = 1.0;
                    break;
                }
                if (distance(in.m_543, _1302._m1.xyz) > _1302._m9)
                {
                    _4197 = 1.0;
                    break;
                }
                float4 _3104 = _1302._m7 * float4(in.m_543 + ((_2363 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_1302._m8 * 1.5)), 1.0);
                float3 _3110 = _3104.xyz / float3(_3104.w);
                float2 _3115 = (_3110.xy * 0.5) + float2(0.5);
                bool _3118 = any(_3115 < float2(0.0));
                bool _3125;
                if (!_3118)
                {
                    _3125 = any(_3115 > float2(1.0));
                }
                else
                {
                    _3125 = _3118;
                }
                bool _3132;
                if (!_3125)
                {
                    _3132 = _3110.z > 1.0;
                }
                else
                {
                    _3132 = _3125;
                }
                if (_3132)
                {
                    _4197 = 1.0;
                    break;
                }
                float2 _3148 = float2(1.0) / float2(int2(_151[_1302._m6].get_width(), _151[_1302._m6].get_height()));
                int _4192;
                float _4193;
                _4193 = 0.0;
                _4192 = -1;
                float _4196;
                for (; _4192 <= 1; _4193 = _4196, _4192++)
                {
                    _4196 = _4193;
                    for (int _4194 = -1; _4194 <= 1; )
                    {
                        _4196 += float(_3110.z <= _151[_1302._m6].sample(_160[_1302._m10], (_3115 + (float2(float(_4194), float(_4192)) * _3148))).x);
                        _4194++;
                        continue;
                    }
                }
                _4197 = _4193 * 0.111111111938953399658203125;
                break;
            } while(false);
            float3 _4203;
            do
            {
                float _3219 = dot(_4169, _1302._m2.xyz);
                if (_3219 <= 0.0)
                {
                    _4203 = float3(0.0);
                    break;
                }
                float _3227 = fast::max(dot(_4169, _1447), 9.9999997473787516355514526367188e-05);
                float3 _3231 = fast::normalize(_1302._m2.xyz + _1447);
                float3 _3235 = mix(float3(0.039999999105930328369140625), _4183.xyz, float3(_1428));
                float3 _3284 = _3235 + ((float3(1.0) - _3235) * powr(1.0 - fast::max(dot(_1447, _3231), 0.0), 5.0));
                float _3245 = fast::max(dot(_4169, _3231), 0.0);
                float _3291 = _1440 * _1440;
                float _3298 = ((_3245 * _3245) * (_3291 - 1.0)) + 1.0;
                float _3318 = 1.0 - _3291;
                _4203 = ((((((float3(1.0) - _3284) * (1.0 - _1428)) * _4183.xyz) * float3(0.3183098733425140380859375)) + (_3284 * ((_3291 / ((3.1415927410125732421875 * _3298) * _3298)) * (0.5 / ((_3219 * sqrt(((_3227 * _3227) * _3318) + _3291)) + (_3227 * sqrt(((_3219 * _3219) * _3318) + _3291))))))) * (_1302._m3.xyz * _4197)) * _3219;
                break;
            } while(false);
            _4216 = _1456 + _4203;
        }
        else
        {
            _4216 = _1456;
        }
        uint2 _4213;
        if (_1302._m5 > 0u)
        {
            uint2 _1520 = min(uint2(gl_FragCoord.xy / _1302._m15), uint2(15u, 8u));
            float _1529 = dot(_1302._m14.xyz, in.m_543) + _1302._m14.w;
            float _4210;
            if (_1302._m18 != 0u)
            {
                _4210 = log(fast::max(_1529, 9.9999999747524270787835121154785e-07));
            }
            else
            {
                _4210 = _1529;
            }
            _4213 = _1285._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_4210 * _1302._m16) - _1302._m17), 0.0, 23.0)) * 9u) + _1520.y) * 16u) + _1520.x];
        }
        else
        {
            _4213 = uint2(0u);
        }
        float3 _4214;
        _4214 = _4216;
        float3 _1670;
        for (uint _4211 = 0u; _4211 < _4213.y; _4214 = _1670, _4211++)
        {
            uint _1598 = _4213.x + _4211;
            _1602 _1614;
            _1614._m0 = _1285._m3->_m0._m4->_m0[_1285._m3->_m0._m13->_m0[_1598]]._m0;
            _1614._m1 = _1285._m3->_m0._m4->_m0[_1285._m3->_m0._m13->_m0[_1598]]._m1;
            float3 _1620 = _1614._m0.xyz - in.m_543;
            float _1625 = fast::max(dot(_1620, _1620), 9.9999997473787516355514526367188e-05);
            float _1633 = _1625 / (_1614._m0.w * _1614._m0.w);
            float _1639 = fast::clamp(1.0 - (_1633 * _1633), 0.0, 1.0);
            float3 _1653 = _1620 * rsqrt(_1625);
            float3 _4223;
            do
            {
                float _3360 = dot(_4169, _1653);
                if (_3360 <= 0.0)
                {
                    _4223 = float3(0.0);
                    break;
                }
                float _3368 = fast::max(dot(_4169, _1447), 9.9999997473787516355514526367188e-05);
                float3 _3372 = fast::normalize(_1653 + _1447);
                float3 _3376 = mix(float3(0.039999999105930328369140625), _4183.xyz, float3(_1428));
                float3 _3425 = _3376 + ((float3(1.0) - _3376) * powr(1.0 - fast::max(dot(_1447, _3372), 0.0), 5.0));
                float _3386 = fast::max(dot(_4169, _3372), 0.0);
                float _3432 = _1440 * _1440;
                float _3439 = ((_3386 * _3386) * (_3432 - 1.0)) + 1.0;
                float _3459 = 1.0 - _3432;
                _4223 = ((((((float3(1.0) - _3425) * (1.0 - _1428)) * _4183.xyz) * float3(0.3183098733425140380859375)) + (_3425 * ((_3432 / ((3.1415927410125732421875 * _3439) * _3439)) * (0.5 / ((_3360 * sqrt(((_3368 * _3368) * _3459) + _3432)) + (_3368 * sqrt(((_3360 * _3360) * _3459) + _3432))))))) * (_1614._m1.xyz * ((_1639 * _1639) / _1625))) * _3360;
                break;
            } while(false);
            _1670 = _4214 + _4223;
        }
        out.m_1414 = float4(_4214 + (_1294._m3.xyz * _4170.xyz), 1.0);
        break;
    } while(false);
    return out;
}

