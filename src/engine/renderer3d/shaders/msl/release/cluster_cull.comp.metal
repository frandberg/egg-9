#pragma clang diagnostic ignored "-Wunused-variable"

#include <metal_stdlib>
#include <simd/simd.h>
#include <metal_atomic>

using namespace metal;

struct _58;
struct _32;
struct _46;
struct _53;
struct _55;
struct _57;
struct _39;
struct _42;
struct _44;
struct _40;

struct _20
{
    device _58* _m0;
};

struct _29
{
    float4 _m0[6];
    float4 _m1;
    float _m2;
    float _m3;
    float _m4;
    device _32* _m5;
    device _46* _m6;
    device _53* _m7;
    device _55* _m8;
    device _57* _m9;
};

struct _32
{
    uint2 _m0[1];
};

struct _36
{
    device _39* _m0;
    device _42* _m1;
    device _44* _m2;
    uint _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    float _m8;
};

struct _37
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _39
{
    _37 _m0[1];
};

struct _40
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
};

struct _42
{
    _40 _m0[1];
};

struct _44
{
    uint _m0[1];
};

struct _46
{
    _36 _m0[1];
};

struct _51
{
    float4x4 _m0;
    float4 _m1[3];
    float4 _m2;
    float4 _m3;
    float4 _m4;
    uint4 _m5;
    uint4 _m6;
    uint4 _m7;
    uint4 _m8;
    uint4 _m9;
    float4 _m10;
};

struct _53
{
    _51 _m0[1];
};

struct _55
{
    uint2 _m0[1];
};

struct _57
{
    uint _m0[1];
};

struct _58
{
    _29 _m0;
};

struct _168
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
};

kernel void main0(constant _20& _60 [[buffer(0)]], uint3 gl_WorkGroupID [[threadgroup_position_in_grid]], uint3 gl_LocalInvocationID [[thread_position_in_threadgroup]])
{
    do
    {
        uint _141 = _60._m0->_m0._m5->_m0[gl_WorkGroupID.x].y + gl_LocalInvocationID.x;
        if (_141 >= _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m7)
        {
            break;
        }
        uint _167 = _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m6 + _141;
        _168 _183;
        _183._m0 = _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m1->_m0[_167]._m0;
        _183._m1 = _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m1->_m0[_167]._m1;
        _183._m2 = _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m1->_m0[_167]._m2;
        _183._m3 = _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m1->_m0[_167]._m3;
        _183._m4 = _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m1->_m0[_167]._m4;
        _183._m5 = _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m1->_m0[_167]._m5;
        _183._m6 = _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m1->_m0[_167]._m6;
        float _222 = _183._m3 * _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m8;
        float _495;
        do
        {
            float _412 = (_60._m0->_m0._m2 * (length((_60._m0->_m0._m7->_m0[_60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m3]._m0 * float4(_183._m1.xyz, 1.0)).xyz - _60._m0->_m0._m1.xyz) - (_183._m1.w * _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m8))) + _60._m0->_m0._m3;
            if (_412 <= 0.0)
            {
                _495 = (_222 > 0.0) ? 3.4028230607370965250836333559001e+38 : 0.0;
                break;
            }
            _495 = (_222 * _60._m0->_m0._m1.w) / _412;
            break;
        } while(false);
        float _246 = _183._m4 * _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m8;
        float _496;
        do
        {
            float _457 = (_60._m0->_m0._m2 * (length((_60._m0->_m0._m7->_m0[_60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m3]._m0 * float4(_183._m2.xyz, 1.0)).xyz - _60._m0->_m0._m1.xyz) - (_183._m2.w * _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m8))) + _60._m0->_m0._m3;
            if (_457 <= 0.0)
            {
                _496 = (_246 > 0.0) ? 3.4028230607370965250836333559001e+38 : 0.0;
                break;
            }
            _496 = (_246 * _60._m0->_m0._m1.w) / _457;
            break;
        } while(false);
        if ((_495 > _60._m0->_m0._m4) || (_496 <= _60._m0->_m0._m4))
        {
            break;
        }
        float3 _285 = (_60._m0->_m0._m7->_m0[_60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m3]._m0 * float4(_183._m0.xyz, 1.0)).xyz;
        float _290 = _183._m0.w * _60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m8;
        bool _498;
        int _497 = 0;
        for (;;)
        {
            if (_497 < 6)
            {
                if ((dot(_60._m0->_m0._m0[_497].xyz, _285) + _60._m0->_m0._m0[_497].w) < (-_290))
                {
                    _498 = true;
                    break;
                }
                _497++;
                continue;
            }
            else
            {
                _498 = false;
                break;
            }
        }
        if (_498)
        {
            break;
        }
        uint _341 = atomic_fetch_add_explicit((device atomic_uint*)&_60._m0->_m0._m9->_m0[(_60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m4 * 4u) + 1u], 1u, memory_order_relaxed);
        _60._m0->_m0._m8->_m0[_60._m0->_m0._m6->_m0[_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x]._m5 + _341] = uint2(_60._m0->_m0._m5->_m0[gl_WorkGroupID.x].x, _167);
        break;
    } while(false);
}

