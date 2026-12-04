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

struct _51;
struct _495;
struct _499;
struct _501;
struct _497;
struct _500;
struct _49;

struct _48
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _51* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
};

struct _49
{
    float4 _m0;
    float4 _m1;
};

struct _51
{
    _49 _m0[1];
};

struct _62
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
};

struct _492
{
    float4x4 _m0;
    device _495* _m1;
    device _499* _m2;
    device _501* _m3;
};

struct _493
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _495
{
    _493 _m0[1];
};

struct _497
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
};

struct _499
{
    _497 _m0[1];
};

struct _500
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _51* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
};

struct _501
{
    _500 _m0;
};

struct _663
{
    float4 _m0;
    float4 _m1;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_79 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_88 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_750 [[color(0)]];
};

struct main0_in
{
    float3 m_581 [[user(locn0)]];
    float3 m_404 [[user(locn1)]];
    float4 m_415 [[user(locn2)]];
    float2 m_98 [[user(locn3)]];
    uint m_509 [[user(locn4)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _492& _503 [[buffer(2)]], bool gl_FrontFacing [[front_facing]])
{
    spvDescriptorArray<texture2d<float>> _79 {spvDescriptorSet0.m_79};
    spvDescriptorArray<sampler> _88 {spvDescriptorSet1.m_88};

    main0_out out = {};
    _62 _514;
    _514._m0 = _503._m2->_m0[in.m_509]._m0;
    _514._m1[0] = _503._m2->_m0[in.m_509]._m1[0];
    _514._m1[1] = _503._m2->_m0[in.m_509]._m1[1];
    _514._m1[2] = _503._m2->_m0[in.m_509]._m1[2];
    _514._m2 = _503._m2->_m0[in.m_509]._m2;
    _514._m3 = _503._m2->_m0[in.m_509]._m3;
    _514._m4 = _503._m2->_m0[in.m_509]._m4;
    _514._m5 = _503._m2->_m0[in.m_509]._m5;
    _514._m6 = _503._m2->_m0[in.m_509]._m6;
    _514._m7 = _503._m2->_m0[in.m_509]._m7;
    _514._m8 = _503._m2->_m0[in.m_509]._m8;
    _48 _523;
    _523._m0 = _503._m3->_m0._m0;
    _523._m1 = _503._m3->_m0._m1;
    _523._m2 = _503._m3->_m0._m2;
    _523._m3 = _503._m3->_m0._m3;
    _523._m5 = _503._m3->_m0._m5;
    _523._m6 = _503._m3->_m0._m6;
    _523._m7 = _503._m3->_m0._m7;
    _523._m8 = _503._m3->_m0._m8;
    _523._m9 = _503._m3->_m0._m9;
    _523._m10 = _503._m3->_m0._m10;
    float4 _1505;
    do
    {
        if (_514._m5.x == 4294967295u)
        {
            _1505 = float4(1.0);
            break;
        }
        uint _785 = _514._m5.x;
        uint _789 = _514._m7.x;
        _1505 = _79[_785].sample(_88[_789], in.m_98);
        break;
    } while(false);
    float4 _536 = _514._m2 * _1505;
    if (_536.w < _514._m3.w)
    {
        discard_fragment();
    }
    float4 _1506;
    do
    {
        if (_514._m5.y == 4294967295u)
        {
            _1506 = float4(1.0);
            break;
        }
        uint _808 = _514._m5.y;
        uint _812 = _514._m7.y;
        _1506 = _79[_808].sample(_88[_812], in.m_98);
        break;
    } while(false);
    float _560 = fast::clamp(_514._m4.x * _1506.z, 0.0, 1.0);
    float _568 = fast::clamp(_514._m4.y * _1506.y, 0.04500000178813934326171875, 1.0);
    float _572 = _568 * _568;
    float3 _831 = fast::normalize(in.m_404);
    float3 _1509;
    if (_514._m5.z != 4294967295u)
    {
        float3 _845 = fast::normalize(in.m_415.xyz - (_831 * dot(_831, in.m_415.xyz)));
        float4 _1507;
        do
        {
            if (_514._m5.z == 4294967295u)
            {
                _1507 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _905 = _514._m5.z;
            uint _909 = _514._m7.z;
            _1507 = _79[_905].sample(_88[_909], in.m_98);
            break;
        } while(false);
        float3 _860 = (_1507.xyz * 2.0) - float3(1.0);
        float2 _865 = _860.xy * _514._m4.z;
        _1509 = fast::normalize(((_845 * _865.x) + ((cross(_831, _845) * in.m_415.w) * _865.y)) + (_831 * _860.z));
    }
    else
    {
        _1509 = _831;
    }
    float3 _1510;
    if (gl_FrontFacing)
    {
        _1510 = _1509;
    }
    else
    {
        _1510 = -_1509;
    }
    float3 _584 = fast::normalize(_523._m1.xyz - in.m_581);
    float4 _1511;
    do
    {
        if (_514._m5.w == 4294967295u)
        {
            _1511 = float4(1.0);
            break;
        }
        uint _928 = _514._m5.w;
        uint _932 = _514._m7.w;
        _1511 = _79[_928].sample(_88[_932], in.m_98);
        break;
    } while(false);
    float3 _602 = _536.xyz;
    float3 _608 = (_602 * _523._m0.xyz) * (1.0 + (_514._m4.w * (_1511.x - 1.0)));
    float3 _1529;
    if (_523._m2.w != 0.0)
    {
        float _1517;
        do
        {
            if (_523._m6 == 4294967295u)
            {
                _1517 = 1.0;
                break;
            }
            if (distance(in.m_581, _523._m1.xyz) > _523._m9)
            {
                _1517 = 1.0;
                break;
            }
            float4 _981 = _523._m7 * float4(in.m_581 + ((_831 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_523._m8 * 1.5)), 1.0);
            float3 _987 = _981.xyz / float3(_981.w);
            float2 _992 = (_987.xy * 0.5) + float2(0.5);
            bool _995 = any(_992 < float2(0.0));
            bool _1002;
            if (!_995)
            {
                _1002 = any(_992 > float2(1.0));
            }
            else
            {
                _1002 = _995;
            }
            bool _1009;
            if (!_1002)
            {
                _1009 = _987.z > 1.0;
            }
            else
            {
                _1009 = _1002;
            }
            if (_1009)
            {
                _1517 = 1.0;
                break;
            }
            float2 _1025 = float2(1.0) / float2(int2(_79[_523._m6].get_width(), _79[_523._m6].get_height()));
            int _1512;
            float _1513;
            _1513 = 0.0;
            _1512 = -1;
            float _1516;
            for (; _1512 <= 1; _1513 = _1516, _1512++)
            {
                _1516 = _1513;
                for (int _1514 = -1; _1514 <= 1; )
                {
                    _1516 += float(_987.z <= _79[_523._m6].sample(_88[_523._m10], (_992 + (float2(float(_1514), float(_1512)) * _1025))).x);
                    _1514++;
                    continue;
                }
            }
            _1517 = _1513 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _1518;
        do
        {
            float _1096 = dot(_1510, _523._m2.xyz);
            if (_1096 <= 0.0)
            {
                _1518 = float3(0.0);
                break;
            }
            float _1104 = fast::max(dot(_1510, _584), 9.9999997473787516355514526367188e-05);
            float3 _1108 = fast::normalize(_523._m2.xyz + _584);
            float3 _1112 = mix(float3(0.039999999105930328369140625), _602, float3(_560));
            float3 _1161 = _1112 + ((float3(1.0) - _1112) * powr(1.0 - fast::max(dot(_584, _1108), 0.0), 5.0));
            float _1122 = fast::max(dot(_1510, _1108), 0.0);
            float _1168 = _572 * _572;
            float _1175 = ((_1122 * _1122) * (_1168 - 1.0)) + 1.0;
            float _1195 = 1.0 - _1168;
            _1518 = ((((((float3(1.0) - _1161) * (1.0 - _560)) * _602) * float3(0.3183098733425140380859375)) + (_1161 * ((_1168 / ((3.1415927410125732421875 * _1175) * _1175)) * (0.5 / ((_1096 * sqrt(((_1104 * _1104) * _1195) + _1168)) + (_1104 * sqrt(((_1096 * _1096) * _1195) + _1168))))))) * (_523._m3.xyz * _1517)) * _1096;
            break;
        } while(false);
        _1529 = _608 + _1518;
    }
    else
    {
        _1529 = _608;
    }
    float3 _1528;
    _1528 = _1529;
    float3 _731;
    for (uint _1525 = 0u; _1525 < _523._m5; _1528 = _731, _1525++)
    {
        _663 _675;
        _675._m0 = _503._m3->_m0._m4->_m0[_1525]._m0;
        _675._m1 = _503._m3->_m0._m4->_m0[_1525]._m1;
        float3 _681 = _675._m0.xyz - in.m_581;
        float _686 = fast::max(dot(_681, _681), 9.9999997473787516355514526367188e-05);
        float _694 = _686 / (_675._m0.w * _675._m0.w);
        float _700 = fast::clamp(1.0 - (_694 * _694), 0.0, 1.0);
        float3 _714 = _681 * rsqrt(_686);
        float3 _1530;
        do
        {
            float _1237 = dot(_1510, _714);
            if (_1237 <= 0.0)
            {
                _1530 = float3(0.0);
                break;
            }
            float _1245 = fast::max(dot(_1510, _584), 9.9999997473787516355514526367188e-05);
            float3 _1249 = fast::normalize(_714 + _584);
            float3 _1253 = mix(float3(0.039999999105930328369140625), _602, float3(_560));
            float3 _1302 = _1253 + ((float3(1.0) - _1253) * powr(1.0 - fast::max(dot(_584, _1249), 0.0), 5.0));
            float _1263 = fast::max(dot(_1510, _1249), 0.0);
            float _1309 = _572 * _572;
            float _1316 = ((_1263 * _1263) * (_1309 - 1.0)) + 1.0;
            float _1336 = 1.0 - _1309;
            _1530 = ((((((float3(1.0) - _1302) * (1.0 - _560)) * _602) * float3(0.3183098733425140380859375)) + (_1302 * ((_1309 / ((3.1415927410125732421875 * _1316) * _1316)) * (0.5 / ((_1237 * sqrt(((_1245 * _1245) * _1336) + _1309)) + (_1245 * sqrt(((_1237 * _1237) * _1336) + _1309))))))) * (_675._m1.xyz * ((_700 * _700) / _686))) * _1237;
            break;
        } while(false);
        _731 = _1528 + _1530;
    }
    float4 _1526;
    do
    {
        if (_514._m6.x == 4294967295u)
        {
            _1526 = float4(1.0);
            break;
        }
        uint _1368 = _514._m6.x;
        uint _1372 = _514._m8.x;
        _1526 = _79[_1368].sample(_88[_1372], in.m_98);
        break;
    } while(false);
    out.m_750 = float4(_1528 + (_514._m3.xyz * _1526.xyz), 1.0);
    return out;
}

