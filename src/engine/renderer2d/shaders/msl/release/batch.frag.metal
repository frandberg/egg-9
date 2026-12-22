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

struct _77
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_136 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_146 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _238 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_663 [[color(0)]];
};

struct main0_in
{
    float2 m_126 [[user(locn0)]];
    uint m_137 [[user(locn1)]];
    float4 m_594 [[user(locn2)]];
    uint m_106 [[user(locn3)]];
    float m_214 [[user(locn6), flat]];
    float2 m_287 [[user(locn7)]];
    float m_323 [[user(locn8), flat]];
    uint m_513 [[user(locn9)]];
    float4 m_477 [[user(locn10), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _77& _79 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _136 {spvDescriptorSet0.m_136};
    spvDescriptorArray<sampler> _146 {spvDescriptorSet1.m_146};

    spvUnsafeArray<float2, 4> _875 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _876 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _729;
    float4 _1296;
    do
    {
        _729 = in.m_106;
        if ((_729 & 33554432u) != 0u)
        {
            float4 _1295;
            do
            {
                int2 _785 = int2(floor(in.m_126));
                uint _787 = in.m_513;
                float _801 = floor((_136[_787].read(uint2(_785), 0).x * 255.0) + 0.5);
                bool _804 = _801 < in.m_214;
                bool _811;
                if (!_804)
                {
                    _811 = _801 > in.m_323;
                }
                else
                {
                    _811 = _804;
                }
                if (_811)
                {
                    _1295 = float4(0.0);
                    break;
                }
                uint _815 = in.m_137;
                float4 _825 = _136[_815].read(uint2(_785), 0);
                float _827 = _825.w;
                float4 _1294;
                if (_827 > 0.0)
                {
                    _1294 = float4(_825.xyz / float3(_827), _827);
                }
                else
                {
                    _1294 = float4(0.0);
                }
                _1295 = _1294;
                break;
            } while(false);
            _1296 = _1295;
            break;
        }
        if ((_729 & 1073741824u) != 0u)
        {
            _1296 = in.m_594;
            break;
        }
        uint _1290;
        if ((_729 & 536870912u) != 0u)
        {
            _1290 = _79._m1;
        }
        else
        {
            _1290 = _79._m0;
        }
        if ((_729 & 268435456u) != 0u)
        {
            _875 = _238;
            _876 = _238;
            float _1293;
            do
            {
                float2 _882 = dfdx(in.m_126);
                float2 _884 = dfdy(in.m_126);
                uint _886 = in.m_137;
                uint _890 = _1290;
                float2 _896 = float2(int2(_136[_886].get_width(), _136[_886].get_height()));
                float _905 = fast::max(length(_882 * _896), length(_884 * _896));
                if (_905 <= 1.0)
                {
                    float4 _919 = _136[_886].sample(_146[_890], in.m_126);
                    float _920 = _919.x;
                    float _928 = fast::max(0.5 * length(float2(dfdx(_920), dfdy(_920))), 9.9999997473787516355514526367188e-05);
                    _1293 = smoothstep(0.5 - _928, 0.5 + _928, _920);
                    break;
                }
                float2 _937 = _882 * 0.5;
                float2 _939 = _884 * 0.5;
                float _944 = fast::min((0.5 * _905) / in.m_214, 1.0);
                float _1292;
                _1292 = 0.0;
                for (int _1291 = 0; _1291 < 4; )
                {
                    _1292 += fast::clamp(((_136[_886].sample(_146[_890], (in.m_126 + (((_937 * _875[_1291].x) + (_939 * _876[_1291].y)) * 0.5)), gradient2d(_937, _939)).x - 0.5) / _944) + 0.5, 0.0, 1.0);
                    _1291++;
                    continue;
                }
                _1293 = 0.25 * _1292;
                break;
            } while(false);
            _1296 = float4(in.m_594.xyz, in.m_594.w * _1293);
            break;
        }
        uint _759 = in.m_137;
        uint _763 = _1290;
        _1296 = _136[_759].sample(_146[_763], in.m_126) * in.m_594;
        break;
    } while(false);
    float4 _1304;
    if ((_729 & 67108864u) != 0u)
    {
        float _1016 = length(float2(in.m_287.x, in.m_287.y / (mix(1.0, in.m_214, in.m_287.x + 0.5) / fast::max(1.0, in.m_214))) * 2.0);
        float _1018 = dfdx(_1016);
        float _1020 = dfdy(_1016);
        float _1024 = fast::max(0.5 * length(float2(_1018, _1020)), 9.9999997473787516355514526367188e-05);
        float _1031 = 1.0 - smoothstep(1.0 - _1024, 1.0 + _1024, _1016);
        float _1297;
        if (in.m_323 > 0.0)
        {
            _1297 = _1031 * smoothstep(in.m_323 - _1024, in.m_323 + _1024, _1016);
        }
        else
        {
            _1297 = _1031;
        }
        float4 _1254 = _1296;
        _1254.w = _1296.w * _1297;
        _1304 = _1254;
    }
    else
    {
        _1304 = _1296;
    }
    float4 _1306;
    if ((_729 & 16777216u) != 0u)
    {
        float _1058 = in.m_287.x * in.m_477.x;
        float2 _1061 = float2(_1058, in.m_287.y);
        float _1301;
        do
        {
            float _1094 = abs(in.m_287.y);
            _1061.y = _1094;
            float _1098 = (-0.5) * in.m_477.x;
            float _1101 = 0.5 * in.m_477.x;
            float2 _1110 = fast::normalize(float2(in.m_477.x, in.m_477.z - in.m_477.y));
            float _1120 = _1110.y;
            float _1124 = _1110.x;
            float2 _1145 = _1061 - float2(_1098 + in.m_477.w, in.m_477.y - ((in.m_477.w * (1.0 - _1120)) / _1124));
            bool _1148 = _1145.y >= 0.0;
            bool _1155;
            if (_1148)
            {
                _1155 = dot(_1145, _1110) <= 0.0;
            }
            else
            {
                _1155 = _1148;
            }
            if (_1155)
            {
                _1301 = length(_1145) - in.m_477.w;
                break;
            }
            float2 _1165 = _1061 - float2(_1101 - in.m_214, in.m_477.z - ((in.m_214 * (1.0 + _1120)) / _1124));
            bool _1168 = _1165.y >= 0.0;
            bool _1175;
            if (_1168)
            {
                _1175 = dot(_1165, _1110) >= 0.0;
            }
            else
            {
                _1175 = _1168;
            }
            if (_1175)
            {
                _1301 = length(_1165) - in.m_214;
                break;
            }
            _1301 = fast::max(fast::max(_1098 - _1058, _1058 - _1101), -((_1120 * (_1058 - _1098)) - (_1124 * (_1094 - in.m_477.y))));
            break;
        } while(false);
        float _1072 = fast::max(0.5 * length(float2(dfdx(_1301), dfdy(_1301))), 9.9999997473787516355514526367188e-05);
        float4 _1283 = _1304;
        _1283.w = _1304.w * (1.0 - smoothstep(-_1072, _1072, _1301));
        _1306 = _1283;
    }
    else
    {
        _1306 = _1304;
    }
    float4 _1307;
    if (_79._m2 != 0u)
    {
        float3 _1248 = mix(_1306.xyz * 12.9200000762939453125, (powr(fast::max(_1306.xyz, float3(0.0)), float3(0.4166666567325592041015625)) * 1.05499994754791259765625) - float3(0.054999999701976776123046875), step(float3(0.003130800090730190277099609375), _1306.xyz));
        float4 _1285 = _1306;
        _1285.x = _1248.x;
        _1285.y = _1248.y;
        _1285.z = _1248.z;
        _1307 = _1285;
    }
    else
    {
        _1307 = _1306;
    }
    out.m_663 = _1307;
    return out;
}

