#pragma clang diagnostic ignored "-Wunused-variable"

#include <metal_stdlib>
#include <simd/simd.h>
#include <metal_atomic>

using namespace metal;

struct _61;
struct _33;
struct _47;
struct _54;
struct _56;
struct _58;
struct _60;
struct _40;
struct _43;
struct _45;
struct _41;

struct _20
{
    device _61* _m0;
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
    device _47* _m7;
    device _54* _m8;
    device _56* _m9;
    device _58* _m10;
    device _60* _m11;
};

struct _33
{
    uint2 _m0[1];
};

struct _37
{
    device _40* _m0;
    device _43* _m1;
    device _45* _m2;
    uint _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    float _m8;
};

struct _38
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _40
{
    _38 _m0[1];
};

struct _41
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
};

struct _43
{
    _41 _m0[1];
};

struct _45
{
    uint _m0[1];
};

struct _47
{
    _37 _m0[1];
};

struct _52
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

struct _54
{
    _52 _m0[1];
};

struct _56
{
    uint2 _m0[1];
};

struct _58
{
    uint _m0[1];
};

struct _60
{
    uint _m0[1];
};

struct _61
{
    _30 _m0;
};

struct _170
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float _m3;
    float _m4;
    uint _m5;
    uint _m6;
};

kernel void main0(constant _20& _63 [[buffer(0)]], uint3 gl_WorkGroupID [[threadgroup_position_in_grid]], uint3 gl_LocalInvocationID [[thread_position_in_threadgroup]])
{
    do
    {
        uint _144 = _63._m0->_m0._m6->_m0[gl_WorkGroupID.x].y + gl_LocalInvocationID.x;
        if (_144 >= _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m7)
        {
            break;
        }
        uint _169 = _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m6 + _144;
        _170 _185;
        _185._m0 = _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_169]._m0;
        _185._m1 = _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_169]._m1;
        _185._m2 = _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_169]._m2;
        _185._m3 = _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_169]._m3;
        _185._m4 = _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_169]._m4;
        _185._m5 = _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_169]._m5;
        _185._m6 = _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m1->_m0[_169]._m6;
        float _224 = _185._m3 * _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m8;
        float _524;
        do
        {
            float _439 = (_63._m0->_m0._m2 * (length((_63._m0->_m0._m8->_m0[_63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m3]._m0 * float4(_185._m1.xyz, 1.0)).xyz - _63._m0->_m0._m1.xyz) - (_185._m1.w * _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m8))) + _63._m0->_m0._m3;
            if (_439 <= 0.0)
            {
                _524 = (_224 > 0.0) ? 3.4028230607370965250836333559001e+38 : 0.0;
                break;
            }
            _524 = (_224 * _63._m0->_m0._m1.w) / _439;
            break;
        } while(false);
        float _248 = _185._m4 * _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m8;
        float _525;
        do
        {
            float _484 = (_63._m0->_m0._m2 * (length((_63._m0->_m0._m8->_m0[_63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m3]._m0 * float4(_185._m2.xyz, 1.0)).xyz - _63._m0->_m0._m1.xyz) - (_185._m2.w * _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m8))) + _63._m0->_m0._m3;
            if (_484 <= 0.0)
            {
                _525 = (_248 > 0.0) ? 3.4028230607370965250836333559001e+38 : 0.0;
                break;
            }
            _525 = (_248 * _63._m0->_m0._m1.w) / _484;
            break;
        } while(false);
        if ((_524 > _63._m0->_m0._m4) || (_525 <= _63._m0->_m0._m4))
        {
            break;
        }
        float3 _287 = (_63._m0->_m0._m8->_m0[_63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m3]._m0 * float4(_185._m0.xyz, 1.0)).xyz;
        float _292 = _185._m0.w * _63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m8;
        bool _527;
        int _526 = 0;
        for (;;)
        {
            if (_526 < 6)
            {
                if ((dot(_63._m0->_m0._m0[_526].xyz, _287) + _63._m0->_m0._m0[_526].w) < (-_292))
                {
                    _527 = true;
                    break;
                }
                _526++;
                continue;
            }
            else
            {
                _527 = false;
                break;
            }
        }
        if (_527)
        {
            break;
        }
        uint _343 = atomic_fetch_add_explicit((device atomic_uint*)&_63._m0->_m0._m10->_m0[(_63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m4 * 4u) + 1u], 1u, memory_order_relaxed);
        _63._m0->_m0._m9->_m0[_63._m0->_m0._m7->_m0[_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x]._m5 + _343] = uint2(_63._m0->_m0._m6->_m0[gl_WorkGroupID.x].x, _169);
        if (_63._m0->_m0._m5 != 0u)
        {
            uint _380 = atomic_fetch_add_explicit((device atomic_uint*)&_63._m0->_m0._m11->_m0[0], 1u, memory_order_relaxed);
            uint _388 = atomic_fetch_add_explicit((device atomic_uint*)&_63._m0->_m0._m11->_m0[1], _185._m6, memory_order_relaxed);
        }
        break;
    } while(false);
}

