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
    float4 _1677;
    do
    {
        if (_521._m5.x == 4294967295u)
        {
            _1677 = float4(1.0);
            break;
        }
        uint _915 = _521._m5.x;
        uint _919 = _521._m7.x;
        _1677 = _87[_915].sample(_96[_919], in.m_105);
        break;
    } while(false);
    float4 _543 = _521._m2 * _1677;
    float _1715;
    if (_530._m11 != 0u)
    {
        float _555 = _543.w;
        float _560 = fwidth(_555);
        float _564 = fast::clamp(((_555 - _521._m3.w) / fast::max(_560, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
        if (_564 <= 0.0)
        {
            discard_fragment();
        }
        _1715 = _564;
    }
    else
    {
        if (_543.w < _521._m3.w)
        {
            discard_fragment();
        }
        _1715 = 1.0;
    }
    float4 _1678;
    do
    {
        if (_521._m5.y == 4294967295u)
        {
            _1678 = float4(1.0);
            break;
        }
        uint _938 = _521._m5.y;
        uint _942 = _521._m7.y;
        _1678 = _87[_938].sample(_96[_942], in.m_105);
        break;
    } while(false);
    float _593 = fast::clamp(_521._m4.x * _1678.z, 0.0, 1.0);
    float _601 = fast::clamp(_521._m4.y * _1678.y, 0.04500000178813934326171875, 1.0);
    float _605 = _601 * _601;
    float3 _961 = fast::normalize(in.m_411);
    float3 _1681;
    if (_521._m5.z != 4294967295u)
    {
        float3 _975 = fast::normalize(in.m_422.xyz - (_961 * dot(_961, in.m_422.xyz)));
        float4 _1679;
        do
        {
            if (_521._m5.z == 4294967295u)
            {
                _1679 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _1035 = _521._m5.z;
            uint _1039 = _521._m7.z;
            _1679 = _87[_1035].sample(_96[_1039], in.m_105);
            break;
        } while(false);
        float3 _990 = (_1679.xyz * 2.0) - float3(1.0);
        float2 _995 = _990.xy * _521._m4.z;
        _1681 = fast::normalize(((_975 * _995.x) + ((cross(_961, _975) * in.m_422.w) * _995.y)) + (_961 * _990.z));
    }
    else
    {
        _1681 = _961;
    }
    float3 _1682;
    if (gl_FrontFacing)
    {
        _1682 = _1681;
    }
    else
    {
        _1682 = -_1681;
    }
    float3 _617 = fast::normalize(_530._m1.xyz - in.m_614);
    float4 _1683;
    do
    {
        if (_521._m5.w == 4294967295u)
        {
            _1683 = float4(1.0);
            break;
        }
        uint _1058 = _521._m5.w;
        uint _1062 = _521._m7.w;
        _1683 = _87[_1058].sample(_96[_1062], in.m_105);
        break;
    } while(false);
    float3 _635 = _543.xyz;
    float3 _641 = (_635 * _530._m0.xyz) * (1.0 + (_521._m4.w * (_1683.x - 1.0)));
    float3 _1705;
    if (_530._m2.w != 0.0)
    {
        float _1689;
        do
        {
            if (_530._m6 == 4294967295u)
            {
                _1689 = 1.0;
                break;
            }
            if (distance(in.m_614, _530._m1.xyz) > _530._m9)
            {
                _1689 = 1.0;
                break;
            }
            float4 _1111 = _530._m7 * float4(in.m_614 + ((_961 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_530._m8 * 1.5)), 1.0);
            float3 _1117 = _1111.xyz / float3(_1111.w);
            float2 _1122 = (_1117.xy * 0.5) + float2(0.5);
            bool _1125 = any(_1122 < float2(0.0));
            bool _1132;
            if (!_1125)
            {
                _1132 = any(_1122 > float2(1.0));
            }
            else
            {
                _1132 = _1125;
            }
            bool _1139;
            if (!_1132)
            {
                _1139 = _1117.z > 1.0;
            }
            else
            {
                _1139 = _1132;
            }
            if (_1139)
            {
                _1689 = 1.0;
                break;
            }
            float2 _1155 = float2(1.0) / float2(int2(_87[_530._m6].get_width(), _87[_530._m6].get_height()));
            int _1684;
            float _1685;
            _1685 = 0.0;
            _1684 = -1;
            float _1688;
            for (; _1684 <= 1; _1685 = _1688, _1684++)
            {
                _1688 = _1685;
                for (int _1686 = -1; _1686 <= 1; )
                {
                    _1688 += float(_1117.z <= _87[_530._m6].sample(_96[_530._m10], (_1122 + (float2(float(_1686), float(_1684)) * _1155))).x);
                    _1686++;
                    continue;
                }
            }
            _1689 = _1685 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _1690;
        do
        {
            float _1226 = dot(_1682, _530._m2.xyz);
            if (_1226 <= 0.0)
            {
                _1690 = float3(0.0);
                break;
            }
            float _1234 = fast::max(dot(_1682, _617), 9.9999997473787516355514526367188e-05);
            float3 _1238 = fast::normalize(_530._m2.xyz + _617);
            float3 _1242 = mix(float3(0.039999999105930328369140625), _635, float3(_593));
            float3 _1291 = _1242 + ((float3(1.0) - _1242) * powr(1.0 - fast::max(dot(_617, _1238), 0.0), 5.0));
            float _1252 = fast::max(dot(_1682, _1238), 0.0);
            float _1298 = _605 * _605;
            float _1305 = ((_1252 * _1252) * (_1298 - 1.0)) + 1.0;
            float _1325 = 1.0 - _1298;
            _1690 = ((((((float3(1.0) - _1291) * (1.0 - _593)) * _635) * float3(0.3183098733425140380859375)) + (_1291 * ((_1298 / ((3.1415927410125732421875 * _1305) * _1305)) * (0.5 / ((_1226 * sqrt(((_1234 * _1234) * _1325) + _1298)) + (_1234 * sqrt(((_1226 * _1226) * _1325) + _1298))))))) * (_530._m3.xyz * _1689)) * _1226;
            break;
        } while(false);
        _1705 = _641 + _1690;
    }
    else
    {
        _1705 = _641;
    }
    uint2 _1700;
    if (_530._m5 > 0u)
    {
        uint2 _706 = min(uint2(gl_FragCoord.xy / _530._m15), uint2(15u, 8u));
        float _716 = dot(_530._m14.xyz, in.m_614) + _530._m14.w;
        float _1697;
        if (_530._m18 != 0u)
        {
            _1697 = log(fast::max(_716, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _1697 = _716;
        }
        _1700 = _510._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_1697 * _530._m16) - _530._m17), 0.0, 23.0)) * 9u) + _706.y) * 16u) + _706.x];
    }
    else
    {
        _1700 = uint2(0u);
    }
    float3 _1703;
    _1703 = _1705;
    float3 _858;
    for (uint _1698 = 0u; _1698 < _1700.y; _1703 = _858, _1698++)
    {
        uint _786 = _1700.x + _1698;
        _790 _802;
        _802._m0 = _510._m3->_m0._m4->_m0[_510._m3->_m0._m13->_m0[_786]]._m0;
        _802._m1 = _510._m3->_m0._m4->_m0[_510._m3->_m0._m13->_m0[_786]]._m1;
        float3 _808 = _802._m0.xyz - in.m_614;
        float _813 = fast::max(dot(_808, _808), 9.9999997473787516355514526367188e-05);
        float _821 = _813 / (_802._m0.w * _802._m0.w);
        float _827 = fast::clamp(1.0 - (_821 * _821), 0.0, 1.0);
        float3 _841 = _808 * rsqrt(_813);
        float3 _1724;
        do
        {
            float _1367 = dot(_1682, _841);
            if (_1367 <= 0.0)
            {
                _1724 = float3(0.0);
                break;
            }
            float _1375 = fast::max(dot(_1682, _617), 9.9999997473787516355514526367188e-05);
            float3 _1379 = fast::normalize(_841 + _617);
            float3 _1383 = mix(float3(0.039999999105930328369140625), _635, float3(_593));
            float3 _1432 = _1383 + ((float3(1.0) - _1383) * powr(1.0 - fast::max(dot(_617, _1379), 0.0), 5.0));
            float _1393 = fast::max(dot(_1682, _1379), 0.0);
            float _1439 = _605 * _605;
            float _1446 = ((_1393 * _1393) * (_1439 - 1.0)) + 1.0;
            float _1466 = 1.0 - _1439;
            _1724 = ((((((float3(1.0) - _1432) * (1.0 - _593)) * _635) * float3(0.3183098733425140380859375)) + (_1432 * ((_1439 / ((3.1415927410125732421875 * _1446) * _1446)) * (0.5 / ((_1367 * sqrt(((_1375 * _1375) * _1466) + _1439)) + (_1375 * sqrt(((_1367 * _1367) * _1466) + _1439))))))) * (_802._m1.xyz * ((_827 * _827) / _813))) * _1367;
            break;
        } while(false);
        _858 = _1703 + _1724;
    }
    float4 _1701;
    do
    {
        if (_521._m6.x == 4294967295u)
        {
            _1701 = float4(1.0);
            break;
        }
        uint _1498 = _521._m6.x;
        uint _1502 = _521._m8.x;
        _1701 = _87[_1498].sample(_96[_1502], in.m_105);
        break;
    } while(false);
    out.m_877 = float4(_1703 + (_521._m3.xyz * _1701.xyz), _1715);
    return out;
}

