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

struct _757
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
    float4 m_844 [[color(0)]];
};

struct main0_in
{
    float3 m_581 [[user(locn0)]];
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
    float4 _1639;
    do
    {
        if (_521._m5.x == 4294967295u)
        {
            _1639 = float4(1.0);
            break;
        }
        uint _882 = _521._m5.x;
        uint _886 = _521._m7.x;
        _1639 = _87[_882].sample(_96[_886], in.m_105);
        break;
    } while(false);
    float4 _1640;
    do
    {
        if (_521._m5.y == 4294967295u)
        {
            _1640 = float4(1.0);
            break;
        }
        uint _905 = _521._m5.y;
        uint _909 = _521._m7.y;
        _1640 = _87[_905].sample(_96[_909], in.m_105);
        break;
    } while(false);
    float _560 = fast::clamp(_521._m4.x * _1640.z, 0.0, 1.0);
    float _568 = fast::clamp(_521._m4.y * _1640.y, 0.04500000178813934326171875, 1.0);
    float _572 = _568 * _568;
    float3 _928 = fast::normalize(in.m_411);
    float3 _1643;
    if (_521._m5.z != 4294967295u)
    {
        float3 _942 = fast::normalize(in.m_422.xyz - (_928 * dot(_928, in.m_422.xyz)));
        float4 _1641;
        do
        {
            if (_521._m5.z == 4294967295u)
            {
                _1641 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _1002 = _521._m5.z;
            uint _1006 = _521._m7.z;
            _1641 = _87[_1002].sample(_96[_1006], in.m_105);
            break;
        } while(false);
        float3 _957 = (_1641.xyz * 2.0) - float3(1.0);
        float2 _962 = _957.xy * _521._m4.z;
        _1643 = fast::normalize(((_942 * _962.x) + ((cross(_928, _942) * in.m_422.w) * _962.y)) + (_928 * _957.z));
    }
    else
    {
        _1643 = _928;
    }
    float3 _1644;
    if (gl_FrontFacing)
    {
        _1644 = _1643;
    }
    else
    {
        _1644 = -_1643;
    }
    float3 _584 = fast::normalize(_530._m1.xyz - in.m_581);
    float4 _1645;
    do
    {
        if (_521._m5.w == 4294967295u)
        {
            _1645 = float4(1.0);
            break;
        }
        uint _1025 = _521._m5.w;
        uint _1029 = _521._m7.w;
        _1645 = _87[_1025].sample(_96[_1029], in.m_105);
        break;
    } while(false);
    float3 _602 = (_521._m2 * _1639).xyz;
    float3 _608 = (_602 * _530._m0.xyz) * (1.0 + (_521._m4.w * (_1645.x - 1.0)));
    float3 _1667;
    if (_530._m2.w != 0.0)
    {
        float _1651;
        do
        {
            if (_530._m6 == 4294967295u)
            {
                _1651 = 1.0;
                break;
            }
            if (distance(in.m_581, _530._m1.xyz) > _530._m9)
            {
                _1651 = 1.0;
                break;
            }
            float4 _1078 = _530._m7 * float4(in.m_581 + ((_928 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_530._m8 * 1.5)), 1.0);
            float3 _1084 = _1078.xyz / float3(_1078.w);
            float2 _1089 = (_1084.xy * 0.5) + float2(0.5);
            bool _1092 = any(_1089 < float2(0.0));
            bool _1099;
            if (!_1092)
            {
                _1099 = any(_1089 > float2(1.0));
            }
            else
            {
                _1099 = _1092;
            }
            bool _1106;
            if (!_1099)
            {
                _1106 = _1084.z > 1.0;
            }
            else
            {
                _1106 = _1099;
            }
            if (_1106)
            {
                _1651 = 1.0;
                break;
            }
            float2 _1122 = float2(1.0) / float2(int2(_87[_530._m6].get_width(), _87[_530._m6].get_height()));
            int _1646;
            float _1647;
            _1647 = 0.0;
            _1646 = -1;
            float _1650;
            for (; _1646 <= 1; _1647 = _1650, _1646++)
            {
                _1650 = _1647;
                for (int _1648 = -1; _1648 <= 1; )
                {
                    _1650 += float(_1084.z <= _87[_530._m6].sample(_96[_530._m10], (_1089 + (float2(float(_1648), float(_1646)) * _1122))).x);
                    _1648++;
                    continue;
                }
            }
            _1651 = _1647 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _1652;
        do
        {
            float _1193 = dot(_1644, _530._m2.xyz);
            if (_1193 <= 0.0)
            {
                _1652 = float3(0.0);
                break;
            }
            float _1201 = fast::max(dot(_1644, _584), 9.9999997473787516355514526367188e-05);
            float3 _1205 = fast::normalize(_530._m2.xyz + _584);
            float3 _1209 = mix(float3(0.039999999105930328369140625), _602, float3(_560));
            float3 _1258 = _1209 + ((float3(1.0) - _1209) * powr(1.0 - fast::max(dot(_584, _1205), 0.0), 5.0));
            float _1219 = fast::max(dot(_1644, _1205), 0.0);
            float _1265 = _572 * _572;
            float _1272 = ((_1219 * _1219) * (_1265 - 1.0)) + 1.0;
            float _1292 = 1.0 - _1265;
            _1652 = ((((((float3(1.0) - _1258) * (1.0 - _560)) * _602) * float3(0.3183098733425140380859375)) + (_1258 * ((_1265 / ((3.1415927410125732421875 * _1272) * _1272)) * (0.5 / ((_1193 * sqrt(((_1201 * _1201) * _1292) + _1265)) + (_1201 * sqrt(((_1193 * _1193) * _1292) + _1265))))))) * (_530._m3.xyz * _1651)) * _1193;
            break;
        } while(false);
        _1667 = _608 + _1652;
    }
    else
    {
        _1667 = _608;
    }
    uint2 _1662;
    if (_530._m5 > 0u)
    {
        uint2 _673 = min(uint2(gl_FragCoord.xy / _530._m15), uint2(15u, 8u));
        float _683 = dot(_530._m14.xyz, in.m_581) + _530._m14.w;
        float _1659;
        if (_530._m18 != 0u)
        {
            _1659 = log(fast::max(_683, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _1659 = _683;
        }
        _1662 = _510._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_1659 * _530._m16) - _530._m17), 0.0, 23.0)) * 9u) + _673.y) * 16u) + _673.x];
    }
    else
    {
        _1662 = uint2(0u);
    }
    float3 _1665;
    _1665 = _1667;
    float3 _825;
    for (uint _1660 = 0u; _1660 < _1662.y; _1665 = _825, _1660++)
    {
        uint _753 = _1662.x + _1660;
        _757 _769;
        _769._m0 = _510._m3->_m0._m4->_m0[_510._m3->_m0._m13->_m0[_753]]._m0;
        _769._m1 = _510._m3->_m0._m4->_m0[_510._m3->_m0._m13->_m0[_753]]._m1;
        float3 _775 = _769._m0.xyz - in.m_581;
        float _780 = fast::max(dot(_775, _775), 9.9999997473787516355514526367188e-05);
        float _788 = _780 / (_769._m0.w * _769._m0.w);
        float _794 = fast::clamp(1.0 - (_788 * _788), 0.0, 1.0);
        float3 _808 = _775 * rsqrt(_780);
        float3 _1669;
        do
        {
            float _1334 = dot(_1644, _808);
            if (_1334 <= 0.0)
            {
                _1669 = float3(0.0);
                break;
            }
            float _1342 = fast::max(dot(_1644, _584), 9.9999997473787516355514526367188e-05);
            float3 _1346 = fast::normalize(_808 + _584);
            float3 _1350 = mix(float3(0.039999999105930328369140625), _602, float3(_560));
            float3 _1399 = _1350 + ((float3(1.0) - _1350) * powr(1.0 - fast::max(dot(_584, _1346), 0.0), 5.0));
            float _1360 = fast::max(dot(_1644, _1346), 0.0);
            float _1406 = _572 * _572;
            float _1413 = ((_1360 * _1360) * (_1406 - 1.0)) + 1.0;
            float _1433 = 1.0 - _1406;
            _1669 = ((((((float3(1.0) - _1399) * (1.0 - _560)) * _602) * float3(0.3183098733425140380859375)) + (_1399 * ((_1406 / ((3.1415927410125732421875 * _1413) * _1413)) * (0.5 / ((_1334 * sqrt(((_1342 * _1342) * _1433) + _1406)) + (_1342 * sqrt(((_1334 * _1334) * _1433) + _1406))))))) * (_769._m1.xyz * ((_794 * _794) / _780))) * _1334;
            break;
        } while(false);
        _825 = _1665 + _1669;
    }
    float4 _1663;
    do
    {
        if (_521._m6.x == 4294967295u)
        {
            _1663 = float4(1.0);
            break;
        }
        uint _1465 = _521._m6.x;
        uint _1469 = _521._m8.x;
        _1663 = _87[_1465].sample(_96[_1469], in.m_105);
        break;
    } while(false);
    out.m_844 = float4(_1665 + (_521._m3.xyz * _1663.xyz), 1.0);
    return out;
}

