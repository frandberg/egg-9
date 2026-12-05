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

struct _689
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
    float4 m_776 [[color(0)]];
};

struct main0_in
{
    float3 m_607 [[user(locn0)]];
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
    float4 _1538;
    do
    {
        if (_514._m5.x == 4294967295u)
        {
            _1538 = float4(1.0);
            break;
        }
        uint _812 = _514._m5.x;
        uint _816 = _514._m7.x;
        _1538 = _79[_812].sample(_88[_816], in.m_98);
        break;
    } while(false);
    float4 _536 = _514._m2 * _1538;
    float _1570;
    if (_523._m11 != 0u)
    {
        float _548 = _536.w;
        float _553 = fwidth(_548);
        float _557 = fast::clamp(((_548 - _514._m3.w) / fast::max(_553, 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
        if (_557 <= 0.0)
        {
            discard_fragment();
        }
        _1570 = _557;
    }
    else
    {
        if (_536.w < _514._m3.w)
        {
            discard_fragment();
        }
        _1570 = 1.0;
    }
    float4 _1539;
    do
    {
        if (_514._m5.y == 4294967295u)
        {
            _1539 = float4(1.0);
            break;
        }
        uint _835 = _514._m5.y;
        uint _839 = _514._m7.y;
        _1539 = _79[_835].sample(_88[_839], in.m_98);
        break;
    } while(false);
    float _586 = fast::clamp(_514._m4.x * _1539.z, 0.0, 1.0);
    float _594 = fast::clamp(_514._m4.y * _1539.y, 0.04500000178813934326171875, 1.0);
    float _598 = _594 * _594;
    float3 _858 = fast::normalize(in.m_404);
    float3 _1542;
    if (_514._m5.z != 4294967295u)
    {
        float3 _872 = fast::normalize(in.m_415.xyz - (_858 * dot(_858, in.m_415.xyz)));
        float4 _1540;
        do
        {
            if (_514._m5.z == 4294967295u)
            {
                _1540 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _932 = _514._m5.z;
            uint _936 = _514._m7.z;
            _1540 = _79[_932].sample(_88[_936], in.m_98);
            break;
        } while(false);
        float3 _887 = (_1540.xyz * 2.0) - float3(1.0);
        float2 _892 = _887.xy * _514._m4.z;
        _1542 = fast::normalize(((_872 * _892.x) + ((cross(_858, _872) * in.m_415.w) * _892.y)) + (_858 * _887.z));
    }
    else
    {
        _1542 = _858;
    }
    float3 _1543;
    if (gl_FrontFacing)
    {
        _1543 = _1542;
    }
    else
    {
        _1543 = -_1542;
    }
    float3 _610 = fast::normalize(_523._m1.xyz - in.m_607);
    float4 _1544;
    do
    {
        if (_514._m5.w == 4294967295u)
        {
            _1544 = float4(1.0);
            break;
        }
        uint _955 = _514._m5.w;
        uint _959 = _514._m7.w;
        _1544 = _79[_955].sample(_88[_959], in.m_98);
        break;
    } while(false);
    float3 _628 = _536.xyz;
    float3 _634 = (_628 * _523._m0.xyz) * (1.0 + (_514._m4.w * (_1544.x - 1.0)));
    float3 _1562;
    if (_523._m2.w != 0.0)
    {
        float _1550;
        do
        {
            if (_523._m6 == 4294967295u)
            {
                _1550 = 1.0;
                break;
            }
            if (distance(in.m_607, _523._m1.xyz) > _523._m9)
            {
                _1550 = 1.0;
                break;
            }
            float4 _1008 = _523._m7 * float4(in.m_607 + ((_858 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_523._m8 * 1.5)), 1.0);
            float3 _1014 = _1008.xyz / float3(_1008.w);
            float2 _1019 = (_1014.xy * 0.5) + float2(0.5);
            bool _1022 = any(_1019 < float2(0.0));
            bool _1029;
            if (!_1022)
            {
                _1029 = any(_1019 > float2(1.0));
            }
            else
            {
                _1029 = _1022;
            }
            bool _1036;
            if (!_1029)
            {
                _1036 = _1014.z > 1.0;
            }
            else
            {
                _1036 = _1029;
            }
            if (_1036)
            {
                _1550 = 1.0;
                break;
            }
            float2 _1052 = float2(1.0) / float2(int2(_79[_523._m6].get_width(), _79[_523._m6].get_height()));
            int _1545;
            float _1546;
            _1546 = 0.0;
            _1545 = -1;
            float _1549;
            for (; _1545 <= 1; _1546 = _1549, _1545++)
            {
                _1549 = _1546;
                for (int _1547 = -1; _1547 <= 1; )
                {
                    _1549 += float(_1014.z <= _79[_523._m6].sample(_88[_523._m10], (_1019 + (float2(float(_1547), float(_1545)) * _1052))).x);
                    _1547++;
                    continue;
                }
            }
            _1550 = _1546 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _1551;
        do
        {
            float _1123 = dot(_1543, _523._m2.xyz);
            if (_1123 <= 0.0)
            {
                _1551 = float3(0.0);
                break;
            }
            float _1131 = fast::max(dot(_1543, _610), 9.9999997473787516355514526367188e-05);
            float3 _1135 = fast::normalize(_523._m2.xyz + _610);
            float3 _1139 = mix(float3(0.039999999105930328369140625), _628, float3(_586));
            float3 _1188 = _1139 + ((float3(1.0) - _1139) * powr(1.0 - fast::max(dot(_610, _1135), 0.0), 5.0));
            float _1149 = fast::max(dot(_1543, _1135), 0.0);
            float _1195 = _598 * _598;
            float _1202 = ((_1149 * _1149) * (_1195 - 1.0)) + 1.0;
            float _1222 = 1.0 - _1195;
            _1551 = ((((((float3(1.0) - _1188) * (1.0 - _586)) * _628) * float3(0.3183098733425140380859375)) + (_1188 * ((_1195 / ((3.1415927410125732421875 * _1202) * _1202)) * (0.5 / ((_1123 * sqrt(((_1131 * _1131) * _1222) + _1195)) + (_1131 * sqrt(((_1123 * _1123) * _1222) + _1195))))))) * (_523._m3.xyz * _1550)) * _1123;
            break;
        } while(false);
        _1562 = _634 + _1551;
    }
    else
    {
        _1562 = _634;
    }
    float3 _1561;
    _1561 = _1562;
    float3 _757;
    for (uint _1558 = 0u; _1558 < _523._m5; _1561 = _757, _1558++)
    {
        _689 _701;
        _701._m0 = _503._m3->_m0._m4->_m0[_1558]._m0;
        _701._m1 = _503._m3->_m0._m4->_m0[_1558]._m1;
        float3 _707 = _701._m0.xyz - in.m_607;
        float _712 = fast::max(dot(_707, _707), 9.9999997473787516355514526367188e-05);
        float _720 = _712 / (_701._m0.w * _701._m0.w);
        float _726 = fast::clamp(1.0 - (_720 * _720), 0.0, 1.0);
        float3 _740 = _707 * rsqrt(_712);
        float3 _1578;
        do
        {
            float _1264 = dot(_1543, _740);
            if (_1264 <= 0.0)
            {
                _1578 = float3(0.0);
                break;
            }
            float _1272 = fast::max(dot(_1543, _610), 9.9999997473787516355514526367188e-05);
            float3 _1276 = fast::normalize(_740 + _610);
            float3 _1280 = mix(float3(0.039999999105930328369140625), _628, float3(_586));
            float3 _1329 = _1280 + ((float3(1.0) - _1280) * powr(1.0 - fast::max(dot(_610, _1276), 0.0), 5.0));
            float _1290 = fast::max(dot(_1543, _1276), 0.0);
            float _1336 = _598 * _598;
            float _1343 = ((_1290 * _1290) * (_1336 - 1.0)) + 1.0;
            float _1363 = 1.0 - _1336;
            _1578 = ((((((float3(1.0) - _1329) * (1.0 - _586)) * _628) * float3(0.3183098733425140380859375)) + (_1329 * ((_1336 / ((3.1415927410125732421875 * _1343) * _1343)) * (0.5 / ((_1264 * sqrt(((_1272 * _1272) * _1363) + _1336)) + (_1272 * sqrt(((_1264 * _1264) * _1363) + _1336))))))) * (_701._m1.xyz * ((_726 * _726) / _712))) * _1264;
            break;
        } while(false);
        _757 = _1561 + _1578;
    }
    float4 _1559;
    do
    {
        if (_514._m6.x == 4294967295u)
        {
            _1559 = float4(1.0);
            break;
        }
        uint _1395 = _514._m6.x;
        uint _1399 = _514._m8.x;
        _1559 = _79[_1395].sample(_88[_1399], in.m_98);
        break;
    } while(false);
    out.m_776 = float4(_1561 + (_514._m3.xyz * _1559.xyz), _1570);
    return out;
}

