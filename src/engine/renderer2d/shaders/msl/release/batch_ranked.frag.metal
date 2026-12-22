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

struct _98;
struct _96;

struct _9
{
    float2 _m0;
    float _m1;
    float _m2;
    float2 _m3;
    float _m4;
    float _m5;
    float _m6;
    float _m7;
    uint _m8;
    uint _m9;
};

struct _95
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
    device _98* _m3;
};

struct _96
{
    float2 _m0;
    float _m1;
    float _m2;
    float2 _m3;
    float _m4;
    float _m5;
    float _m6;
    float _m7;
    uint _m8;
    uint _m9;
};

struct _98
{
    _96 _m0[1];
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_122 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_132 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _223 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_799 [[color(0)]];
    float4 m_826 [[color(1)]];
    float4 m_831 [[color(2)]];
};

struct main0_in
{
    float2 m_112 [[user(locn0)]];
    uint m_123 [[user(locn1)]];
    float4 m_703 [[user(locn2)]];
    uint m_86 [[user(locn3)]];
    float m_199 [[user(locn6), flat]];
    float2 m_272 [[user(locn7)]];
    float m_309 [[user(locn8), flat]];
    uint m_621 [[user(locn9)]];
    float4 m_585 [[user(locn10), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _95& _100 [[buffer(2)]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _122 {spvDescriptorSet0.m_122};
    spvDescriptorArray<sampler> _132 {spvDescriptorSet1.m_132};

    spvUnsafeArray<float2, 4> _1046 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _1047 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _900;
    float4 _1658;
    do
    {
        _900 = in.m_86;
        if ((_900 & 33554432u) != 0u)
        {
            float4 _1657;
            do
            {
                int2 _956 = int2(floor(in.m_112));
                uint _958 = in.m_621;
                float _972 = floor((_122[_958].read(uint2(_956), 0).x * 255.0) + 0.5);
                bool _975 = _972 < in.m_199;
                bool _982;
                if (!_975)
                {
                    _982 = _972 > in.m_309;
                }
                else
                {
                    _982 = _975;
                }
                if (_982)
                {
                    _1657 = float4(0.0);
                    break;
                }
                uint _986 = in.m_123;
                float4 _996 = _122[_986].read(uint2(_956), 0);
                float _998 = _996.w;
                float4 _1656;
                if (_998 > 0.0)
                {
                    _1656 = float4(_996.xyz / float3(_998), _998);
                }
                else
                {
                    _1656 = float4(0.0);
                }
                _1657 = _1656;
                break;
            } while(false);
            _1658 = _1657;
            break;
        }
        if ((_900 & 1073741824u) != 0u)
        {
            _1658 = in.m_703;
            break;
        }
        uint _1652;
        if ((_900 & 536870912u) != 0u)
        {
            _1652 = _100._m1;
        }
        else
        {
            _1652 = _100._m0;
        }
        if ((_900 & 268435456u) != 0u)
        {
            _1046 = _223;
            _1047 = _223;
            float _1655;
            do
            {
                float2 _1053 = dfdx(in.m_112);
                float2 _1055 = dfdy(in.m_112);
                uint _1057 = in.m_123;
                uint _1061 = _1652;
                float2 _1067 = float2(int2(_122[_1057].get_width(), _122[_1057].get_height()));
                float _1076 = fast::max(length(_1053 * _1067), length(_1055 * _1067));
                if (_1076 <= 1.0)
                {
                    float4 _1090 = _122[_1057].sample(_132[_1061], in.m_112);
                    float _1091 = _1090.x;
                    float _1099 = fast::max(0.5 * length(float2(dfdx(_1091), dfdy(_1091))), 9.9999997473787516355514526367188e-05);
                    _1655 = smoothstep(0.5 - _1099, 0.5 + _1099, _1091);
                    break;
                }
                float2 _1108 = _1053 * 0.5;
                float2 _1110 = _1055 * 0.5;
                float _1115 = fast::min((0.5 * _1076) / in.m_199, 1.0);
                float _1654;
                _1654 = 0.0;
                for (int _1653 = 0; _1653 < 4; )
                {
                    _1654 += fast::clamp(((_122[_1057].sample(_132[_1061], (in.m_112 + (((_1108 * _1046[_1653].x) + (_1110 * _1047[_1653].y)) * 0.5)), gradient2d(_1108, _1110)).x - 0.5) / _1115) + 0.5, 0.0, 1.0);
                    _1653++;
                    continue;
                }
                _1655 = 0.25 * _1654;
                break;
            } while(false);
            _1658 = float4(in.m_703.xyz, in.m_703.w * _1655);
            break;
        }
        uint _930 = in.m_123;
        uint _934 = _1652;
        _1658 = _122[_930].sample(_132[_934], in.m_112) * in.m_703;
        break;
    } while(false);
    float4 _1686;
    if ((_900 & 67108864u) != 0u)
    {
        float _1188 = length(float2(in.m_272.x, in.m_272.y / fast::max(mix(1.0, in.m_199, in.m_272.x + 0.5) / fast::max(1.0, in.m_199), 9.9999997473787516355514526367188e-05)) * 2.0);
        float _1190 = dfdx(_1188);
        float _1192 = dfdy(_1188);
        float _1196 = fast::max(0.5 * length(float2(_1190, _1192)), 9.9999997473787516355514526367188e-05);
        float _1203 = 1.0 - smoothstep(1.0 - _1196, 1.0 + _1196, _1188);
        float _1659;
        if (in.m_309 > 0.0)
        {
            _1659 = _1203 * smoothstep(in.m_309 - _1196, in.m_309 + _1196, _1188);
        }
        else
        {
            _1659 = _1203;
        }
        float4 _1612 = _1658;
        _1612.w = _1658.w * _1659;
        _1686 = _1612;
    }
    else
    {
        _1686 = _1658;
    }
    float4 _1688;
    if ((_900 & 16777216u) != 0u)
    {
        float _1230 = in.m_272.x * in.m_585.x;
        float2 _1233 = float2(_1230, in.m_272.y);
        _1233.y = abs(in.m_272.y);
        float _1282 = (-0.5) * in.m_585.x;
        float _1285 = 0.5 * in.m_585.x;
        float2 _1294 = fast::normalize(float2(in.m_585.x, in.m_585.z - in.m_585.y));
        float _1296 = _1294.y;
        float _1298 = _1294.x;
        float2 _1300 = float2(_1296, -_1298);
        float _1316 = in.m_585.y - ((in.m_585.w * (1.0 - _1296)) / _1298);
        float2 _1317 = float2(_1282 + in.m_585.w, _1316);
        float _1331 = in.m_585.z - ((in.m_199 * (1.0 + _1296)) / _1298);
        float2 _1332 = float2(_1285 - in.m_199, _1331);
        float2 _1334 = float2(_1282, 0.0);
        float2 _1475 = float2(_1282, _1316) - _1334;
        float _1478 = dot(_1475, _1475);
        float _1661;
        if (_1478 > 0.0)
        {
            _1661 = fast::clamp(dot(_1233 - _1334, _1475) / _1478, 0.0, 1.0);
        }
        else
        {
            _1661 = 0.0;
        }
        float2 _1342 = float2(_1285, 0.0);
        float2 _1509 = float2(_1285, _1331) - _1342;
        float _1512 = dot(_1509, _1509);
        float _1662;
        if (_1512 > 0.0)
        {
            _1662 = fast::clamp(dot(_1233 - _1342, _1509) / _1512, 0.0, 1.0);
        }
        else
        {
            _1662 = 0.0;
        }
        float2 _1356 = _1317 - (_1300 * in.m_585.w);
        float2 _1543 = (_1332 - (_1300 * in.m_199)) - _1356;
        float _1546 = dot(_1543, _1543);
        float _1663;
        if (_1546 > 0.0)
        {
            _1663 = fast::clamp(dot(_1233 - _1356, _1543) / _1546, 0.0, 1.0);
        }
        else
        {
            _1663 = 0.0;
        }
        float _1364 = fast::min(fast::min(length(_1233 - (_1334 + (_1475 * _1661))), length(_1233 - (_1342 + (_1509 * _1662)))), length(_1233 - (_1356 + (_1543 * _1663))));
        float2 _1367 = _1233 - _1317;
        bool _1370 = _1367.y >= 0.0;
        bool _1377;
        if (_1370)
        {
            _1377 = dot(_1367, _1294) <= 0.0;
        }
        else
        {
            _1377 = _1370;
        }
        float2 _1380 = _1233 - _1332;
        bool _1383 = _1380.y >= 0.0;
        bool _1390;
        if (_1383)
        {
            _1390 = dot(_1380, _1294) >= 0.0;
        }
        else
        {
            _1390 = _1383;
        }
        float _1666;
        if (_1377)
        {
            _1666 = fast::min(_1364, abs(length(_1367) - in.m_585.w));
        }
        else
        {
            _1666 = _1364;
        }
        float _1671;
        if (_1390)
        {
            _1671 = fast::min(_1666, abs(length(_1380) - in.m_199));
        }
        else
        {
            _1671 = _1666;
        }
        bool _1415 = _1230 >= _1282;
        bool _1422;
        if (_1415)
        {
            _1422 = _1230 <= _1285;
        }
        else
        {
            _1422 = _1415;
        }
        bool _1434;
        if (_1422)
        {
            _1434 = dot(_1233 - float2(_1282, in.m_585.y), _1300) >= 0.0;
        }
        else
        {
            _1434 = _1422;
        }
        bool _1443;
        if (_1377)
        {
            _1443 = length(_1367) > in.m_585.w;
        }
        else
        {
            _1443 = _1377;
        }
        bool _1455;
        if (!_1443)
        {
            bool _1453;
            if (_1390)
            {
                _1453 = length(_1380) > in.m_199;
            }
            else
            {
                _1453 = _1390;
            }
            _1455 = _1453;
        }
        else
        {
            _1455 = _1443;
        }
        float _1673;
        if (_1434 && (!_1455))
        {
            _1673 = -_1671;
        }
        else
        {
            _1673 = _1671;
        }
        float _1244 = fast::max(0.5 * length(float2(dfdx(_1673), dfdy(_1673))), 9.9999997473787516355514526367188e-05);
        float4 _1643 = _1686;
        _1643.w = _1686.w * (1.0 - smoothstep(-_1244, _1244, _1673));
        _1688 = _1643;
    }
    else
    {
        _1688 = _1686;
    }
    uint _778 = in.m_621 >> uint(8);
    _9 _784;
    _784._m0 = _100._m3->_m0[_778]._m0;
    _784._m1 = _100._m3->_m0[_778]._m1;
    _784._m2 = _100._m3->_m0[_778]._m2;
    _784._m3 = _100._m3->_m0[_778]._m3;
    _784._m4 = _100._m3->_m0[_778]._m4;
    _784._m5 = _100._m3->_m0[_778]._m5;
    _784._m6 = _100._m3->_m0[_778]._m6;
    _784._m7 = _100._m3->_m0[_778]._m7;
    _784._m8 = _100._m3->_m0[_778]._m8;
    _784._m9 = _100._m3->_m0[_778]._m9;
    float _1689;
    do
    {
        if ((_784._m8 & 1u) == 0u)
        {
            _1689 = _784._m1;
            break;
        }
        _1689 = mix(1.0, _784._m1, fast::clamp(length(gl_FragCoord.xy - _784._m0) / _784._m2, 0.0, 1.0));
        break;
    } while(false);
    float3 _791 = _1688.xyz * _1689;
    float4 _1645 = _1688;
    _1645.x = _791.x;
    _1645.y = _791.y;
    _1645.z = _791.z;
    out.m_799 = _1645;
    float _806 = float(in.m_621 & 255u) * 0.0039215688593685626983642578125;
    float _1691;
    if (in.m_703.w > 0.0)
    {
        _1691 = _1688.w / in.m_703.w;
    }
    else
    {
        _1691 = 0.0;
    }
    bool _825 = _1688.w >= 0.0039215688593685626983642578125;
    out.m_826 = float4(_806, 0.0, 0.0, float(_825));
    out.m_831 = float4(_806, 0.0, 0.0, float(_825 && (_1691 >= 0.5)));
    return out;
}

