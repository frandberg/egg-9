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
    float4 _1638;
    do
    {
        if (_521._m5.x == 4294967295u)
        {
            _1638 = float4(1.0);
            break;
        }
        uint _881 = _521._m5.x;
        uint _885 = _521._m7.x;
        _1638 = _87[_881].sample(_96[_885], in.m_105);
        break;
    } while(false);
    float4 _1639;
    do
    {
        if (_521._m5.y == 4294967295u)
        {
            _1639 = float4(1.0);
            break;
        }
        uint _904 = _521._m5.y;
        uint _908 = _521._m7.y;
        _1639 = _87[_904].sample(_96[_908], in.m_105);
        break;
    } while(false);
    float _560 = fast::clamp(_521._m4.x * _1639.z, 0.0, 1.0);
    float _568 = fast::clamp(_521._m4.y * _1639.y, 0.04500000178813934326171875, 1.0);
    float _572 = _568 * _568;
    float3 _927 = fast::normalize(in.m_411);
    float3 _1642;
    if (_521._m5.z != 4294967295u)
    {
        float3 _941 = fast::normalize(in.m_422.xyz - (_927 * dot(_927, in.m_422.xyz)));
        float4 _1640;
        do
        {
            if (_521._m5.z == 4294967295u)
            {
                _1640 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _1001 = _521._m5.z;
            uint _1005 = _521._m7.z;
            _1640 = _87[_1001].sample(_96[_1005], in.m_105);
            break;
        } while(false);
        float3 _956 = (_1640.xyz * 2.0) - float3(1.0);
        float2 _961 = _956.xy * _521._m4.z;
        _1642 = fast::normalize(((_941 * _961.x) + ((cross(_927, _941) * in.m_422.w) * _961.y)) + (_927 * _956.z));
    }
    else
    {
        _1642 = _927;
    }
    float3 _1643;
    if (gl_FrontFacing)
    {
        _1643 = _1642;
    }
    else
    {
        _1643 = -_1642;
    }
    float3 _584 = fast::normalize(_530._m1.xyz - in.m_581);
    float4 _1644;
    do
    {
        if (_521._m5.w == 4294967295u)
        {
            _1644 = float4(1.0);
            break;
        }
        uint _1024 = _521._m5.w;
        uint _1028 = _521._m7.w;
        _1644 = _87[_1024].sample(_96[_1028], in.m_105);
        break;
    } while(false);
    float3 _602 = (_521._m2 * _1638).xyz;
    float3 _608 = (_602 * _530._m0.xyz) * (1.0 + (_521._m4.w * (_1644.x - 1.0)));
    float3 _1666;
    if (_530._m2.w != 0.0)
    {
        float _1650;
        do
        {
            if (_530._m6 == 4294967295u)
            {
                _1650 = 1.0;
                break;
            }
            if (distance(in.m_581, _530._m1.xyz) > _530._m9)
            {
                _1650 = 1.0;
                break;
            }
            float4 _1077 = _530._m7 * float4(in.m_581 + ((_927 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_530._m8 * 1.5)), 1.0);
            float3 _1083 = _1077.xyz / float3(_1077.w);
            float2 _1088 = (_1083.xy * 0.5) + float2(0.5);
            bool _1091 = any(_1088 < float2(0.0));
            bool _1098;
            if (!_1091)
            {
                _1098 = any(_1088 > float2(1.0));
            }
            else
            {
                _1098 = _1091;
            }
            bool _1105;
            if (!_1098)
            {
                _1105 = _1083.z > 1.0;
            }
            else
            {
                _1105 = _1098;
            }
            if (_1105)
            {
                _1650 = 1.0;
                break;
            }
            float2 _1121 = float2(1.0) / float2(int2(_87[_530._m6].get_width(), _87[_530._m6].get_height()));
            int _1645;
            float _1646;
            _1646 = 0.0;
            _1645 = -1;
            float _1649;
            for (; _1645 <= 1; _1646 = _1649, _1645++)
            {
                _1649 = _1646;
                for (int _1647 = -1; _1647 <= 1; )
                {
                    _1649 += float(_1083.z <= _87[_530._m6].sample(_96[_530._m10], (_1088 + (float2(float(_1647), float(_1645)) * _1121))).x);
                    _1647++;
                    continue;
                }
            }
            _1650 = _1646 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _1651;
        do
        {
            float _1192 = dot(_1643, _530._m2.xyz);
            if (_1192 <= 0.0)
            {
                _1651 = float3(0.0);
                break;
            }
            float _1200 = fast::max(dot(_1643, _584), 9.9999997473787516355514526367188e-05);
            float3 _1204 = fast::normalize(_530._m2.xyz + _584);
            float3 _1208 = mix(float3(0.039999999105930328369140625), _602, float3(_560));
            float3 _1257 = _1208 + ((float3(1.0) - _1208) * powr(1.0 - fast::max(dot(_584, _1204), 0.0), 5.0));
            float _1218 = fast::max(dot(_1643, _1204), 0.0);
            float _1264 = _572 * _572;
            float _1271 = ((_1218 * _1218) * (_1264 - 1.0)) + 1.0;
            float _1291 = 1.0 - _1264;
            _1651 = ((((((float3(1.0) - _1257) * (1.0 - _560)) * _602) * float3(0.3183098733425140380859375)) + (_1257 * ((_1264 / ((3.1415927410125732421875 * _1271) * _1271)) * (0.5 / ((_1192 * sqrt(((_1200 * _1200) * _1291) + _1264)) + (_1200 * sqrt(((_1192 * _1192) * _1291) + _1264))))))) * (_530._m3.xyz * _1650)) * _1192;
            break;
        } while(false);
        _1666 = _608 + _1651;
    }
    else
    {
        _1666 = _608;
    }
    uint2 _1661;
    if (_530._m5 > 0u)
    {
        uint2 _673 = min(uint2(gl_FragCoord.xy / _530._m15), uint2(15u, 8u));
        float _683 = dot(_530._m14.xyz, in.m_581) + _530._m14.w;
        float _1658;
        if (_530._m18 != 0u)
        {
            _1658 = log(fast::max(_683, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _1658 = _683;
        }
        _1661 = _510._m3->_m0._m12->_m0[(((uint(fast::clamp(floor((_1658 * _530._m16) - _530._m17), 0.0, 23.0)) * 9u) + _673.y) * 16u) + _673.x];
    }
    else
    {
        _1661 = uint2(0u);
    }
    float3 _1664;
    _1664 = _1666;
    float3 _825;
    for (uint _1659 = 0u; _1659 < _1661.y; _1664 = _825, _1659++)
    {
        uint _753 = _1661.x + _1659;
        _757 _769;
        _769._m0 = _510._m3->_m0._m4->_m0[_510._m3->_m0._m13->_m0[_753]]._m0;
        _769._m1 = _510._m3->_m0._m4->_m0[_510._m3->_m0._m13->_m0[_753]]._m1;
        float3 _775 = _769._m0.xyz - in.m_581;
        float _780 = fast::max(dot(_775, _775), 9.9999997473787516355514526367188e-05);
        float _788 = _780 / (_769._m0.w * _769._m0.w);
        float _794 = fast::clamp(1.0 - (_788 * _788), 0.0, 1.0);
        float3 _808 = _775 * rsqrt(_780);
        float3 _1668;
        do
        {
            float _1333 = dot(_1643, _808);
            if (_1333 <= 0.0)
            {
                _1668 = float3(0.0);
                break;
            }
            float _1341 = fast::max(dot(_1643, _584), 9.9999997473787516355514526367188e-05);
            float3 _1345 = fast::normalize(_808 + _584);
            float3 _1349 = mix(float3(0.039999999105930328369140625), _602, float3(_560));
            float3 _1398 = _1349 + ((float3(1.0) - _1349) * powr(1.0 - fast::max(dot(_584, _1345), 0.0), 5.0));
            float _1359 = fast::max(dot(_1643, _1345), 0.0);
            float _1405 = _572 * _572;
            float _1412 = ((_1359 * _1359) * (_1405 - 1.0)) + 1.0;
            float _1432 = 1.0 - _1405;
            _1668 = ((((((float3(1.0) - _1398) * (1.0 - _560)) * _602) * float3(0.3183098733425140380859375)) + (_1398 * ((_1405 / ((3.1415927410125732421875 * _1412) * _1412)) * (0.5 / ((_1333 * sqrt(((_1341 * _1341) * _1432) + _1405)) + (_1341 * sqrt(((_1333 * _1333) * _1432) + _1405))))))) * (_769._m1.xyz * ((_794 * _794) / _780))) * _1333;
            break;
        } while(false);
        _825 = _1664 + _1668;
    }
    float4 _1662;
    do
    {
        if (_521._m6.x == 4294967295u)
        {
            _1662 = float4(1.0);
            break;
        }
        uint _1464 = _521._m6.x;
        uint _1468 = _521._m8.x;
        _1662 = _87[_1464].sample(_96[_1468], in.m_105);
        break;
    } while(false);
    out.m_844 = float4(_1664 + (_521._m3.xyz * _1662.xyz), 1.0);
    return out;
}

