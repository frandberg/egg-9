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
    uint _m11;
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
    uint _m11;
};

struct _501
{
    _500 _m0;
};

struct _656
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
    float4 m_743 [[color(0)]];
};

struct main0_in
{
    float3 m_574 [[user(locn0)]];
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
    _523._m11 = _503._m3->_m0._m11;
    float4 _1500;
    do
    {
        if (_514._m5.x == 4294967295u)
        {
            _1500 = float4(1.0);
            break;
        }
        uint _779 = _514._m5.x;
        uint _783 = _514._m7.x;
        _1500 = _79[_779].sample(_88[_783], in.m_98);
        break;
    } while(false);
    float4 _1501;
    do
    {
        if (_514._m5.y == 4294967295u)
        {
            _1501 = float4(1.0);
            break;
        }
        uint _802 = _514._m5.y;
        uint _806 = _514._m7.y;
        _1501 = _79[_802].sample(_88[_806], in.m_98);
        break;
    } while(false);
    float _553 = fast::clamp(_514._m4.x * _1501.z, 0.0, 1.0);
    float _561 = fast::clamp(_514._m4.y * _1501.y, 0.04500000178813934326171875, 1.0);
    float _565 = _561 * _561;
    float3 _825 = fast::normalize(in.m_404);
    float3 _1504;
    if (_514._m5.z != 4294967295u)
    {
        float3 _839 = fast::normalize(in.m_415.xyz - (_825 * dot(_825, in.m_415.xyz)));
        float4 _1502;
        do
        {
            if (_514._m5.z == 4294967295u)
            {
                _1502 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _899 = _514._m5.z;
            uint _903 = _514._m7.z;
            _1502 = _79[_899].sample(_88[_903], in.m_98);
            break;
        } while(false);
        float3 _854 = (_1502.xyz * 2.0) - float3(1.0);
        float2 _859 = _854.xy * _514._m4.z;
        _1504 = fast::normalize(((_839 * _859.x) + ((cross(_825, _839) * in.m_415.w) * _859.y)) + (_825 * _854.z));
    }
    else
    {
        _1504 = _825;
    }
    float3 _1505;
    if (gl_FrontFacing)
    {
        _1505 = _1504;
    }
    else
    {
        _1505 = -_1504;
    }
    float3 _577 = fast::normalize(_523._m1.xyz - in.m_574);
    float4 _1506;
    do
    {
        if (_514._m5.w == 4294967295u)
        {
            _1506 = float4(1.0);
            break;
        }
        uint _922 = _514._m5.w;
        uint _926 = _514._m7.w;
        _1506 = _79[_922].sample(_88[_926], in.m_98);
        break;
    } while(false);
    float3 _595 = (_514._m2 * _1500).xyz;
    float3 _601 = (_595 * _523._m0.xyz) * (1.0 + (_514._m4.w * (_1506.x - 1.0)));
    float3 _1524;
    if (_523._m2.w != 0.0)
    {
        float _1512;
        do
        {
            if (_523._m6 == 4294967295u)
            {
                _1512 = 1.0;
                break;
            }
            if (distance(in.m_574, _523._m1.xyz) > _523._m9)
            {
                _1512 = 1.0;
                break;
            }
            float4 _975 = _523._m7 * float4(in.m_574 + ((_825 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_523._m8 * 1.5)), 1.0);
            float3 _981 = _975.xyz / float3(_975.w);
            float2 _986 = (_981.xy * 0.5) + float2(0.5);
            bool _989 = any(_986 < float2(0.0));
            bool _996;
            if (!_989)
            {
                _996 = any(_986 > float2(1.0));
            }
            else
            {
                _996 = _989;
            }
            bool _1003;
            if (!_996)
            {
                _1003 = _981.z > 1.0;
            }
            else
            {
                _1003 = _996;
            }
            if (_1003)
            {
                _1512 = 1.0;
                break;
            }
            float2 _1019 = float2(1.0) / float2(int2(_79[_523._m6].get_width(), _79[_523._m6].get_height()));
            int _1507;
            float _1508;
            _1508 = 0.0;
            _1507 = -1;
            float _1511;
            for (; _1507 <= 1; _1508 = _1511, _1507++)
            {
                _1511 = _1508;
                for (int _1509 = -1; _1509 <= 1; )
                {
                    _1511 += float(_981.z <= _79[_523._m6].sample(_88[_523._m10], (_986 + (float2(float(_1509), float(_1507)) * _1019))).x);
                    _1509++;
                    continue;
                }
            }
            _1512 = _1508 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _1513;
        do
        {
            float _1090 = dot(_1505, _523._m2.xyz);
            if (_1090 <= 0.0)
            {
                _1513 = float3(0.0);
                break;
            }
            float _1098 = fast::max(dot(_1505, _577), 9.9999997473787516355514526367188e-05);
            float3 _1102 = fast::normalize(_523._m2.xyz + _577);
            float3 _1106 = mix(float3(0.039999999105930328369140625), _595, float3(_553));
            float3 _1155 = _1106 + ((float3(1.0) - _1106) * powr(1.0 - fast::max(dot(_577, _1102), 0.0), 5.0));
            float _1116 = fast::max(dot(_1505, _1102), 0.0);
            float _1162 = _565 * _565;
            float _1169 = ((_1116 * _1116) * (_1162 - 1.0)) + 1.0;
            float _1189 = 1.0 - _1162;
            _1513 = ((((((float3(1.0) - _1155) * (1.0 - _553)) * _595) * float3(0.3183098733425140380859375)) + (_1155 * ((_1162 / ((3.1415927410125732421875 * _1169) * _1169)) * (0.5 / ((_1090 * sqrt(((_1098 * _1098) * _1189) + _1162)) + (_1098 * sqrt(((_1090 * _1090) * _1189) + _1162))))))) * (_523._m3.xyz * _1512)) * _1090;
            break;
        } while(false);
        _1524 = _601 + _1513;
    }
    else
    {
        _1524 = _601;
    }
    float3 _1523;
    _1523 = _1524;
    float3 _724;
    for (uint _1520 = 0u; _1520 < _523._m5; _1523 = _724, _1520++)
    {
        _656 _668;
        _668._m0 = _503._m3->_m0._m4->_m0[_1520]._m0;
        _668._m1 = _503._m3->_m0._m4->_m0[_1520]._m1;
        float3 _674 = _668._m0.xyz - in.m_574;
        float _679 = fast::max(dot(_674, _674), 9.9999997473787516355514526367188e-05);
        float _687 = _679 / (_668._m0.w * _668._m0.w);
        float _693 = fast::clamp(1.0 - (_687 * _687), 0.0, 1.0);
        float3 _707 = _674 * rsqrt(_679);
        float3 _1525;
        do
        {
            float _1231 = dot(_1505, _707);
            if (_1231 <= 0.0)
            {
                _1525 = float3(0.0);
                break;
            }
            float _1239 = fast::max(dot(_1505, _577), 9.9999997473787516355514526367188e-05);
            float3 _1243 = fast::normalize(_707 + _577);
            float3 _1247 = mix(float3(0.039999999105930328369140625), _595, float3(_553));
            float3 _1296 = _1247 + ((float3(1.0) - _1247) * powr(1.0 - fast::max(dot(_577, _1243), 0.0), 5.0));
            float _1257 = fast::max(dot(_1505, _1243), 0.0);
            float _1303 = _565 * _565;
            float _1310 = ((_1257 * _1257) * (_1303 - 1.0)) + 1.0;
            float _1330 = 1.0 - _1303;
            _1525 = ((((((float3(1.0) - _1296) * (1.0 - _553)) * _595) * float3(0.3183098733425140380859375)) + (_1296 * ((_1303 / ((3.1415927410125732421875 * _1310) * _1310)) * (0.5 / ((_1231 * sqrt(((_1239 * _1239) * _1330) + _1303)) + (_1239 * sqrt(((_1231 * _1231) * _1330) + _1303))))))) * (_668._m1.xyz * ((_693 * _693) / _679))) * _1231;
            break;
        } while(false);
        _724 = _1523 + _1525;
    }
    float4 _1521;
    do
    {
        if (_514._m6.x == 4294967295u)
        {
            _1521 = float4(1.0);
            break;
        }
        uint _1362 = _514._m6.x;
        uint _1366 = _514._m8.x;
        _1521 = _79[_1362].sample(_88[_1366], in.m_98);
        break;
    } while(false);
    out.m_743 = float4(_1523 + (_514._m3.xyz * _1521.xyz), 1.0);
    return out;
}

