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
    float4 m_487 [[color(0)]];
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
    int2 _552;
    bool _554;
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
    float4 _955;
    do
    {
        _552 = _228._m0.xy;
        _554 = all(_234 >= _552);
        bool _567;
        if (_554)
        {
            _567 = all(_234 < (_552 + _228._m0.zw));
        }
        else
        {
            _567 = _554;
        }
        if (!_567)
        {
            _955 = float4(0.0);
            break;
        }
        _955 = _85[_96._m3].read(uint2(_234), 0);
        break;
    } while(false);
    uint _956;
    do
    {
        bool _617;
        if (_554)
        {
            _617 = all(_234 < (_552 + _228._m0.zw));
        }
        else
        {
            _617 = _554;
        }
        if (!_617)
        {
            _956 = 0u;
            break;
        }
        _956 = uint((_85[_96._m4].read(uint2(_234), 0).x * 255.0) + 0.5);
        break;
    } while(false);
    bool _254 = _956 > 0u;
    int _267 = int(ceil(fast::max(_228._m4, _254 ? _228._m5 : 0.0)));
    int _272 = -_267;
    float _972;
    float _976;
    _976 = 0.0;
    _972 = 0.0;
    float _991;
    float _998;
    for (int _958 = _272; _958 <= _267; _976 = _991, _972 = _998, _958++)
    {
        _998 = _972;
        _991 = _976;
        float _1046;
        float _1051;
        for (int _989 = _272; _989 <= _267; _998 = _1051, _991 = _1046, _989++)
        {
            int2 _297 = _234 + int2(_989, _958);
            float _304 = length(float2(float(_989), float(_958)));
            if (_228._m4 > 0.0)
            {
                float4 _992;
                do
                {
                    bool _650 = all(_297 >= _552);
                    bool _663;
                    if (_650)
                    {
                        _663 = all(_297 < (_552 + _228._m0.zw));
                    }
                    else
                    {
                        _663 = _650;
                    }
                    if (!_663)
                    {
                        _992 = float4(0.0);
                        break;
                    }
                    _992 = _85[_96._m3].read(uint2(_297), 0);
                    break;
                } while(false);
                _1046 = fast::max(_991, _992.w * fast::clamp((_228._m4 + 1.0) - _304, 0.0, 1.0));
            }
            else
            {
                _1046 = _991;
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
                uint _993;
                do
                {
                    bool _707 = all(_297 >= _552);
                    bool _720;
                    if (_707)
                    {
                        _720 = all(_297 < (_552 + _228._m0.zw));
                    }
                    else
                    {
                        _720 = _707;
                    }
                    if (!_720)
                    {
                        _993 = 0u;
                        break;
                    }
                    _993 = uint((_85[_96._m4].read(uint2(_297), 0).x * 255.0) + 0.5);
                    break;
                } while(false);
                float _1052;
                if (_993 > _956)
                {
                    uint _737 = (_228._m8 + _993) - 1u;
                    _27 _740;
                    _740._m0 = _96._m2->_m0[_737]._m0;
                    _740._m1 = _96._m2->_m0[_737]._m1;
                    _740._m2 = _96._m2->_m0[_737]._m2;
                    _740._m3 = _96._m2->_m0[_737]._m3;
                    _740._m4 = _96._m2->_m0[_737]._m4;
                    _740._m5 = _96._m2->_m0[_737]._m5;
                    _740._m6 = _96._m2->_m0[_737]._m6;
                    _740._m7 = _96._m2->_m0[_737]._m7;
                    _740._m8 = _96._m2->_m0[_737]._m8;
                    _740._m9 = _96._m2->_m0[_737]._m9;
                    float _1001;
                    do
                    {
                        if ((_740._m8 & 2u) == 0u)
                        {
                            _1001 = 1.0;
                            break;
                        }
                        float _758 = length(_239 - _740._m3);
                        if (_740._m5 <= _740._m4)
                        {
                            _1001 = float(_758 >= _740._m5);
                            break;
                        }
                        _1001 = fast::clamp((_758 - _740._m4) / (_740._m5 - _740._m4), 0.0, 1.0);
                        break;
                    } while(false);
                    _1052 = fast::max(_998, fast::clamp((_228._m5 + 1.0) - _304, 0.0, 1.0) * _1001);
                }
                else
                {
                    _1052 = _998;
                }
                _1051 = _1052;
            }
            else
            {
                _1051 = _998;
            }
        }
    }
    float4 _981;
    if (_254)
    {
        float4 _969;
        if (_228._m7 > 0.0)
        {
            int2 _384 = int2(floor(_239 - (_228._m3 * _228._m6)));
            float4 _959;
            do
            {
                bool _816 = all(_384 >= _552);
                bool _829;
                if (_816)
                {
                    _829 = all(_384 < (_552 + _228._m0.zw));
                }
                else
                {
                    _829 = _816;
                }
                if (!_829)
                {
                    _959 = float4(0.0);
                    break;
                }
                _959 = _85[_96._m3].read(uint2(_384), 0);
                break;
            } while(false);
            float3 _397 = _955.xyz * (1.0 - (_228._m7 * (1.0 - _959.w)));
            float4 _934 = _955;
            _934.x = _397.x;
            _934.y = _397.y;
            _934.z = _397.z;
            _969 = _934;
        }
        else
        {
            _969 = _955;
        }
        uint _407 = _956 + 1u;
        float _967;
        _967 = 0.0;
        float _1021;
        for (uint _966 = _407; _966 <= _228._m9; _967 = _1021, _966++)
        {
            uint _839 = (_228._m8 + _966) - 1u;
            _27 _842;
            _842._m0 = _96._m2->_m0[_839]._m0;
            _842._m1 = _96._m2->_m0[_839]._m1;
            _842._m2 = _96._m2->_m0[_839]._m2;
            _842._m3 = _96._m2->_m0[_839]._m3;
            _842._m4 = _96._m2->_m0[_839]._m4;
            _842._m5 = _96._m2->_m0[_839]._m5;
            _842._m6 = _96._m2->_m0[_839]._m6;
            _842._m7 = _96._m2->_m0[_839]._m7;
            _842._m8 = _96._m2->_m0[_839]._m8;
            _842._m9 = _96._m2->_m0[_839]._m9;
            if (_842._m7 <= 0.0)
            {
                _1021 = _967;
                continue;
            }
            int2 _436 = int2(floor(_239 + (_228._m3 * _842._m6)));
            uint _982;
            do
            {
                bool _880 = all(_436 >= _552);
                bool _893;
                if (_880)
                {
                    _893 = all(_436 < (_552 + _228._m0.zw));
                }
                else
                {
                    _893 = _880;
                }
                if (!_893)
                {
                    _982 = 0u;
                    break;
                }
                _982 = uint((_85[_96._m4].read(uint2(_436), 0).x * 255.0) + 0.5);
                break;
            } while(false);
            float _1022;
            if (_982 == _966)
            {
                _1022 = fast::max(_967, _842._m7);
            }
            else
            {
                _1022 = _967;
            }
            _1021 = _1022;
        }
        float3 _453 = _969.xyz * (1.0 - _967);
        float4 _940 = _969;
        _940.x = _453.x;
        _940.y = _453.y;
        _940.z = _453.z;
        float3 _474 = mix(_940.xyz, _228._m2.xyz * _969.w, float3(_972 * _228._m2.w));
        float4 _948 = _940;
        _948.x = _474.x;
        _948.y = _474.y;
        _948.z = _474.z;
        _981 = _948;
    }
    else
    {
        _981 = _955;
    }
    float _485 = _228._m1.w * _976;
    out.m_487 = _981 + (float4(_228._m1.xyz * _485, _485) * (1.0 - _981.w));
    return out;
}

