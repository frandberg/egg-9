#pragma clang diagnostic ignored "-Wmissing-prototypes"

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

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

struct _96;
struct _99;
struct _97;
struct _94;

struct _32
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

struct _52
{
    int4 _m0;
    float4 _m1;
    float4 _m2;
    float2 _m3;
    float _m4;
    float _m5;
    float _m6;
    float _m7;
    uint _m8;
    uint _m9;
};

struct _93
{
    float2 _m0;
    device _96* _m1;
    device _99* _m2;
    uint _m3;
    uint _m4;
    uint _m5;
    uint _m6;
};

struct _94
{
    int4 _m0;
    float4 _m1;
    float4 _m2;
    float2 _m3;
    float _m4;
    float _m5;
    float _m6;
    float _m7;
    uint _m8;
    uint _m9;
};

struct _96
{
    _94 _m0[1];
};

struct _97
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

struct _99
{
    _97 _m0[1];
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_90 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_112 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_509 [[color(0)]];
};

struct main0_in
{
    uint m_236 [[user(locn0)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _93& _101 [[buffer(2)]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _90 {spvDescriptorSet0.m_90};
    spvDescriptorArray<sampler> _112 {spvDescriptorSet1.m_112};

    main0_out out = {};
    int2 _574;
    bool _576;
    _52 _241;
    _241._m0 = _101._m1->_m0[in.m_236]._m0;
    _241._m1 = _101._m1->_m0[in.m_236]._m1;
    _241._m2 = _101._m1->_m0[in.m_236]._m2;
    _241._m3 = _101._m1->_m0[in.m_236]._m3;
    _241._m4 = _101._m1->_m0[in.m_236]._m4;
    _241._m5 = _101._m1->_m0[in.m_236]._m5;
    _241._m6 = _101._m1->_m0[in.m_236]._m6;
    _241._m7 = _101._m1->_m0[in.m_236]._m7;
    _241._m8 = _101._m1->_m0[in.m_236]._m8;
    _241._m9 = _101._m1->_m0[in.m_236]._m9;
    int2 _247 = int2(gl_FragCoord.xy);
    float2 _252 = float2(_247) + float2(0.5);
    float4 _1047;
    do
    {
        _574 = _241._m0.xy;
        _576 = all(_247 >= _574);
        bool _589;
        if (_576)
        {
            _589 = all(_247 < (_574 + _241._m0.zw));
        }
        else
        {
            _589 = _576;
        }
        if (!_589)
        {
            _1047 = float4(0.0);
            break;
        }
        _1047 = _90[_101._m3].read(uint2(_247), 0);
        break;
    } while(false);
    uint _1048;
    do
    {
        bool _646;
        if (_576)
        {
            _646 = all(_247 < (_574 + _241._m0.zw));
        }
        else
        {
            _646 = _576;
        }
        if (!_646)
        {
            _1048 = 0u;
            break;
        }
        _1048 = uint((_90[_101._m5].read(uint2(_247), 0).x * 255.0) + 0.5);
        break;
    } while(false);
    uint _1050;
    if (_1048 == 0u)
    {
        uint _1049;
        do
        {
            bool _695;
            if (_576)
            {
                _695 = all(_247 < (_574 + _241._m0.zw));
            }
            else
            {
                _695 = _576;
            }
            if (!_695)
            {
                _1049 = 0u;
                break;
            }
            _1049 = uint((_90[_101._m4].read(uint2(_247), 0).x * 255.0) + 0.5);
            break;
        } while(false);
        _1050 = _1049;
    }
    else
    {
        _1050 = _1048;
    }
    bool _277 = _1050 > 0u;
    int _290 = int(ceil(fast::max(_241._m4, _277 ? _241._m5 : 0.0)));
    int _295 = -_290;
    float _1074;
    float _1078;
    _1078 = 0.0;
    _1074 = 0.0;
    float _1093;
    float _1107;
    for (int _1052 = _295; _1052 <= _290; _1078 = _1093, _1074 = _1107, _1052++)
    {
        _1107 = _1074;
        _1093 = _1078;
        float _1155;
        float _1163;
        for (int _1091 = _295; _1091 <= _290; _1107 = _1163, _1093 = _1155, _1091++)
        {
            int2 _320 = _247 + int2(_1091, _1052);
            float _327 = length(float2(float(_1091), float(_1052)));
            if (_241._m4 > 0.0)
            {
                float4 _1094;
                do
                {
                    bool _728 = all(_320 >= _574);
                    bool _741;
                    if (_728)
                    {
                        _741 = all(_320 < (_574 + _241._m0.zw));
                    }
                    else
                    {
                        _741 = _728;
                    }
                    if (!_741)
                    {
                        _1094 = float4(0.0);
                        break;
                    }
                    _1094 = _90[_101._m3].read(uint2(_320), 0);
                    break;
                } while(false);
                _1155 = fast::max(_1093, _1094.w * fast::clamp((_241._m4 + 1.0) - _327, 0.0, 1.0));
            }
            else
            {
                _1155 = _1093;
            }
            bool _354;
            if (_277)
            {
                _354 = _241._m5 > 0.0;
            }
            else
            {
                _354 = _277;
            }
            if (_354)
            {
                uint _1099;
                do
                {
                    bool _792 = all(_320 >= _574);
                    bool _805;
                    if (_792)
                    {
                        _805 = all(_320 < (_574 + _241._m0.zw));
                    }
                    else
                    {
                        _805 = _792;
                    }
                    if (!_805)
                    {
                        _1099 = 0u;
                        break;
                    }
                    _1099 = uint((_90[_101._m5].read(uint2(_320), 0).x * 255.0) + 0.5);
                    break;
                } while(false);
                float _1164;
                if (_1099 > _1050)
                {
                    uint _822 = (_241._m8 + _1099) - 1u;
                    _32 _825;
                    _825._m0 = _101._m2->_m0[_822]._m0;
                    _825._m1 = _101._m2->_m0[_822]._m1;
                    _825._m2 = _101._m2->_m0[_822]._m2;
                    _825._m3 = _101._m2->_m0[_822]._m3;
                    _825._m4 = _101._m2->_m0[_822]._m4;
                    _825._m5 = _101._m2->_m0[_822]._m5;
                    _825._m6 = _101._m2->_m0[_822]._m6;
                    _825._m7 = _101._m2->_m0[_822]._m7;
                    _825._m8 = _101._m2->_m0[_822]._m8;
                    _825._m9 = _101._m2->_m0[_822]._m9;
                    float _1110;
                    do
                    {
                        if ((_825._m8 & 2u) == 0u)
                        {
                            _1110 = 1.0;
                            break;
                        }
                        float _843 = length(_252 - _825._m3);
                        if (_825._m5 <= _825._m4)
                        {
                            _1110 = float(_843 >= _825._m5);
                            break;
                        }
                        _1110 = fast::clamp((_843 - _825._m4) / (_825._m5 - _825._m4), 0.0, 1.0);
                        break;
                    } while(false);
                    _1164 = fast::max(_1107, fast::clamp((_241._m5 + 1.0) - _327, 0.0, 1.0) * _1110);
                }
                else
                {
                    _1164 = _1107;
                }
                _1163 = _1164;
            }
            else
            {
                _1163 = _1107;
            }
        }
    }
    float4 _1083;
    if (_277)
    {
        float4 _1071;
        if (_241._m7 > 0.0)
        {
            int2 _406 = int2(floor(_252 - (_241._m3 * _241._m6)));
            float4 _1055;
            do
            {
                bool _901 = all(_406 >= _574);
                bool _914;
                if (_901)
                {
                    _914 = all(_406 < (_574 + _241._m0.zw));
                }
                else
                {
                    _914 = _901;
                }
                if (!_914)
                {
                    _1055 = float4(0.0);
                    break;
                }
                _1055 = _90[_101._m3].read(uint2(_406), 0);
                break;
            } while(false);
            float3 _419 = _1047.xyz * (1.0 - (_241._m7 * (1.0 - _1055.w)));
            float4 _1026 = _1047;
            _1026.x = _419.x;
            _1026.y = _419.y;
            _1026.z = _419.z;
            _1071 = _1026;
        }
        else
        {
            _1071 = _1047;
        }
        uint _429 = _1050 + 1u;
        float _1069;
        _1069 = 0.0;
        float _1130;
        for (uint _1068 = _429; _1068 <= _241._m9; _1069 = _1130, _1068++)
        {
            uint _924 = (_241._m8 + _1068) - 1u;
            _32 _927;
            _927._m0 = _101._m2->_m0[_924]._m0;
            _927._m1 = _101._m2->_m0[_924]._m1;
            _927._m2 = _101._m2->_m0[_924]._m2;
            _927._m3 = _101._m2->_m0[_924]._m3;
            _927._m4 = _101._m2->_m0[_924]._m4;
            _927._m5 = _101._m2->_m0[_924]._m5;
            _927._m6 = _101._m2->_m0[_924]._m6;
            _927._m7 = _101._m2->_m0[_924]._m7;
            _927._m8 = _101._m2->_m0[_924]._m8;
            _927._m9 = _101._m2->_m0[_924]._m9;
            if (_927._m7 <= 0.0)
            {
                _1130 = _1069;
                continue;
            }
            int2 _458 = int2(floor(_252 + (_241._m3 * _927._m6)));
            uint _1084;
            do
            {
                bool _972 = all(_458 >= _574);
                bool _985;
                if (_972)
                {
                    _985 = all(_458 < (_574 + _241._m0.zw));
                }
                else
                {
                    _985 = _972;
                }
                if (!_985)
                {
                    _1084 = 0u;
                    break;
                }
                _1084 = uint((_90[_101._m5].read(uint2(_458), 0).x * 255.0) + 0.5);
                break;
            } while(false);
            float _1131;
            if (_1084 == _1068)
            {
                _1131 = fast::max(_1069, _927._m7);
            }
            else
            {
                _1131 = _1069;
            }
            _1130 = _1131;
        }
        float3 _475 = _1071.xyz * (1.0 - _1069);
        float4 _1032 = _1071;
        _1032.x = _475.x;
        _1032.y = _475.y;
        _1032.z = _475.z;
        float3 _496 = mix(_1032.xyz, _241._m2.xyz * _1071.w, float3(_1074 * _241._m2.w));
        float4 _1040 = _1032;
        _1040.x = _496.x;
        _1040.y = _496.y;
        _1040.z = _496.z;
        _1083 = _1040;
    }
    else
    {
        _1083 = _1047;
    }
    float _507 = _241._m1.w * _1078;
    out.m_509 = _1083 + (float4(_241._m1.xyz * _507, _507) * (1.0 - _1083.w));
    return out;
}

