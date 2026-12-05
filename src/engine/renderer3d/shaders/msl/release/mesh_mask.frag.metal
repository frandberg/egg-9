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
struct _502;
struct _506;
struct _508;
struct _504;
struct _507;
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

struct _70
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

struct _499
{
    float4x4 _m0;
    device _502* _m1;
    device _506* _m2;
    device _508* _m3;
};

struct _500
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _502
{
    _500 _m0[1];
};

struct _504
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

struct _506
{
    _504 _m0[1];
};

struct _507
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

struct _508
{
    _507 _m0;
};

struct _790
{
    float4 _m0;
    float4 _m1;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_87 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_96 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_877 [[color(0)]];
};

struct main0_in
{
    float3 m_614 [[user(locn0)]];
    float3 m_411 [[user(locn1)]];
    float4 m_422 [[user(locn2)]];
    float2 m_105 [[user(locn3)]];
    uint m_516 [[user(locn4)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _499& _510 [[buffer(2)]], bool gl_FrontFacing [[front_facing]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _87 {spvDescriptorSet0.m_87};
    spvDescriptorArray<sampler> _96 {spvDescriptorSet1.m_96};

    main0_out out = {};
    _70 _521;
    _521._m0 = _510._m2->_m0[in.m_516]._m0;
    _521._m1[0] = _510._m2->_m0[in.m_516]._m1[0];
    _521._m1[1] = _510._m2->_m0[in.m_516]._m1[1];
    _521._m1[2] = _510._m2->_m0[in.m_516]._m1[2];
    _521._m2 = _510._m2->_m0[in.m_516]._m2;
    _521._m3 = _510._m2->_m0[in.m_516]._m3;
    _521._m4 = _510._m2->_m0[in.m_516]._m4;
    _521._m5 = _510._m2->_m0[in.m_516]._m5;
    _521._m6 = _510._m2->_m0[in.m_516]._m6;
    _521._m7 = _510._m2->_m0[in.m_516]._m7;
    _521._m8 = _510._m2->_m0[in.m_516]._m8;
    _51 _530;
    _530._m0 = _510._m3->_m0._m0;
    _530._m1 = _510._m3->_m0._m1;
    _530._m2 = _510._m3->_m0._m2;
    _530._m3 = _510._m3->_m0._m3;
    _530._m5 = _510._m3->_m0._m5;
    _530._m6 = _510._m3->_m0._m6;
    _530._m7 = _510._m3->_m0._m7;
    _530._m8 = _510._m3->_m0._m8;
    _530._m9 = _510._m3->_m0._m9;
    _530._m10 = _510._m3->_m0._m10;
    _530._m11 = _510._m3->_m0._m11;
    _530._m14 = _510._m3->_m0._m14;
    _530._m15 = _510._m3->_m0._m15;
    _530._m16 = _510._m3->_m0._m16;
    _530._m17 = _510._m3->_m0._m17;
    _530._m18 = _510._m3->_m0._m18;
    float4 _1676;
    do
    {
        if (_521._m5.x == 4294967295u)
        {
            _1676 = float4(1.0);
            break;
        }
        uint _914 = _521._m5.x;
        uint _918 = _521._m7.x;
        _1676 = _87[_914].sample(_96[_918], in.m_105);
        break;
    } while(false);
    float4 _543 = _521._m2 * _1676;
    float _1714;
    if (_530._m11 != 0u)
    {
        float _555 = _543.w;
        float _560 = fwidth(_555);
        float _564 = fast::clamp(((_555 - _521._m3.w) / fast::max(_560, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
        if (_564 <= 0.0)
        {
            discard_fragment();
        }
        _1714 = _564;
    }
    else
    {
        if (_543.w < _521._m3.w)
        {
            discard_fragment();
        }
        _1714 = 1.0;
    }
    float4 _1677;
    do
    {
        if (_521._m5.y == 4294967295u)
        {
            _1677 = float4(1.0);
            break;
        }
        uint _937 = _521._m5.y;
        uint _941 = _521._m7.y;
        _1677 = _87[_937].sample(_96[_941], in.m_105);
        break;
    } while(false);
    float _593 = fast::clamp(_521._m4.x * _1677.z, 0.0, 1.0);
    float _601 = fast::clamp(_521._m4.y * _1677.y, 0.04500000178813934326171875, 1.0);
    float _605 = _601 * _601;
    float3 _960 = fast::normalize(in.m_411);
    float3 _1680;
    if (_521._m5.z != 4294967295u)
    {
        float3 _974 = fast::normalize(in.m_422.xyz - (_960 * dot(_960, in.m_422.xyz)));
        float4 _1678;
        do
        {
            if (_521._m5.z == 4294967295u)
            {
                _1678 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _1034 = _521._m5.z;
            uint _1038 = _521._m7.z;
            _1678 = _87[_1034].sample(_96[_1038], in.m_105);
            break;
        } while(false);
        float3 _989 = (_1678.xyz * 2.0) - float3(1.0);
        float2 _994 = _989.xy * _521._m4.z;
        _1680 = fast::normalize(((_974 * _994.x) + ((cross(_960, _974) * in.m_422.w) * _994.y)) + (_960 * _989.z));
    }
    else
    {
        _1680 = _960;
    }
    float3 _1681;
    if (gl_FrontFacing)
    {
        _1681 = _1680;
    }
    else
    {
        _1681 = -_1680;
    }
    float3 _617 = fast::normalize(_530._m1.xyz - in.m_614);
    float4 _1682;
    do
    {
        if (_521._m5.w == 4294967295u)
        {
            _1682 = float4(1.0);
            break;
        }
        uint _1057 = _521._m5.w;
        uint _1061 = _521._m7.w;
        _1682 = _87[_1057].sample(_96[_1061], in.m_105);
        break;
    } while(false);
    float3 _635 = _543.xyz;
    float3 _641 = (_635 * _530._m0.xyz) * (1.0 + (_521._m4.w * (_1682.x - 1.0)));
    float3 _1704;
    if (_530._m2.w != 0.0)
    {
        float _1688;
        do
        {
            if (_530._m6 == 4294967295u)
            {
                _1688 = 1.0;
                break;
            }
            if (distance(in.m_614, _530._m1.xyz) > _530._m9)
            {
                _1688 = 1.0;
                break;
            }
            float4 _1110 = _530._m7 * float4(in.m_614 + ((_960 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_530._m8 * 1.5)), 1.0);
            float3 _1116 = _1110.xyz / float3(_1110.w);
            float2 _1121 = (_1116.xy * 0.5) + float2(0.5);
            bool _1124 = any(_1121 < float2(0.0));
            bool _1131;
            if (!_1124)
            {
                _1131 = any(_1121 > float2(1.0));
            }
            else
            {
                _1131 = _1124;
            }
            bool _1138;
            if (!_1131)
            {
                _1138 = _1116.z > 1.0;
            }
            else
            {
                _1138 = _1131;
            }
            if (_1138)
            {
                _1688 = 1.0;
                break;
            }
            float2 _1154 = float2(1.0) / float2(int2(_87[_530._m6].get_width(), _87[_530._m6].get_height()));
            int _1683;
            float _1684;
            _1684 = 0.0;
            _1683 = -1;
            float _1687;
            for (; _1683 <= 1; _1684 = _1687, _1683++)
            {
                _1687 = _1684;
                for (int _1685 = -1; _1685 <= 1; )
                {
                    _1687 += float(_1116.z <= _87[_530._m6].sample(_96[_530._m10], (_1121 + (float2(float(_1685), float(_1683)) * _1154))).x);
                    _1685++;
                    continue;
                }
            }
            _1688 = _1684 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _1689;
        do
        {
            float _1225 = dot(_1681, _530._m2.xyz);
            if (_1225 <= 0.0)
            {
                _1689 = float3(0.0);
                break;
            }
            float _1233 = fast::max(dot(_1681, _617), 9.9999997473787516355514526367188e-05);
            float3 _1237 = fast::normalize(_530._m2.xyz + _617);
            float3 _1241 = mix(float3(0.039999999105930328369140625), _635, float3(_593));
            float3 _1290 = _1241 + ((float3(1.0) - _1241) * powr(1.0 - fast::max(dot(_617, _1237), 0.0), 5.0));
            float _1251 = fast::max(dot(_1681, _1237), 0.0);
            float _1297 = _605 * _605;
            float _1304 = ((_1251 * _1251) * (_1297 - 1.0)) + 1.0;
            float _1324 = 1.0 - _1297;
            _1689 = ((((((float3(1.0) - _1290) * (1.0 - _593)) * _635) * float3(0.3183098733425140380859375)) + (_1290 * ((_1297 / ((3.1415927410125732421875 * _1304) * _1304)) * (0.5 / ((_1225 * sqrt(((_1233 * _1233) * _1324) + _1297)) + (_1233 * sqrt(((_1225 * _1225) * _1324) + _1297))))))) * (_530._m3.xyz * _1688)) * _1225;
            break;
        } while(false);
        _1704 = _641 + _1689;
    }
    else
    {
        _1704 = _641;
    }
    uint2 _1699;
    if (_530._m5 > 0u)
    {
        uint2 _706 = min(uint2(gl_FragCoord.xy / _530._m15), uint2(15u, 8u));
        float _716 = dot(_530._m14.xyz, in.m_614) + _530._m14.w;
        float _1696;
        if (_530._m18 != 0u)
        {
            _1696 = log(fast::max(_716, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _1696 = _716;
        }
        _1699 = _510._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_1696 * _530._m16) - _530._m17), 0.0, 23.0)) * 9u) + _706.y) * 16u) + _706.x];
    }
    else
    {
        _1699 = uint2(0u);
    }
    float3 _1702;
    _1702 = _1704;
    float3 _858;
    for (uint _1697 = 0u; _1697 < _1699.y; _1702 = _858, _1697++)
    {
        uint _786 = _1699.x + _1697;
        _790 _802;
        _802._m0 = _510._m3->_m0._m4->_m0[_510._m3->_m0._m13->_m0[_786]]._m0;
        _802._m1 = _510._m3->_m0._m4->_m0[_510._m3->_m0._m13->_m0[_786]]._m1;
        float3 _808 = _802._m0.xyz - in.m_614;
        float _813 = fast::max(dot(_808, _808), 9.9999997473787516355514526367188e-05);
        float _821 = _813 / (_802._m0.w * _802._m0.w);
        float _827 = fast::clamp(1.0 - (_821 * _821), 0.0, 1.0);
        float3 _841 = _808 * rsqrt(_813);
        float3 _1723;
        do
        {
            float _1366 = dot(_1681, _841);
            if (_1366 <= 0.0)
            {
                _1723 = float3(0.0);
                break;
            }
            float _1374 = fast::max(dot(_1681, _617), 9.9999997473787516355514526367188e-05);
            float3 _1378 = fast::normalize(_841 + _617);
            float3 _1382 = mix(float3(0.039999999105930328369140625), _635, float3(_593));
            float3 _1431 = _1382 + ((float3(1.0) - _1382) * powr(1.0 - fast::max(dot(_617, _1378), 0.0), 5.0));
            float _1392 = fast::max(dot(_1681, _1378), 0.0);
            float _1438 = _605 * _605;
            float _1445 = ((_1392 * _1392) * (_1438 - 1.0)) + 1.0;
            float _1465 = 1.0 - _1438;
            _1723 = ((((((float3(1.0) - _1431) * (1.0 - _593)) * _635) * float3(0.3183098733425140380859375)) + (_1431 * ((_1438 / ((3.1415927410125732421875 * _1445) * _1445)) * (0.5 / ((_1366 * sqrt(((_1374 * _1374) * _1465) + _1438)) + (_1374 * sqrt(((_1366 * _1366) * _1465) + _1438))))))) * (_802._m1.xyz * ((_827 * _827) / _813))) * _1366;
            break;
        } while(false);
        _858 = _1702 + _1723;
    }
    float4 _1700;
    do
    {
        if (_521._m6.x == 4294967295u)
        {
            _1700 = float4(1.0);
            break;
        }
        uint _1497 = _521._m6.x;
        uint _1501 = _521._m8.x;
        _1700 = _87[_1497].sample(_96[_1501], in.m_105);
        break;
    } while(false);
    out.m_877 = float4(_1702 + (_521._m3.xyz * _1700.xyz), _1714);
    return out;
}

