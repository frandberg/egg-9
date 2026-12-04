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

struct _655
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
    float4 m_742 [[color(0)]];
};

struct main0_in
{
    float3 m_573 [[user(locn0)]];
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
    float4 _1494;
    do
    {
        if (_514._m5.x == 4294967295u)
        {
            _1494 = float4(1.0);
            break;
        }
        uint _777 = _514._m5.x;
        uint _781 = _514._m7.x;
        _1494 = _79[_777].sample(_88[_781], in.m_98);
        break;
    } while(false);
    float4 _1495;
    do
    {
        if (_514._m5.y == 4294967295u)
        {
            _1495 = float4(1.0);
            break;
        }
        uint _800 = _514._m5.y;
        uint _804 = _514._m7.y;
        _1495 = _79[_800].sample(_88[_804], in.m_98);
        break;
    } while(false);
    float _552 = fast::clamp(_514._m4.x * _1495.z, 0.0, 1.0);
    float _560 = fast::clamp(_514._m4.y * _1495.y, 0.04500000178813934326171875, 1.0);
    float _564 = _560 * _560;
    float3 _823 = fast::normalize(in.m_404);
    float3 _1498;
    if (_514._m5.z != 4294967295u)
    {
        float3 _837 = fast::normalize(in.m_415.xyz - (_823 * dot(_823, in.m_415.xyz)));
        float4 _1496;
        do
        {
            if (_514._m5.z == 4294967295u)
            {
                _1496 = float4(0.5, 0.5, 1.0, 1.0);
                break;
            }
            uint _897 = _514._m5.z;
            uint _901 = _514._m7.z;
            _1496 = _79[_897].sample(_88[_901], in.m_98);
            break;
        } while(false);
        float3 _852 = (_1496.xyz * 2.0) - float3(1.0);
        float2 _857 = _852.xy * _514._m4.z;
        _1498 = fast::normalize(((_837 * _857.x) + ((cross(_823, _837) * in.m_415.w) * _857.y)) + (_823 * _852.z));
    }
    else
    {
        _1498 = _823;
    }
    float3 _1499;
    if (gl_FrontFacing)
    {
        _1499 = _1498;
    }
    else
    {
        _1499 = -_1498;
    }
    float3 _576 = fast::normalize(_523._m1.xyz - in.m_573);
    float4 _1500;
    do
    {
        if (_514._m5.w == 4294967295u)
        {
            _1500 = float4(1.0);
            break;
        }
        uint _920 = _514._m5.w;
        uint _924 = _514._m7.w;
        _1500 = _79[_920].sample(_88[_924], in.m_98);
        break;
    } while(false);
    float3 _594 = (_514._m2 * _1494).xyz;
    float3 _600 = (_594 * _523._m0.xyz) * (1.0 + (_514._m4.w * (_1500.x - 1.0)));
    float3 _1518;
    if (_523._m2.w != 0.0)
    {
        float _1506;
        do
        {
            if (_523._m6 == 4294967295u)
            {
                _1506 = 1.0;
                break;
            }
            if (distance(in.m_573, _523._m1.xyz) > _523._m9)
            {
                _1506 = 1.0;
                break;
            }
            float4 _973 = _523._m7 * float4(in.m_573 + ((_823 * (gl_FrontFacing ? 1.0 : (-1.0))) * (_523._m8 * 1.5)), 1.0);
            float3 _979 = _973.xyz / float3(_973.w);
            float2 _984 = (_979.xy * 0.5) + float2(0.5);
            bool _987 = any(_984 < float2(0.0));
            bool _994;
            if (!_987)
            {
                _994 = any(_984 > float2(1.0));
            }
            else
            {
                _994 = _987;
            }
            bool _1001;
            if (!_994)
            {
                _1001 = _979.z > 1.0;
            }
            else
            {
                _1001 = _994;
            }
            if (_1001)
            {
                _1506 = 1.0;
                break;
            }
            float2 _1017 = float2(1.0) / float2(int2(_79[_523._m6].get_width(), _79[_523._m6].get_height()));
            int _1501;
            float _1502;
            _1502 = 0.0;
            _1501 = -1;
            float _1505;
            for (; _1501 <= 1; _1502 = _1505, _1501++)
            {
                _1505 = _1502;
                for (int _1503 = -1; _1503 <= 1; )
                {
                    _1505 += float(_979.z <= _79[_523._m6].sample(_88[_523._m10], (_984 + (float2(float(_1503), float(_1501)) * _1017))).x);
                    _1503++;
                    continue;
                }
            }
            _1506 = _1502 * 0.111111111938953399658203125;
            break;
        } while(false);
        float3 _1507;
        do
        {
            float _1088 = dot(_1499, _523._m2.xyz);
            if (_1088 <= 0.0)
            {
                _1507 = float3(0.0);
                break;
            }
            float _1096 = fast::max(dot(_1499, _576), 9.9999997473787516355514526367188e-05);
            float3 _1100 = fast::normalize(_523._m2.xyz + _576);
            float3 _1104 = mix(float3(0.039999999105930328369140625), _594, float3(_552));
            float3 _1153 = _1104 + ((float3(1.0) - _1104) * powr(1.0 - fast::max(dot(_576, _1100), 0.0), 5.0));
            float _1114 = fast::max(dot(_1499, _1100), 0.0);
            float _1160 = _564 * _564;
            float _1167 = ((_1114 * _1114) * (_1160 - 1.0)) + 1.0;
            float _1187 = 1.0 - _1160;
            _1507 = ((((((float3(1.0) - _1153) * (1.0 - _552)) * _594) * float3(0.3183098733425140380859375)) + (_1153 * ((_1160 / ((3.1415927410125732421875 * _1167) * _1167)) * (0.5 / ((_1088 * sqrt(((_1096 * _1096) * _1187) + _1160)) + (_1096 * sqrt(((_1088 * _1088) * _1187) + _1160))))))) * (_523._m3.xyz * _1506)) * _1088;
            break;
        } while(false);
        _1518 = _600 + _1507;
    }
    else
    {
        _1518 = _600;
    }
    float3 _1517;
    _1517 = _1518;
    float3 _723;
    for (uint _1514 = 0u; _1514 < _523._m5; _1517 = _723, _1514++)
    {
        _655 _667;
        _667._m0 = _503._m3->_m0._m4->_m0[_1514]._m0;
        _667._m1 = _503._m3->_m0._m4->_m0[_1514]._m1;
        float3 _673 = _667._m0.xyz - in.m_573;
        float _678 = fast::max(dot(_673, _673), 9.9999997473787516355514526367188e-05);
        float _686 = _678 / (_667._m0.w * _667._m0.w);
        float _692 = fast::clamp(1.0 - (_686 * _686), 0.0, 1.0);
        float3 _706 = _673 * rsqrt(_678);
        float3 _1519;
        do
        {
            float _1229 = dot(_1499, _706);
            if (_1229 <= 0.0)
            {
                _1519 = float3(0.0);
                break;
            }
            float _1237 = fast::max(dot(_1499, _576), 9.9999997473787516355514526367188e-05);
            float3 _1241 = fast::normalize(_706 + _576);
            float3 _1245 = mix(float3(0.039999999105930328369140625), _594, float3(_552));
            float3 _1294 = _1245 + ((float3(1.0) - _1245) * powr(1.0 - fast::max(dot(_576, _1241), 0.0), 5.0));
            float _1255 = fast::max(dot(_1499, _1241), 0.0);
            float _1301 = _564 * _564;
            float _1308 = ((_1255 * _1255) * (_1301 - 1.0)) + 1.0;
            float _1328 = 1.0 - _1301;
            _1519 = ((((((float3(1.0) - _1294) * (1.0 - _552)) * _594) * float3(0.3183098733425140380859375)) + (_1294 * ((_1301 / ((3.1415927410125732421875 * _1308) * _1308)) * (0.5 / ((_1229 * sqrt(((_1237 * _1237) * _1328) + _1301)) + (_1237 * sqrt(((_1229 * _1229) * _1328) + _1301))))))) * (_667._m1.xyz * ((_692 * _692) / _678))) * _1229;
            break;
        } while(false);
        _723 = _1517 + _1519;
    }
    float4 _1515;
    do
    {
        if (_514._m6.x == 4294967295u)
        {
            _1515 = float4(1.0);
            break;
        }
        uint _1360 = _514._m6.x;
        uint _1364 = _514._m8.x;
        _1515 = _79[_1360].sample(_88[_1364], in.m_98);
        break;
    } while(false);
    out.m_742 = float4(_1517 + (_514._m3.xyz * _1515.xyz), 1.0);
    return out;
}

