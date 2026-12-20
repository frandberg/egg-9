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

struct _91;
struct _94;
struct _92;
struct _89;

struct _27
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

struct _47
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

struct _88
{
    float2 _m0;
    device _91* _m1;
    device _94* _m2;
    uint _m3;
    uint _m4;
    uint _m5;
};

struct _89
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

struct _91
{
    _89 _m0[1];
};

struct _92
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

struct _94
{
    _92 _m0[1];
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> m_85 [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> m_107 [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 m_522 [[color(0)]];
};

struct main0_in
{
    uint m_223 [[user(locn0)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant _88& _96 [[buffer(2)]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> _85 {spvDescriptorSet0.m_85};
    spvDescriptorArray<sampler> _107 {spvDescriptorSet1.m_107};

    main0_out out = {};
    int2 _587;
    bool _589;
    _47 _228;
    _228._m0 = _96._m1->_m0[in.m_223]._m0;
    _228._m1 = _96._m1->_m0[in.m_223]._m1;
    _228._m2 = _96._m1->_m0[in.m_223]._m2;
    _228._m3 = _96._m1->_m0[in.m_223]._m3;
    _228._m4 = _96._m1->_m0[in.m_223]._m4;
    _228._m5 = _96._m1->_m0[in.m_223]._m5;
    _228._m6 = _96._m1->_m0[in.m_223]._m6;
    _228._m7 = _96._m1->_m0[in.m_223]._m7;
    _228._m8 = _96._m1->_m0[in.m_223]._m8;
    _228._m9 = _96._m1->_m0[in.m_223]._m9;
    int2 _234 = int2(gl_FragCoord.xy);
    float2 _239 = float2(_234) + float2(0.5);
    float4 _1018;
    do
    {
        _587 = _228._m0.xy;
        _589 = all(_234 >= _587);
        bool _602;
        if (_589)
        {
            _602 = all(_234 < (_587 + _228._m0.zw));
        }
        else
        {
            _602 = _589;
        }
        if (!_602)
        {
            _1018 = float4(0.0);
            break;
        }
        _1018 = _85[_96._m3].read(uint2(_234), 0);
        break;
    } while(false);
    uint _1019;
    do
    {
        bool _652;
        if (_589)
        {
            _652 = all(_234 < (_587 + _228._m0.zw));
        }
        else
        {
            _652 = _589;
        }
        if (!_652)
        {
            _1019 = 0u;
            break;
        }
        _1019 = uint((_85[_96._m4].read(uint2(_234), 0).x * 255.0) + 0.5);
        break;
    } while(false);
    bool _254 = _1019 > 0u;
    int _267 = int(ceil(fast::max(_228._m4, _254 ? _228._m5 : 0.0)));
    int _272 = -_267;
    float _1038;
    float _1042;
    _1042 = 0.0;
    _1038 = 0.0;
    float _1058;
    float _1065;
    for (int _1021 = _272; _1021 <= _267; _1042 = _1058, _1038 = _1065, _1021++)
    {
        _1065 = _1038;
        _1058 = _1042;
        float _1113;
        float _1118;
        for (int _1056 = _272; _1056 <= _267; _1065 = _1118, _1058 = _1113, _1056++)
        {
            int2 _297 = _234 + int2(_1056, _1021);
            float _304 = length(float2(float(_1056), float(_1021)));
            if (_228._m4 > 0.0)
            {
                float4 _1059;
                do
                {
                    bool _685 = all(_297 >= _587);
                    bool _698;
                    if (_685)
                    {
                        _698 = all(_297 < (_587 + _228._m0.zw));
                    }
                    else
                    {
                        _698 = _685;
                    }
                    if (!_698)
                    {
                        _1059 = float4(0.0);
                        break;
                    }
                    _1059 = _85[_96._m3].read(uint2(_297), 0);
                    break;
                } while(false);
                _1113 = fast::max(_1058, _1059.w * fast::clamp((_228._m4 + 1.0) - _304, 0.0, 1.0));
            }
            else
            {
                _1113 = _1058;
            }
            bool _331;
            if (_254)
            {
                _331 = _228._m5 > 0.0;
            }
            else
            {
                _331 = _254;
            }
            if (_331)
            {
                uint _1060;
                do
                {
                    bool _742 = all(_297 >= _587);
                    bool _755;
                    if (_742)
                    {
                        _755 = all(_297 < (_587 + _228._m0.zw));
                    }
                    else
                    {
                        _755 = _742;
                    }
                    if (!_755)
                    {
                        _1060 = 0u;
                        break;
                    }
                    _1060 = uint((_85[_96._m4].read(uint2(_297), 0).x * 255.0) + 0.5);
                    break;
                } while(false);
                float _1119;
                if (_1060 > _1019)
                {
                    uint _772 = (_228._m8 + _1060) - 1u;
                    _27 _775;
                    _775._m0 = _96._m2->_m0[_772]._m0;
                    _775._m1 = _96._m2->_m0[_772]._m1;
                    _775._m2 = _96._m2->_m0[_772]._m2;
                    _775._m3 = _96._m2->_m0[_772]._m3;
                    _775._m4 = _96._m2->_m0[_772]._m4;
                    _775._m5 = _96._m2->_m0[_772]._m5;
                    _775._m6 = _96._m2->_m0[_772]._m6;
                    _775._m7 = _96._m2->_m0[_772]._m7;
                    _775._m8 = _96._m2->_m0[_772]._m8;
                    _775._m9 = _96._m2->_m0[_772]._m9;
                    float _1068;
                    do
                    {
                        if ((_775._m8 & 2u) == 0u)
                        {
                            _1068 = 1.0;
                            break;
                        }
                        float _793 = length(_239 - _775._m3);
                        if (_775._m5 <= _775._m4)
                        {
                            _1068 = float(_793 >= _775._m5);
                            break;
                        }
                        _1068 = fast::clamp((_793 - _775._m4) / (_775._m5 - _775._m4), 0.0, 1.0);
                        break;
                    } while(false);
                    _1119 = fast::max(_1065, fast::clamp((_228._m5 + 1.0) - _304, 0.0, 1.0) * _1068);
                }
                else
                {
                    _1119 = _1065;
                }
                _1118 = _1119;
            }
            else
            {
                _1118 = _1065;
            }
        }
    }
    float4 _1048;
    if (_254)
    {
        uint _828 = (_228._m8 + _1019) - 1u;
        _27 _831;
        _831._m0 = _96._m2->_m0[_828]._m0;
        _831._m1 = _96._m2->_m0[_828]._m1;
        _831._m2 = _96._m2->_m0[_828]._m2;
        _831._m3 = _96._m2->_m0[_828]._m3;
        _831._m4 = _96._m2->_m0[_828]._m4;
        _831._m5 = _96._m2->_m0[_828]._m5;
        _831._m6 = _96._m2->_m0[_828]._m6;
        _831._m7 = _96._m2->_m0[_828]._m7;
        _831._m8 = _96._m2->_m0[_828]._m8;
        _831._m9 = _96._m2->_m0[_828]._m9;
        float _1022;
        if ((_831._m8 & 1u) != 0u)
        {
            _1022 = mix(1.0, _831._m1, fast::clamp(length(_239 - _831._m0) / _831._m2, 0.0, 1.0));
        }
        else
        {
            _1022 = _831._m1;
        }
        float3 _396 = _1018.xyz * _1022;
        float4 _991 = _1018;
        _991.x = _396.x;
        _991.y = _396.y;
        _991.z = _396.z;
        float4 _1034;
        if (_228._m7 > 0.0)
        {
            int2 _420 = int2(floor(_239 - (_228._m3 * _228._m6)));
            float4 _1028;
            do
            {
                bool _865 = all(_420 >= _587);
                bool _878;
                if (_865)
                {
                    _878 = all(_420 < (_587 + _228._m0.zw));
                }
                else
                {
                    _878 = _865;
                }
                if (!_878)
                {
                    _1028 = float4(0.0);
                    break;
                }
                _1028 = _85[_96._m3].read(uint2(_420), 0);
                break;
            } while(false);
            float3 _432 = _991.xyz * (1.0 - (_228._m7 * (1.0 - _1028.w)));
            float4 _997 = _991;
            _997.x = _432.x;
            _997.y = _432.y;
            _997.z = _432.z;
            _1034 = _997;
        }
        else
        {
            _1034 = _991;
        }
        uint _442 = _1019 + 1u;
        float _1032;
        _1032 = 0.0;
        float _1088;
        for (uint _1031 = _442; _1031 <= _228._m9; _1032 = _1088, _1031++)
        {
            uint _888 = (_228._m8 + _1031) - 1u;
            _27 _891;
            _891._m0 = _96._m2->_m0[_888]._m0;
            _891._m1 = _96._m2->_m0[_888]._m1;
            _891._m2 = _96._m2->_m0[_888]._m2;
            _891._m3 = _96._m2->_m0[_888]._m3;
            _891._m4 = _96._m2->_m0[_888]._m4;
            _891._m5 = _96._m2->_m0[_888]._m5;
            _891._m6 = _96._m2->_m0[_888]._m6;
            _891._m7 = _96._m2->_m0[_888]._m7;
            _891._m8 = _96._m2->_m0[_888]._m8;
            _891._m9 = _96._m2->_m0[_888]._m9;
            if (_891._m7 <= 0.0)
            {
                _1088 = _1032;
                continue;
            }
            int2 _471 = int2(floor(_239 + (_228._m3 * _891._m6)));
            uint _1049;
            do
            {
                bool _929 = all(_471 >= _587);
                bool _942;
                if (_929)
                {
                    _942 = all(_471 < (_587 + _228._m0.zw));
                }
                else
                {
                    _942 = _929;
                }
                if (!_942)
                {
                    _1049 = 0u;
                    break;
                }
                _1049 = uint((_85[_96._m4].read(uint2(_471), 0).x * 255.0) + 0.5);
                break;
            } while(false);
            float _1089;
            if (_1049 == _1031)
            {
                _1089 = fast::max(_1032, _891._m7);
            }
            else
            {
                _1089 = _1032;
            }
            _1088 = _1089;
        }
        float3 _488 = _1034.xyz * (1.0 - _1032);
        float4 _1003 = _1034;
        _1003.x = _488.x;
        _1003.y = _488.y;
        _1003.z = _488.z;
        float3 _509 = mix(_1003.xyz, _228._m2.xyz * _1034.w, float3(_1038 * _228._m2.w));
        float4 _1011 = _1003;
        _1011.x = _509.x;
        _1011.y = _509.y;
        _1011.z = _509.z;
        _1048 = _1011;
    }
    else
    {
        _1048 = _1018;
    }
    float _520 = _228._m1.w * _1042;
    out.m_522 = _1048 + (float4(_228._m1.xyz * _520, _520) * (1.0 - _1048.w));
    return out;
}

