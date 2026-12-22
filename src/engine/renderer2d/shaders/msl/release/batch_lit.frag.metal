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

struct _54
{
    char _m0_pad[72];
    uint _m0;
    uint _m1;
    uint _m2;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_92 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_101 [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _257 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 m_684 [[color(0)]];
    float4 m_686 [[color(1)]];
    float4 m_695 [[color(2)]];
};

struct main0_in
{
    float2 m_110 [[user(locn0)]];
    uint m_165 [[user(locn1)]];
    float4 m_613 [[user(locn2)]];
    uint m_44 [[user(locn3)]];
    uint m_69 [[user(locn4)]];
    float4 m_136 [[user(locn5), flat]];
    float m_233 [[user(locn6), flat]];
    float2 m_306 [[user(locn7)]];
    float m_341 [[user(locn8), flat]];
    uint m_531 [[user(locn9)]];
    float4 m_495 [[user(locn10), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _54& _56 [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> _92 {spvDescriptorSet0.m_92};
    spvDescriptorArray<sampler> _101 {spvDescriptorSet1.m_101};

    spvUnsafeArray<float2, 4> _908 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    spvUnsafeArray<float2, 4> _909 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });
    main0_out out = {};
    uint _762;
    float4 _1375;
    do
    {
        _762 = in.m_44;
        if ((_762 & 33554432u) != 0u)
        {
            float4 _1374;
            do
            {
                int2 _818 = int2(floor(in.m_110));
                uint _820 = in.m_531;
                float _834 = floor((_92[_820].read(uint2(_818), 0).x * 255.0) + 0.5);
                bool _837 = _834 < in.m_233;
                bool _844;
                if (!_837)
                {
                    _844 = _834 > in.m_341;
                }
                else
                {
                    _844 = _837;
                }
                if (_844)
                {
                    _1374 = float4(0.0);
                    break;
                }
                uint _848 = in.m_165;
                float4 _858 = _92[_848].read(uint2(_818), 0);
                float _860 = _858.w;
                float4 _1373;
                if (_860 > 0.0)
                {
                    _1373 = float4(_858.xyz / float3(_860), _860);
                }
                else
                {
                    _1373 = float4(0.0);
                }
                _1374 = _1373;
                break;
            } while(false);
            _1375 = _1374;
            break;
        }
        if ((_762 & 1073741824u) != 0u)
        {
            _1375 = in.m_613;
            break;
        }
        uint _1369;
        if ((_762 & 536870912u) != 0u)
        {
            _1369 = _56._m1;
        }
        else
        {
            _1369 = _56._m0;
        }
        if ((_762 & 268435456u) != 0u)
        {
            _908 = _257;
            _909 = _257;
            float _1372;
            do
            {
                float2 _915 = dfdx(in.m_110);
                float2 _917 = dfdy(in.m_110);
                uint _919 = in.m_165;
                uint _923 = _1369;
                float2 _929 = float2(int2(_92[_919].get_width(), _92[_919].get_height()));
                float _938 = fast::max(length(_915 * _929), length(_917 * _929));
                if (_938 <= 1.0)
                {
                    float4 _952 = _92[_919].sample(_101[_923], in.m_110);
                    float _953 = _952.x;
                    float _961 = fast::max(0.5 * length(float2(dfdx(_953), dfdy(_953))), 9.9999997473787516355514526367188e-05);
                    _1372 = smoothstep(0.5 - _961, 0.5 + _961, _953);
                    break;
                }
                float2 _970 = _915 * 0.5;
                float2 _972 = _917 * 0.5;
                float _977 = fast::min((0.5 * _938) / in.m_233, 1.0);
                float _1371;
                _1371 = 0.0;
                for (int _1370 = 0; _1370 < 4; )
                {
                    _1371 += fast::clamp(((_92[_919].sample(_101[_923], (in.m_110 + (((_970 * _908[_1370].x) + (_972 * _909[_1370].y)) * 0.5)), gradient2d(_970, _972)).x - 0.5) / _977) + 0.5, 0.0, 1.0);
                    _1370++;
                    continue;
                }
                _1372 = 0.25 * _1371;
                break;
            } while(false);
            _1375 = float4(in.m_613.xyz, in.m_613.w * _1372);
            break;
        }
        uint _792 = in.m_165;
        uint _796 = _1369;
        _1375 = _92[_792].sample(_101[_796], in.m_110) * in.m_613;
        break;
    } while(false);
    float4 _1383;
    if ((_762 & 67108864u) != 0u)
    {
        float _1049 = length(float2(in.m_306.x, in.m_306.y / (mix(1.0, in.m_233, in.m_306.x + 0.5) / fast::max(1.0, in.m_233))) * 2.0);
        float _1051 = dfdx(_1049);
        float _1053 = dfdy(_1049);
        float _1057 = fast::max(0.5 * length(float2(_1051, _1053)), 9.9999997473787516355514526367188e-05);
        float _1064 = 1.0 - smoothstep(1.0 - _1057, 1.0 + _1057, _1049);
        float _1376;
        if (in.m_341 > 0.0)
        {
            _1376 = _1064 * smoothstep(in.m_341 - _1057, in.m_341 + _1057, _1049);
        }
        else
        {
            _1376 = _1064;
        }
        float4 _1333 = _1375;
        _1333.w = _1375.w * _1376;
        _1383 = _1333;
    }
    else
    {
        _1383 = _1375;
    }
    float4 _1385;
    if ((_762 & 16777216u) != 0u)
    {
        float _1091 = in.m_306.x * in.m_495.x;
        float2 _1094 = float2(_1091, in.m_306.y);
        float _1380;
        do
        {
            float _1127 = abs(in.m_306.y);
            _1094.y = _1127;
            float _1131 = (-0.5) * in.m_495.x;
            float _1134 = 0.5 * in.m_495.x;
            float2 _1143 = fast::normalize(float2(in.m_495.x, in.m_495.z - in.m_495.y));
            float _1153 = _1143.y;
            float _1157 = _1143.x;
            float2 _1178 = _1094 - float2(_1131 + in.m_495.w, in.m_495.y - ((in.m_495.w * (1.0 - _1153)) / _1157));
            bool _1181 = _1178.y >= 0.0;
            bool _1188;
            if (_1181)
            {
                _1188 = dot(_1178, _1143) <= 0.0;
            }
            else
            {
                _1188 = _1181;
            }
            if (_1188)
            {
                _1380 = length(_1178) - in.m_495.w;
                break;
            }
            float2 _1198 = _1094 - float2(_1134 - in.m_233, in.m_495.z - ((in.m_233 * (1.0 + _1153)) / _1157));
            bool _1201 = _1198.y >= 0.0;
            bool _1208;
            if (_1201)
            {
                _1208 = dot(_1198, _1143) >= 0.0;
            }
            else
            {
                _1208 = _1201;
            }
            if (_1208)
            {
                _1380 = length(_1198) - in.m_233;
                break;
            }
            _1380 = fast::max(fast::max(_1131 - _1091, _1091 - _1134), -((_1153 * (_1091 - _1131)) - (_1157 * (_1127 - in.m_495.y))));
            break;
        } while(false);
        float _1105 = fast::max(0.5 * length(float2(dfdx(_1380), dfdy(_1380))), 9.9999997473787516355514526367188e-05);
        float4 _1362 = _1383;
        _1362.w = _1383.w * (1.0 - smoothstep(-_1105, _1105, _1380));
        _1385 = _1362;
    }
    else
    {
        _1385 = _1383;
    }
    out.m_684 = _1385;
    out.m_686 = float4(float((_762 & 134217728u) != 0u), 0.0, 0.0, _1385.w);
    float4 _1388;
    do
    {
        bool _1254 = in.m_69 == 4294967295u;
        bool _1261;
        if (!_1254)
        {
            _1261 = (_762 & 1342177280u) != 0u;
        }
        else
        {
            _1261 = _1254;
        }
        if (_1261)
        {
            _1388 = float4(0.5, 0.5, 0.0, _1385.w);
            break;
        }
        uint _1267 = in.m_69;
        uint _1386;
        if ((_762 & 536870912u) != 0u)
        {
            _1386 = _56._m1;
        }
        else
        {
            _1386 = _56._m0;
        }
        uint _1271 = _1386;
        float4 _1276 = _92[_1267].sample(_101[_1271], in.m_110);
        float2 _1281 = (_1276.xy * 2.0) - float2(1.0);
        float2 _1387;
        if ((_762 & 2147483648u) != 0u)
        {
            _1387 = float2(-_1281.y, _1281.x);
        }
        else
        {
            _1387 = _1281;
        }
        _1388 = float4((((in.m_136.xy * _1387.x) + (in.m_136.zw * _1387.y)) * 0.5) + float2(0.5), 1.0, _1385.w);
        break;
    } while(false);
    out.m_695 = _1388;
    return out;
}

