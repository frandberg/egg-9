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

struct _83
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_142 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_152 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _244 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_791 [[color(0)]];
};

struct main0_in
{
    float2 m_132 [[user(locn0)]];
    uint m_143 [[user(locn1)]];
    float4 m_722 [[user(locn2)]];
    uint m_112 [[user(locn3)]];
    float m_220 [[user(locn6), flat]];
    float2 m_293 [[user(locn7)]];
    float m_330 [[user(locn8), flat]];
    uint m_641 [[user(locn9)]];
    float4 m_605 [[user(locn10), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _83& _85 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _142 {spvDescriptorSet0.m_142};
    spvDescriptorArray<sampler> _152 {spvDescriptorSet1.m_152};

    spvUnsafeArray<float2, 4> _997 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _998 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _851;
    float4 _1606;
    do
    {
        _851 = in.m_112;
        if ((_851 & 33554432u) != 0u)
        {
            float4 _1605;
            do
            {
                int2 _907 = int2(floor(in.m_132));
                uint _909 = in.m_641;
                float _923 = floor((_142[_909].read(uint2(_907), 0).x * 255.0) + 0.5);
                bool _926 = _923 < in.m_220;
                bool _933;
                if (!_926)
                {
                    _933 = _923 > in.m_330;
                }
                else
                {
                    _933 = _926;
                }
                if (_933)
                {
                    _1605 = float4(0.0);
                    break;
                }
                uint _937 = in.m_143;
                float4 _947 = _142[_937].read(uint2(_907), 0);
                float _949 = _947.w;
                float4 _1604;
                if (_949 > 0.0)
                {
                    _1604 = float4(_947.xyz / float3(_949), _949);
                }
                else
                {
                    _1604 = float4(0.0);
                }
                _1605 = _1604;
                break;
            } while(false);
            _1606 = _1605;
            break;
        }
        if ((_851 & 1073741824u) != 0u)
        {
            _1606 = in.m_722;
            break;
        }
        uint _1600;
        if ((_851 & 536870912u) != 0u)
        {
            _1600 = _85._m1;
        }
        else
        {
            _1600 = _85._m0;
        }
        if ((_851 & 268435456u) != 0u)
        {
            _997 = _244;
            _998 = _244;
            float _1603;
            do
            {
                float2 _1004 = dfdx(in.m_132);
                float2 _1006 = dfdy(in.m_132);
                uint _1008 = in.m_143;
                uint _1012 = _1600;
                float2 _1018 = float2(int2(_142[_1008].get_width(), _142[_1008].get_height()));
                float _1027 = fast::max(length(_1004 * _1018), length(_1006 * _1018));
                if (_1027 <= 1.0)
                {
                    float4 _1041 = _142[_1008].sample(_152[_1012], in.m_132);
                    float _1042 = _1041.x;
                    float _1050 = fast::max(0.5 * length(float2(dfdx(_1042), dfdy(_1042))), 9.9999997473787516355514526367188e-05);
                    _1603 = smoothstep(0.5 - _1050, 0.5 + _1050, _1042);
                    break;
                }
                float2 _1059 = _1004 * 0.5;
                float2 _1061 = _1006 * 0.5;
                float _1066 = fast::min((0.5 * _1027) / in.m_220, 1.0);
                float _1602;
                _1602 = 0.0;
                for (int _1601 = 0; _1601 < 4; )
                {
                    _1602 += fast::clamp(((_142[_1008].sample(_152[_1012], (in.m_132 + (((_1059 * _997[_1601].x) + (_1061 * _998[_1601].y)) * 0.5)), gradient2d(_1059, _1061)).x - 0.5) / _1066) + 0.5, 0.0, 1.0);
                    _1601++;
                    continue;
                }
                _1603 = 0.25 * _1602;
                break;
            } while(false);
            _1606 = float4(in.m_722.xyz, in.m_722.w * _1603);
            break;
        }
        uint _881 = in.m_143;
        uint _885 = _1600;
        _1606 = _142[_881].sample(_152[_885], in.m_132) * in.m_722;
        break;
    } while(false);
    float4 _1634;
    if ((_851 & 67108864u) != 0u)
    {
        float _1139 = length(float2(in.m_293.x, in.m_293.y / fast::max(mix(1.0, in.m_220, in.m_293.x + 0.5) / fast::max(1.0, in.m_220), 9.9999997473787516355514526367188e-05)) * 2.0);
        float _1141 = dfdx(_1139);
        float _1143 = dfdy(_1139);
        float _1147 = fast::max(0.5 * length(float2(_1141, _1143)), 9.9999997473787516355514526367188e-05);
        float _1154 = 1.0 - smoothstep(1.0 - _1147, 1.0 + _1147, _1139);
        float _1607;
        if (in.m_330 > 0.0)
        {
            _1607 = _1154 * smoothstep(in.m_330 - _1147, in.m_330 + _1147, _1139);
        }
        else
        {
            _1607 = _1154;
        }
        float4 _1562 = _1606;
        _1562.w = _1606.w * _1607;
        _1634 = _1562;
    }
    else
    {
        _1634 = _1606;
    }
    float4 _1636;
    if ((_851 & 16777216u) != 0u)
    {
        float _1181 = in.m_293.x * in.m_605.x;
        float2 _1184 = float2(_1181, in.m_293.y);
        _1184.y = abs(in.m_293.y);
        float _1233 = (-0.5) * in.m_605.x;
        float _1236 = 0.5 * in.m_605.x;
        float2 _1245 = fast::normalize(float2(in.m_605.x, in.m_605.z - in.m_605.y));
        float _1247 = _1245.y;
        float _1249 = _1245.x;
        float2 _1251 = float2(_1247, -_1249);
        float _1267 = in.m_605.y - ((in.m_605.w * (1.0 - _1247)) / _1249);
        float2 _1268 = float2(_1233 + in.m_605.w, _1267);
        float _1282 = in.m_605.z - ((in.m_220 * (1.0 + _1247)) / _1249);
        float2 _1283 = float2(_1236 - in.m_220, _1282);
        float2 _1285 = float2(_1233, 0.0);
        float2 _1426 = float2(_1233, _1267) - _1285;
        float _1429 = dot(_1426, _1426);
        float _1609;
        if (_1429 > 0.0)
        {
            _1609 = fast::clamp(dot(_1184 - _1285, _1426) / _1429, 0.0, 1.0);
        }
        else
        {
            _1609 = 0.0;
        }
        float2 _1293 = float2(_1236, 0.0);
        float2 _1460 = float2(_1236, _1282) - _1293;
        float _1463 = dot(_1460, _1460);
        float _1610;
        if (_1463 > 0.0)
        {
            _1610 = fast::clamp(dot(_1184 - _1293, _1460) / _1463, 0.0, 1.0);
        }
        else
        {
            _1610 = 0.0;
        }
        float2 _1307 = _1268 - (_1251 * in.m_605.w);
        float2 _1494 = (_1283 - (_1251 * in.m_220)) - _1307;
        float _1497 = dot(_1494, _1494);
        float _1611;
        if (_1497 > 0.0)
        {
            _1611 = fast::clamp(dot(_1184 - _1307, _1494) / _1497, 0.0, 1.0);
        }
        else
        {
            _1611 = 0.0;
        }
        float _1315 = fast::min(fast::min(length(_1184 - (_1285 + (_1426 * _1609))), length(_1184 - (_1293 + (_1460 * _1610)))), length(_1184 - (_1307 + (_1494 * _1611))));
        float2 _1318 = _1184 - _1268;
        bool _1321 = _1318.y >= 0.0;
        bool _1328;
        if (_1321)
        {
            _1328 = dot(_1318, _1245) <= 0.0;
        }
        else
        {
            _1328 = _1321;
        }
        float2 _1331 = _1184 - _1283;
        bool _1334 = _1331.y >= 0.0;
        bool _1341;
        if (_1334)
        {
            _1341 = dot(_1331, _1245) >= 0.0;
        }
        else
        {
            _1341 = _1334;
        }
        float _1614;
        if (_1328)
        {
            _1614 = fast::min(_1315, abs(length(_1318) - in.m_605.w));
        }
        else
        {
            _1614 = _1315;
        }
        float _1619;
        if (_1341)
        {
            _1619 = fast::min(_1614, abs(length(_1331) - in.m_220));
        }
        else
        {
            _1619 = _1614;
        }
        bool _1366 = _1181 >= _1233;
        bool _1373;
        if (_1366)
        {
            _1373 = _1181 <= _1236;
        }
        else
        {
            _1373 = _1366;
        }
        bool _1385;
        if (_1373)
        {
            _1385 = dot(_1184 - float2(_1233, in.m_605.y), _1251) >= 0.0;
        }
        else
        {
            _1385 = _1373;
        }
        bool _1394;
        if (_1328)
        {
            _1394 = length(_1318) > in.m_605.w;
        }
        else
        {
            _1394 = _1328;
        }
        bool _1406;
        if (!_1394)
        {
            bool _1404;
            if (_1341)
            {
                _1404 = length(_1331) > in.m_220;
            }
            else
            {
                _1404 = _1341;
            }
            _1406 = _1404;
        }
        else
        {
            _1406 = _1394;
        }
        float _1621;
        if (_1385 && (!_1406))
        {
            _1621 = -_1619;
        }
        else
        {
            _1621 = _1619;
        }
        float _1195 = fast::max(0.5 * length(float2(dfdx(_1621), dfdy(_1621))), 9.9999997473787516355514526367188e-05);
        float4 _1593 = _1634;
        _1593.w = _1634.w * (1.0 - smoothstep(-_1195, _1195, _1621));
        _1636 = _1593;
    }
    else
    {
        _1636 = _1634;
    }
    float4 _1637;
    if (_85._m2 != 0u)
    {
        float3 _1556 = mix(_1636.xyz * 12.9200000762939453125, (powr(fast::max(_1636.xyz, float3(0.0)), float3(0.4166666567325592041015625)) * 1.05499994754791259765625) - float3(0.054999999701976776123046875), step(float3(0.003130800090730190277099609375), _1636.xyz));
        float4 _1595 = _1636;
        _1595.x = _1556.x;
        _1595.y = _1556.y;
        _1595.z = _1556.z;
        _1637 = _1595;
    }
    else
    {
        _1637 = _1636;
    }
    out.m_791 = _1637;
    return out;
}

