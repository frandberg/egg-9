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

struct _60
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_98 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_107 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _263 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_812 [[color(0)]];
    float4 m_814 [[color(1)]];
    float4 m_823 [[color(2)]];
};

struct main0_in
{
    float2 m_116 [[user(locn0)]];
    uint m_171 [[user(locn1)]];
    float4 m_741 [[user(locn2)]];
    uint m_50 [[user(locn3)]];
    uint m_75 [[user(locn4)]];
    float4 m_142 [[user(locn5), flat]];
    float m_239 [[user(locn6), flat]];
    float2 m_312 [[user(locn7)]];
    float m_348 [[user(locn8), flat]];
    uint m_659 [[user(locn9)]];
    float4 m_623 [[user(locn10), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _60& _62 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _98 {spvDescriptorSet0.m_98};
    spvDescriptorArray<sampler> _107 {spvDescriptorSet1.m_107};

    spvUnsafeArray<float2, 4> _1030 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _1031 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _884;
    float4 _1685;
    do
    {
        _884 = in.m_50;
        if ((_884 & 33554432u) != 0u)
        {
            float4 _1684;
            do
            {
                int2 _940 = int2(floor(in.m_116));
                uint _942 = in.m_659;
                float _956 = floor((_98[_942].read(uint2(_940), 0).x * 255.0) + 0.5);
                bool _959 = _956 < in.m_239;
                bool _966;
                if (!_959)
                {
                    _966 = _956 > in.m_348;
                }
                else
                {
                    _966 = _959;
                }
                if (_966)
                {
                    _1684 = float4(0.0);
                    break;
                }
                uint _970 = in.m_171;
                float4 _980 = _98[_970].read(uint2(_940), 0);
                float _982 = _980.w;
                float4 _1683;
                if (_982 > 0.0)
                {
                    _1683 = float4(_980.xyz / float3(_982), _982);
                }
                else
                {
                    _1683 = float4(0.0);
                }
                _1684 = _1683;
                break;
            } while(false);
            _1685 = _1684;
            break;
        }
        if ((_884 & 1073741824u) != 0u)
        {
            _1685 = in.m_741;
            break;
        }
        uint _1679;
        if ((_884 & 536870912u) != 0u)
        {
            _1679 = _62._m1;
        }
        else
        {
            _1679 = _62._m0;
        }
        if ((_884 & 268435456u) != 0u)
        {
            _1030 = _263;
            _1031 = _263;
            float _1682;
            do
            {
                float2 _1037 = dfdx(in.m_116);
                float2 _1039 = dfdy(in.m_116);
                uint _1041 = in.m_171;
                uint _1045 = _1679;
                float2 _1051 = float2(int2(_98[_1041].get_width(), _98[_1041].get_height()));
                float _1060 = fast::max(length(_1037 * _1051), length(_1039 * _1051));
                if (_1060 <= 1.0)
                {
                    float4 _1074 = _98[_1041].sample(_107[_1045], in.m_116);
                    float _1075 = _1074.x;
                    float _1083 = fast::max(0.5 * length(float2(dfdx(_1075), dfdy(_1075))), 9.9999997473787516355514526367188e-05);
                    _1682 = smoothstep(0.5 - _1083, 0.5 + _1083, _1075);
                    break;
                }
                float2 _1092 = _1037 * 0.5;
                float2 _1094 = _1039 * 0.5;
                float _1099 = fast::min((0.5 * _1060) / in.m_239, 1.0);
                float _1681;
                _1681 = 0.0;
                for (int _1680 = 0; _1680 < 4; )
                {
                    _1681 += fast::clamp(((_98[_1041].sample(_107[_1045], (in.m_116 + (((_1092 * _1030[_1680].x) + (_1094 * _1031[_1680].y)) * 0.5)), gradient2d(_1092, _1094)).x - 0.5) / _1099) + 0.5, 0.0, 1.0);
                    _1680++;
                    continue;
                }
                _1682 = 0.25 * _1681;
                break;
            } while(false);
            _1685 = float4(in.m_741.xyz, in.m_741.w * _1682);
            break;
        }
        uint _914 = in.m_171;
        uint _918 = _1679;
        _1685 = _98[_914].sample(_107[_918], in.m_116) * in.m_741;
        break;
    } while(false);
    float4 _1713;
    if ((_884 & 67108864u) != 0u)
    {
        float _1172 = length(float2(in.m_312.x, in.m_312.y / fast::max(mix(1.0, in.m_239, in.m_312.x + 0.5) / fast::max(1.0, in.m_239), 9.9999997473787516355514526367188e-05)) * 2.0);
        float _1174 = dfdx(_1172);
        float _1176 = dfdy(_1172);
        float _1180 = fast::max(0.5 * length(float2(_1174, _1176)), 9.9999997473787516355514526367188e-05);
        float _1187 = 1.0 - smoothstep(1.0 - _1180, 1.0 + _1180, _1172);
        float _1686;
        if (in.m_348 > 0.0)
        {
            _1686 = _1187 * smoothstep(in.m_348 - _1180, in.m_348 + _1180, _1172);
        }
        else
        {
            _1686 = _1187;
        }
        float4 _1641 = _1685;
        _1641.w = _1685.w * _1686;
        _1713 = _1641;
    }
    else
    {
        _1713 = _1685;
    }
    float4 _1715;
    if ((_884 & 16777216u) != 0u)
    {
        float _1214 = in.m_312.x * in.m_623.x;
        float2 _1217 = float2(_1214, in.m_312.y);
        _1217.y = abs(in.m_312.y);
        float _1266 = (-0.5) * in.m_623.x;
        float _1269 = 0.5 * in.m_623.x;
        float2 _1278 = fast::normalize(float2(in.m_623.x, in.m_623.z - in.m_623.y));
        float _1280 = _1278.y;
        float _1282 = _1278.x;
        float2 _1284 = float2(_1280, -_1282);
        float _1300 = in.m_623.y - ((in.m_623.w * (1.0 - _1280)) / _1282);
        float2 _1301 = float2(_1266 + in.m_623.w, _1300);
        float _1315 = in.m_623.z - ((in.m_239 * (1.0 + _1280)) / _1282);
        float2 _1316 = float2(_1269 - in.m_239, _1315);
        float2 _1318 = float2(_1266, 0.0);
        float2 _1459 = float2(_1266, _1300) - _1318;
        float _1462 = dot(_1459, _1459);
        float _1688;
        if (_1462 > 0.0)
        {
            _1688 = fast::clamp(dot(_1217 - _1318, _1459) / _1462, 0.0, 1.0);
        }
        else
        {
            _1688 = 0.0;
        }
        float2 _1326 = float2(_1269, 0.0);
        float2 _1493 = float2(_1269, _1315) - _1326;
        float _1496 = dot(_1493, _1493);
        float _1689;
        if (_1496 > 0.0)
        {
            _1689 = fast::clamp(dot(_1217 - _1326, _1493) / _1496, 0.0, 1.0);
        }
        else
        {
            _1689 = 0.0;
        }
        float2 _1340 = _1301 - (_1284 * in.m_623.w);
        float2 _1527 = (_1316 - (_1284 * in.m_239)) - _1340;
        float _1530 = dot(_1527, _1527);
        float _1690;
        if (_1530 > 0.0)
        {
            _1690 = fast::clamp(dot(_1217 - _1340, _1527) / _1530, 0.0, 1.0);
        }
        else
        {
            _1690 = 0.0;
        }
        float _1348 = fast::min(fast::min(length(_1217 - (_1318 + (_1459 * _1688))), length(_1217 - (_1326 + (_1493 * _1689)))), length(_1217 - (_1340 + (_1527 * _1690))));
        float2 _1351 = _1217 - _1301;
        bool _1354 = _1351.y >= 0.0;
        bool _1361;
        if (_1354)
        {
            _1361 = dot(_1351, _1278) <= 0.0;
        }
        else
        {
            _1361 = _1354;
        }
        float2 _1364 = _1217 - _1316;
        bool _1367 = _1364.y >= 0.0;
        bool _1374;
        if (_1367)
        {
            _1374 = dot(_1364, _1278) >= 0.0;
        }
        else
        {
            _1374 = _1367;
        }
        float _1693;
        if (_1361)
        {
            _1693 = fast::min(_1348, abs(length(_1351) - in.m_623.w));
        }
        else
        {
            _1693 = _1348;
        }
        float _1698;
        if (_1374)
        {
            _1698 = fast::min(_1693, abs(length(_1364) - in.m_239));
        }
        else
        {
            _1698 = _1693;
        }
        bool _1399 = _1214 >= _1266;
        bool _1406;
        if (_1399)
        {
            _1406 = _1214 <= _1269;
        }
        else
        {
            _1406 = _1399;
        }
        bool _1418;
        if (_1406)
        {
            _1418 = dot(_1217 - float2(_1266, in.m_623.y), _1284) >= 0.0;
        }
        else
        {
            _1418 = _1406;
        }
        bool _1427;
        if (_1361)
        {
            _1427 = length(_1351) > in.m_623.w;
        }
        else
        {
            _1427 = _1361;
        }
        bool _1439;
        if (!_1427)
        {
            bool _1437;
            if (_1374)
            {
                _1437 = length(_1364) > in.m_239;
            }
            else
            {
                _1437 = _1374;
            }
            _1439 = _1437;
        }
        else
        {
            _1439 = _1427;
        }
        float _1700;
        if (_1418 && (!_1439))
        {
            _1700 = -_1698;
        }
        else
        {
            _1700 = _1698;
        }
        float _1228 = fast::max(0.5 * length(float2(dfdx(_1700), dfdy(_1700))), 9.9999997473787516355514526367188e-05);
        float4 _1672 = _1713;
        _1672.w = _1713.w * (1.0 - smoothstep(-_1228, _1228, _1700));
        _1715 = _1672;
    }
    else
    {
        _1715 = _1713;
    }
    out.m_812 = _1715;
    out.m_814 = float4(float((_884 & 134217728u) != 0u), 0.0, 0.0, _1715.w);
    float4 _1718;
    do
    {
        bool _1562 = in.m_75 == 4294967295u;
        bool _1569;
        if (!_1562)
        {
            _1569 = (_884 & 1342177280u) != 0u;
        }
        else
        {
            _1569 = _1562;
        }
        if (_1569)
        {
            _1718 = float4(0.5, 0.5, 0.0, _1715.w);
            break;
        }
        uint _1575 = in.m_75;
        uint _1716;
        if ((_884 & 536870912u) != 0u)
        {
            _1716 = _62._m1;
        }
        else
        {
            _1716 = _62._m0;
        }
        uint _1579 = _1716;
        float4 _1584 = _98[_1575].sample(_107[_1579], in.m_116);
        float2 _1589 = (_1584.xy * 2.0) - float2(1.0);
        float2 _1717;
        if ((_884 & 2147483648u) != 0u)
        {
            _1717 = float2(-_1589.y, _1589.x);
        }
        else
        {
            _1717 = _1589;
        }
        _1718 = float4((((in.m_142.xy * _1717.x) + (in.m_142.zw * _1717.y)) * 0.5) + float2(0.5), 1.0, _1715.w);
        break;
    } while(false);
    out.m_823 = _1718;
    return out;
}

