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
    float4 m_518 [[color(0)]];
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
    int2 _583;
    bool _585;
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
    float4 _1058;
    do
    {
        _583 = _241._m0.xy;
        _585 = all(_247 >= _583);
        bool _598;
        if (_585)
        {
            _598 = all(_247 < (_583 + _241._m0.zw));
        }
        else
        {
            _598 = _585;
        }
        if (!_598)
        {
            _1058 = float4(0.0);
            break;
        }
        _1058 = _90[_101._m3].read(uint2(_247), 0);
        break;
    } while(false);
    uint _1059;
    do
    {
        bool _655;
        if (_585)
        {
            _655 = all(_247 < (_583 + _241._m0.zw));
        }
        else
        {
            _655 = _585;
        }
        if (!_655)
        {
            _1059 = 0u;
            break;
        }
        _1059 = uint((_90[_101._m5].read(uint2(_247), 0).x * 255.0) + 0.5);
        break;
    } while(false);
    uint _1061;
    if (_1059 == 0u)
    {
        uint _1060;
        do
        {
            bool _704;
            if (_585)
            {
                _704 = all(_247 < (_583 + _241._m0.zw));
            }
            else
            {
                _704 = _585;
            }
            if (!_704)
            {
                _1060 = 0u;
                break;
            }
            _1060 = uint((_90[_101._m4].read(uint2(_247), 0).x * 255.0) + 0.5);
            break;
        } while(false);
        _1061 = _1060;
    }
    else
    {
        _1061 = _1059;
    }
    bool _277 = _1061 > 0u;
    int _290 = int(ceil(fast::max(_241._m4, _277 ? _241._m5 : 0.0)));
    int _295 = -_290;
    float _1085;
    float _1089;
    _1089 = 0.0;
    _1085 = 0.0;
    float _1104;
    float _1118;
    for (int _1063 = _295; _1063 <= _290; _1089 = _1104, _1085 = _1118, _1063++)
    {
        _1118 = _1085;
        _1104 = _1089;
        float _1169;
        float _1179;
        for (int _1102 = _295; _1102 <= _290; _1118 = _1179, _1104 = _1169, _1102++)
        {
            int2 _320 = _247 + int2(_1102, _1063);
            float _327 = length(float2(float(_1102), float(_1063)));
            if (_241._m4 > 0.0)
            {
                float4 _1105;
                do
                {
                    bool _737 = all(_320 >= _583);
                    bool _750;
                    if (_737)
                    {
                        _750 = all(_320 < (_583 + _241._m0.zw));
                    }
                    else
                    {
                        _750 = _737;
                    }
                    if (!_750)
                    {
                        _1105 = float4(0.0);
                        break;
                    }
                    _1105 = _90[_101._m3].read(uint2(_320), 0);
                    break;
                } while(false);
                _1169 = fast::max(_1104, _1105.w * fast::clamp((_241._m4 + 1.0) - _327, 0.0, 1.0));
            }
            else
            {
                _1169 = _1104;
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
                uint _1110;
                do
                {
                    bool _801 = all(_320 >= _583);
                    bool _814;
                    if (_801)
                    {
                        _814 = all(_320 < (_583 + _241._m0.zw));
                    }
                    else
                    {
                        _814 = _801;
                    }
                    if (!_814)
                    {
                        _1110 = 0u;
                        break;
                    }
                    _1110 = uint((_90[_101._m5].read(uint2(_320), 0).x * 255.0) + 0.5);
                    break;
                } while(false);
                float _1180;
                if (_1110 > _1061)
                {
                    uint _824 = (_241._m8 + _1110) - 1u;
                    _32 _827;
                    _827._m0 = _101._m2->_m0[_824]._m0;
                    _827._m1 = _101._m2->_m0[_824]._m1;
                    _827._m2 = _101._m2->_m0[_824]._m2;
                    _827._m3 = _101._m2->_m0[_824]._m3;
                    _827._m4 = _101._m2->_m0[_824]._m4;
                    _827._m5 = _101._m2->_m0[_824]._m5;
                    _827._m6 = _101._m2->_m0[_824]._m6;
                    _827._m7 = _101._m2->_m0[_824]._m7;
                    _827._m8 = _101._m2->_m0[_824]._m8;
                    _827._m9 = _101._m2->_m0[_824]._m9;
                    float _1181;
                    if ((_827._m8 & 4u) != 0u)
                    {
                        float _1121;
                        do
                        {
                            if ((_827._m8 & 2u) == 0u)
                            {
                                _1121 = 1.0;
                                break;
                            }
                            float _852 = length(_252 - _827._m3);
                            if (_827._m5 <= _827._m4)
                            {
                                _1121 = float(_852 >= _827._m5);
                                break;
                            }
                            _1121 = fast::clamp((_852 - _827._m4) / (_827._m5 - _827._m4), 0.0, 1.0);
                            break;
                        } while(false);
                        _1181 = fast::max(_1118, fast::clamp((_241._m5 + 1.0) - _327, 0.0, 1.0) * _1121);
                    }
                    else
                    {
                        _1181 = _1118;
                    }
                    _1180 = _1181;
                }
                else
                {
                    _1180 = _1118;
                }
                _1179 = _1180;
            }
            else
            {
                _1179 = _1118;
            }
        }
    }
    float4 _1094;
    if (_277)
    {
        float4 _1082;
        if (_241._m7 > 0.0)
        {
            int2 _415 = int2(floor(_252 - (_241._m3 * _241._m6)));
            float4 _1066;
            do
            {
                bool _910 = all(_415 >= _583);
                bool _923;
                if (_910)
                {
                    _923 = all(_415 < (_583 + _241._m0.zw));
                }
                else
                {
                    _923 = _910;
                }
                if (!_923)
                {
                    _1066 = float4(0.0);
                    break;
                }
                _1066 = _90[_101._m3].read(uint2(_415), 0);
                break;
            } while(false);
            float3 _428 = _1058.xyz * (1.0 - (_241._m7 * (1.0 - _1066.w)));
            float4 _1037 = _1058;
            _1037.x = _428.x;
            _1037.y = _428.y;
            _1037.z = _428.z;
            _1082 = _1037;
        }
        else
        {
            _1082 = _1058;
        }
        uint _438 = _1061 + 1u;
        float _1080;
        _1080 = 0.0;
        float _1143;
        for (uint _1079 = _438; _1079 <= _241._m9; _1080 = _1143, _1079++)
        {
            uint _933 = (_241._m8 + _1079) - 1u;
            _32 _936;
            _936._m0 = _101._m2->_m0[_933]._m0;
            _936._m1 = _101._m2->_m0[_933]._m1;
            _936._m2 = _101._m2->_m0[_933]._m2;
            _936._m3 = _101._m2->_m0[_933]._m3;
            _936._m4 = _101._m2->_m0[_933]._m4;
            _936._m5 = _101._m2->_m0[_933]._m5;
            _936._m6 = _101._m2->_m0[_933]._m6;
            _936._m7 = _101._m2->_m0[_933]._m7;
            _936._m8 = _101._m2->_m0[_933]._m8;
            _936._m9 = _101._m2->_m0[_933]._m9;
            if (_936._m7 <= 0.0)
            {
                _1143 = _1080;
                continue;
            }
            int2 _467 = int2(floor(_252 + (_241._m3 * _936._m6)));
            uint _1095;
            do
            {
                bool _981 = all(_467 >= _583);
                bool _994;
                if (_981)
                {
                    _994 = all(_467 < (_583 + _241._m0.zw));
                }
                else
                {
                    _994 = _981;
                }
                if (!_994)
                {
                    _1095 = 0u;
                    break;
                }
                _1095 = uint((_90[_101._m5].read(uint2(_467), 0).x * 255.0) + 0.5);
                break;
            } while(false);
            float _1144;
            if (_1095 == _1079)
            {
                _1144 = fast::max(_1080, _936._m7);
            }
            else
            {
                _1144 = _1080;
            }
            _1143 = _1144;
        }
        float3 _484 = _1082.xyz * (1.0 - _1080);
        float4 _1043 = _1082;
        _1043.x = _484.x;
        _1043.y = _484.y;
        _1043.z = _484.z;
        float3 _505 = mix(_1043.xyz, _241._m2.xyz * _1082.w, float3(_1085 * _241._m2.w));
        float4 _1051 = _1043;
        _1051.x = _505.x;
        _1051.y = _505.y;
        _1051.z = _505.z;
        _1094 = _1051;
    }
    else
    {
        _1094 = _1058;
    }
    float _516 = _241._m1.w * _1089;
    out.m_518 = _1094 + (float4(_241._m1.xyz * _516, _516) * (1.0 - _1094.w));
    return out;
}

