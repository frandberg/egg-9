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
    
    object_data T& operator [] (size_t pos) object_data
    {
        return elements[pos];
    }
    constexpr const object_data T& operator [] (size_t pos) const object_data
    {
        return elements[pos];
    }
};

void spvSetMeshOutputsEXT(uint gl_LocalInvocationIndex, threadgroup uint2& spvMeshSizes, uint vertexCount, uint primitiveCount)
{
    if (gl_LocalInvocationIndex == 0)
    {
        spvMeshSizes.x = vertexCount;
        spvMeshSizes.y = primitiveCount;
    }
}

struct _44;
struct _50;
struct _63;
struct _80;
struct _58;
struct _60;
struct _62;
struct _71;
struct _74;
struct _76;
struct _78;
struct _69;

struct _15
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _42
{
    float4x4 _m0;
    device _44* _m1;
    device _50* _m2;
    device _63* _m3;
    device _80* _m4;
};

struct _44
{
    uint2 _m0[1];
};

struct _48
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

struct _50
{
    _48 _m0[1];
};

struct _55
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _58* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _60* _m12;
    device _62* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
    uint _m19;
};

struct _56
{
    float4 _m0;
    float4 _m1;
};

struct _58
{
    _56 _m0[1];
};

struct _60
{
    uint2 _m0[1];
};

struct _62
{
    uint _m0[1];
};

struct _63
{
    _55 _m0;
};

struct _68
{
    device _71* _m0;
    device _74* _m1;
    device _76* _m2;
    device _78* _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
    float _m9;
};

struct _69
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _71
{
    _69 _m0[1];
};

struct _72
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

struct _74
{
    _72 _m0[1];
};

struct _76
{
    uint _m0[1];
};

struct _78
{
    uint _m0[1];
};

struct _80
{
    _68 _m0[1];
};

struct gl_MeshPerVertexEXT
{
    float4 gl_Position [[position]];
};

constant uint3 gl_WorkGroupSize [[maybe_unused]] = uint3(32u, 1u, 1u);

struct spvPerVertex
{
    float2 m_229 [[user(locn0)]];
    uint m_241 [[user(locn1)]];
    float4 gl_Position [[position]];
};

using spvMesh_t = mesh<spvPerVertex, void, 128, 128, topology::triangle>;

static inline __attribute__((always_inline))
void _4(constant _42& _82, thread uint3& gl_WorkGroupID, threadgroup spvUnsafeArray<float2, 128>& _229, threadgroup spvUnsafeArray<uint, 128>& _241, threadgroup spvUnsafeArray<gl_MeshPerVertexEXT, 128>& gl_MeshVerticesEXT, thread uint& gl_LocalInvocationIndex, threadgroup spvUnsafeArray<uint3, 128>& gl_PrimitiveTriangleIndicesEXT, threadgroup uint2& spvMeshSizes)
{
    spvSetMeshOutputsEXT(gl_LocalInvocationIndex, spvMeshSizes, _82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_82._m1->_m0[gl_WorkGroupID.x].y]._m6, _82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_82._m1->_m0[gl_WorkGroupID.x].y]._m8);
    for (uint _528 = gl_LocalInvocationIndex; _528 < _82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_82._m1->_m0[gl_WorkGroupID.x].y]._m6; )
    {
        uint _408 = _82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_82._m1->_m0[gl_WorkGroupID.x].y]._m5 + _528;
        _15 _420;
        _420._m0 = _82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m0->_m0[_82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m2->_m0[_408]]._m0;
        _420._m1 = _82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m0->_m0[_82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m2->_m0[_408]]._m1;
        _420._m2 = _82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m0->_m0[_82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m2->_m0[_408]]._m2;
        _229[_528] = float2(_420._m0.w, _420._m1.w);
        _241[_528] = _82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m4;
        gl_MeshVerticesEXT[_528].gl_Position = (_82._m0 * _82._m2->_m0[_82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m4]._m0) * float4(_420._m0.xyz, 1.0);
        _528 += 32u;
        continue;
    }
    for (uint _529 = gl_LocalInvocationIndex; _529 < _82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_82._m1->_m0[gl_WorkGroupID.x].y]._m8; )
    {
        uint _474 = _82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_82._m1->_m0[gl_WorkGroupID.x].y]._m7 + _529;
        gl_PrimitiveTriangleIndicesEXT[_529] = uint3(_82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m3->_m0[_474] & 255u, (_82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m3->_m0[_474] >> 8u) & 255u, (_82._m4->_m0[_82._m1->_m0[gl_WorkGroupID.x].x]._m3->_m0[_474] >> 16u) & 255u);
        _529 += 32u;
        continue;
    }
}

[[mesh]] void main0(constant _42& _82 [[buffer(0)]], uint3 gl_WorkGroupID [[threadgroup_position_in_grid]], uint gl_LocalInvocationIndex [[thread_index_in_threadgroup]], spvMesh_t spvMesh)
{
    threadgroup uint2 spvMeshSizes;
    threadgroup spvUnsafeArray<float2, 128> _229;
    threadgroup spvUnsafeArray<uint, 128> _241;
    threadgroup spvUnsafeArray<gl_MeshPerVertexEXT, 128> gl_MeshVerticesEXT;
    threadgroup spvUnsafeArray<uint3, 128> gl_PrimitiveTriangleIndicesEXT;
    if (gl_LocalInvocationIndex == 0) spvMeshSizes.y = 0u;
    _4(_82, gl_WorkGroupID, _229, _241, gl_MeshVerticesEXT, gl_LocalInvocationIndex, gl_PrimitiveTriangleIndicesEXT, spvMeshSizes);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (spvMeshSizes.y == 0)
    {
        return;
    }
    spvMesh.set_primitive_count(spvMeshSizes.y);
    const uint spvThreadCount [[maybe_unused]] = (gl_WorkGroupSize.x * gl_WorkGroupSize.y * gl_WorkGroupSize.z);
    for (uint spvVI = gl_LocalInvocationIndex; spvVI < spvMeshSizes.x; spvVI += spvThreadCount)
    {
        spvPerVertex spvV = {};
        spvV.m_229 = _229[spvVI];
        spvV.m_241 = _241[spvVI];
        spvV.gl_Position = gl_MeshVerticesEXT[spvVI].gl_Position;
        spvV.gl_Position.y = -(spvV.gl_Position.y);    // Invert Y-axis for Metal
        spvMesh.set_vertex(spvVI, spvV);
    }
    for (uint spvPI = gl_LocalInvocationIndex; spvPI < spvMeshSizes.y; spvPI += spvThreadCount)
    {
        spvMesh.set_index(spvPI * 3u + 0u, gl_PrimitiveTriangleIndicesEXT[spvPI].x);
        spvMesh.set_index(spvPI * 3u + 1u, gl_PrimitiveTriangleIndicesEXT[spvPI].y);
        spvMesh.set_index(spvPI * 3u + 2u, gl_PrimitiveTriangleIndicesEXT[spvPI].z);
    }
}

