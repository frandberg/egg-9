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

struct _92;
struct _90;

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

struct _89
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
    device _92* _m3;
};

struct _90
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

struct _92
{
    _90 _m0[1];
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_116 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_126 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _217 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_671 [[color(0)]];
    float4 m_699 [[color(1)]];
    float4 m_704 [[color(2)]];
};

struct main0_in
{
    float2 m_106 [[user(locn0)]];
    uint m_117 [[user(locn1)]];
    float4 m_575 [[user(locn2)]];
    uint m_80 [[user(locn3)]];
    float m_193 [[user(locn6), flat]];
    float2 m_266 [[user(locn7)]];
    float m_302 [[user(locn8), flat]];
    uint m_493 [[user(locn9)]];
    float4 m_457 [[user(locn10), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _89& _94 [[buffer(2)]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _116 {spvDescriptorSet0.m_116};
    spvDescriptorArray<sampler> _126 {spvDescriptorSet1.m_126};

    spvUnsafeArray<float2, 4> _924 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _925 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _778;
    float4 _1348;
    do
    {
        _778 = in.m_80;
        if ((_778 & 33554432u) != 0u)
        {
            float4 _1347;
            do
            {
                int2 _834 = int2(floor(in.m_106));
                uint _836 = in.m_493;
                float _850 = floor((_116[_836].read(uint2(_834), 0).x * 255.0) + 0.5);
                bool _853 = _850 < in.m_193;
                bool _860;
                if (!_853)
                {
                    _860 = _850 > in.m_302;
                }
                else
                {
                    _860 = _853;
                }
                if (_860)
                {
                    _1347 = float4(0.0);
                    break;
                }
                uint _864 = in.m_117;
                float4 _874 = _116[_864].read(uint2(_834), 0);
                float _876 = _874.w;
                float4 _1346;
                if (_876 > 0.0)
                {
                    _1346 = float4(_874.xyz / float3(_876), _876);
                }
                else
                {
                    _1346 = float4(0.0);
                }
                _1347 = _1346;
                break;
            } while(false);
            _1348 = _1347;
            break;
        }
        if ((_778 & 1073741824u) != 0u)
        {
            _1348 = in.m_575;
            break;
        }
        uint _1342;
        if ((_778 & 536870912u) != 0u)
        {
            _1342 = _94._m1;
        }
        else
        {
            _1342 = _94._m0;
        }
        if ((_778 & 268435456u) != 0u)
        {
            _924 = _217;
            _925 = _217;
            float _1345;
            do
            {
                float2 _931 = dfdx(in.m_106);
                float2 _933 = dfdy(in.m_106);
                uint _935 = in.m_117;
                uint _939 = _1342;
                float2 _945 = float2(int2(_116[_935].get_width(), _116[_935].get_height()));
                float _954 = fast::max(length(_931 * _945), length(_933 * _945));
                if (_954 <= 1.0)
                {
                    float4 _968 = _116[_935].sample(_126[_939], in.m_106);
                    float _969 = _968.x;
                    float _977 = fast::max(0.5 * length(float2(dfdx(_969), dfdy(_969))), 9.9999997473787516355514526367188e-05);
                    _1345 = smoothstep(0.5 - _977, 0.5 + _977, _969);
                    break;
                }
                float2 _986 = _931 * 0.5;
                float2 _988 = _933 * 0.5;
                float _993 = fast::min((0.5 * _954) / in.m_193, 1.0);
                float _1344;
                _1344 = 0.0;
                for (int _1343 = 0; _1343 < 4; )
                {
                    _1344 += fast::clamp(((_116[_935].sample(_126[_939], (in.m_106 + (((_986 * _924[_1343].x) + (_988 * _925[_1343].y)) * 0.5)), gradient2d(_986, _988)).x - 0.5) / _993) + 0.5, 0.0, 1.0);
                    _1343++;
                    continue;
                }
                _1345 = 0.25 * _1344;
                break;
            } while(false);
            _1348 = float4(in.m_575.xyz, in.m_575.w * _1345);
            break;
        }
        uint _808 = in.m_117;
        uint _812 = _1342;
        _1348 = _116[_808].sample(_126[_812], in.m_106) * in.m_575;
        break;
    } while(false);
    float4 _1356;
    if ((_778 & 67108864u) != 0u)
    {
        float _1065 = length(float2(in.m_266.x, in.m_266.y / (mix(1.0, in.m_193, in.m_266.x + 0.5) / fast::max(1.0, in.m_193))) * 2.0);
        float _1067 = dfdx(_1065);
        float _1069 = dfdy(_1065);
        float _1073 = fast::max(0.5 * length(float2(_1067, _1069)), 9.9999997473787516355514526367188e-05);
        float _1080 = 1.0 - smoothstep(1.0 - _1073, 1.0 + _1073, _1065);
        float _1349;
        if (in.m_302 > 0.0)
        {
            _1349 = _1080 * smoothstep(in.m_302 - _1073, in.m_302 + _1073, _1065);
        }
        else
        {
            _1349 = _1080;
        }
        float4 _1304 = _1348;
        _1304.w = _1348.w * _1349;
        _1356 = _1304;
    }
    else
    {
        _1356 = _1348;
    }
    float4 _1358;
    if ((_778 & 16777216u) != 0u)
    {
        float _1107 = in.m_266.x * in.m_457.x;
        float2 _1110 = float2(_1107, in.m_266.y);
        float _1353;
        do
        {
            float _1143 = abs(in.m_266.y);
            _1110.y = _1143;
            float _1147 = (-0.5) * in.m_457.x;
            float _1150 = 0.5 * in.m_457.x;
            float2 _1159 = fast::normalize(float2(in.m_457.x, in.m_457.z - in.m_457.y));
            float _1169 = _1159.y;
            float _1173 = _1159.x;
            float2 _1194 = _1110 - float2(_1147 + in.m_457.w, in.m_457.y - ((in.m_457.w * (1.0 - _1169)) / _1173));
            bool _1197 = _1194.y >= 0.0;
            bool _1204;
            if (_1197)
            {
                _1204 = dot(_1194, _1159) <= 0.0;
            }
            else
            {
                _1204 = _1197;
            }
            if (_1204)
            {
                _1353 = length(_1194) - in.m_457.w;
                break;
            }
            float2 _1214 = _1110 - float2(_1150 - in.m_193, in.m_457.z - ((in.m_193 * (1.0 + _1169)) / _1173));
            bool _1217 = _1214.y >= 0.0;
            bool _1224;
            if (_1217)
            {
                _1224 = dot(_1214, _1159) >= 0.0;
            }
            else
            {
                _1224 = _1217;
            }
            if (_1224)
            {
                _1353 = length(_1214) - in.m_193;
                break;
            }
            _1353 = fast::max(fast::max(_1147 - _1107, _1107 - _1150), -((_1169 * (_1107 - _1147)) - (_1173 * (_1143 - in.m_457.y))));
            break;
        } while(false);
        float _1121 = fast::max(0.5 * length(float2(dfdx(_1353), dfdy(_1353))), 9.9999997473787516355514526367188e-05);
        float4 _1333 = _1356;
        _1333.w = _1356.w * (1.0 - smoothstep(-_1121, _1121, _1353));
        _1358 = _1333;
    }
    else
    {
        _1358 = _1356;
    }
    uint _650 = in.m_493 >> uint(8);
    _9 _656;
    _656._m0 = _94._m3->_m0[_650]._m0;
    _656._m1 = _94._m3->_m0[_650]._m1;
    _656._m2 = _94._m3->_m0[_650]._m2;
    _656._m3 = _94._m3->_m0[_650]._m3;
    _656._m4 = _94._m3->_m0[_650]._m4;
    _656._m5 = _94._m3->_m0[_650]._m5;
    _656._m6 = _94._m3->_m0[_650]._m6;
    _656._m7 = _94._m3->_m0[_650]._m7;
    _656._m8 = _94._m3->_m0[_650]._m8;
    _656._m9 = _94._m3->_m0[_650]._m9;
    float _1359;
    do
    {
        if ((_656._m8 & 1u) == 0u)
        {
            _1359 = _656._m1;
            break;
        }
        _1359 = mix(1.0, _656._m1, fast::clamp(length(gl_FragCoord.xy - _656._m0) / _656._m2, 0.0, 1.0));
        break;
    } while(false);
    float3 _663 = _1358.xyz * _1359;
    float4 _1335 = _1358;
    _1335.x = _663.x;
    _1335.y = _663.y;
    _1335.z = _663.z;
    out.m_671 = _1335;
    float _678 = float(in.m_493 & 255u) * 0.0039215688593685626983642578125;
    float _1361;
    if (in.m_575.w > 0.0)
    {
        _1361 = _1358.w / in.m_575.w;
    }
    else
    {
        _1361 = 0.0;
    }
    bool _698 = _1358.w >= 0.0039215688593685626983642578125;
    out.m_699 = float4(_678, 0.0, 0.0, float(_698));
    out.m_704 = float4(_678, 0.0, 0.0, float(_698 && (_1361 >= 0.5)));
    return out;
}

