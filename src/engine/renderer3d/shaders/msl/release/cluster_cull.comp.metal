#pragma clang diagnostic ignored "-Wunused-variable"

#include <metal_stdlib>
#include <simd/simd.h>
#include <metal_atomic>

using namespace metal;

struct _64;
struct _33;
struct _50;
struct _57;
struct _59;
struct _61;
struct _63;
struct _41;
struct _44;
struct _46;
struct _48;
struct _42;

struct _20
{
    device _64* _m0;
};

struct _30
{
    float4 _m0[6];
    float4 _m1;
    float _m2;
    float _m3;
    float _m4;
    uint _m5;
    device _33* _m6;
    device _50* _m7;
    device _57* _m8;
    device _59* _m9;
    device _61* _m10;
    device _63* _m11;
};

struct _33
{
    uint2 _m0[1];
};

struct _38
{
    device _41* _m0;
    device _44* _m1;
    device _46* _m2;
    device _48* _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
    float _m9;
};

struct _39
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _41
{
    _39 _m0[1];
};

struct _42
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
    char _m0_final_padding[8];
};

struct _44
{
    _42 _m0[1];
};

struct _46
{
    uint _m0[1];
};

struct _48
{
    uint _m0[1];
};

struct _50
{
    _38 _m0[1];
};

struct _55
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

struct _57
{
    _55 _m0[1];
};

struct _59
{
    uint2 _m0[1];
};

struct _61
{
    uint _m0[1];
};

struct _63
{
    uint _m0[1];
};

struct _64
{
    _30 _m0;
};

struct _174
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
};

kernel void main0(constant _20& _66 [[buffer(0)]], uint3 gl_WorkGroupID [[threadgroup_position_in_grid]], uint3 gl_LocalInvocationID [[thread_position_in_threadgroup]])
{
    do
    {
        uint _147 = _66._m0->_m0._m6->_m0[gl_WorkGroupID.x].y + gl_LocalInvocationID.x;
        if (_147 >= _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m8)
        {
            break;
        }
        uint _173 = _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m7 + _147;
        _174 _189;
        _189._m0 = _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_173]._m0;
        _189._m1 = _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_173]._m1;
        _189._m2 = _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_173]._m2;
        _189._m3 = _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_173]._m3;
        _189._m4 = _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_173]._m4;
        _189._m5 = _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_173]._m5;
        _189._m6 = _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_173]._m6;
        _189._m7 = _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_173]._m7;
        _189._m8 = _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_173]._m8;
        float _228 = _189._m3 * _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m9;
        float _527;
        do
        {
            float _442 = (_66._m0->_m0._m2 * (length((_66._m0->_m0._m8->_m0[_66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m4]._m0 * float4(_189._m1.xyz, 1.0)).xyz - _66._m0->_m0._m1.xyz) - (_189._m1.w * _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m9))) + _66._m0->_m0._m3;
            if (_442 <= 0.0)
            {
                _527 = (_228 > 0.0) ? 3.4028230607370965250836333559001e+38 : 0.0;
                break;
            }
            _527 = (_228 * _66._m0->_m0._m1.w) / _442;
            break;
        } while(false);
        float _252 = _189._m4 * _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m9;
        float _528;
        do
        {
            float _487 = (_66._m0->_m0._m2 * (length((_66._m0->_m0._m8->_m0[_66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m4]._m0 * float4(_189._m2.xyz, 1.0)).xyz - _66._m0->_m0._m1.xyz) - (_189._m2.w * _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m9))) + _66._m0->_m0._m3;
            if (_487 <= 0.0)
            {
                _528 = (_252 > 0.0) ? 3.4028230607370965250836333559001e+38 : 0.0;
                break;
            }
            _528 = (_252 * _66._m0->_m0._m1.w) / _487;
            break;
        } while(false);
        if ((_527 > _66._m0->_m0._m4) || (_528 <= _66._m0->_m0._m4))
        {
            break;
        }
        float3 _291 = (_66._m0->_m0._m8->_m0[_66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m4]._m0 * float4(_189._m0.xyz, 1.0)).xyz;
        float _296 = _189._m0.w * _66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m9;
        bool _530;
        int _529 = 0;
        for (;;)
        {
            if (_529 < 6)
            {
                if ((dot(_66._m0->_m0._m0[_529].xyz, _291) + _66._m0->_m0._m0[_529].w) < (-_296))
                {
                    _530 = true;
                    break;
                }
                _529++;
                continue;
            }
            else
            {
                _530 = false;
                break;
            }
        }
        if (_530)
        {
            break;
        }
        uint _348 = atomic_fetch_add_explicit((device atomic_uint*)&_66._m0->_m0._m10->_m0[(_66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m5 * 4u) + 1u], 1u, memory_order_relaxed);
        _66._m0->_m0._m9->_m0[_66._m0->_m0._m7->_m0[_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m6 + _348] = uint2(_66._m0->_m0._m6->_m0[gl_WorkGroupID.x].x, _173);
        if (_66._m0->_m0._m5 != 0u)
        {
            uint _383 = atomic_fetch_add_explicit((device atomic_uint*)&_66._m0->_m0._m11->_m0[0], 1u, memory_order_relaxed);
            uint _391 = atomic_fetch_add_explicit((device atomic_uint*)&_66._m0->_m0._m11->_m0[1], _189._m8, memory_order_relaxed);
        }
        break;
    } while(false);
}

