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

struct _53;
struct _59;
struct _71;
struct _88;
struct _66;
struct _68;
struct _70;
struct _79;
struct _82;
struct _84;
struct _86;
struct _77;
struct _57;

struct _15
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _51
{
    float4x4 _m0;
    device _53* _m1;
    device _59* _m2;
    device _71* _m3;
    device _88* _m4;
};

struct _53
{
    uint2 _m0[1];
};

struct _57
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

struct _59
{
    _57 _m0[1];
};

struct _63
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
    float4 _m3;
    device _66* _m4;
    uint _m5;
    uint _m6;
    float4x4 _m7;
    float _m8;
    float _m9;
    uint _m10;
    uint _m11;
    device _68* _m12;
    device _70* _m13;
    float4 _m14;
    float2 _m15;
    float _m16;
    float _m17;
    uint _m18;
    uint _m19;
};

struct _64
{
    float4 _m0;
    float4 _m1;
};

struct _66
{
    _64 _m0[1];
};

struct _68
{
    uint2 _m0[1];
};

struct _70
{
    uint _m0[1];
};

struct _71
{
    _63 _m0;
};

struct _76
{
    device _79* _m0;
    device _82* _m1;
    device _84* _m2;
    device _86* _m3;
    uint _m4;
    uint _m5;
    uint _m6;
    uint _m7;
    uint _m8;
    float _m9;
};

struct _77
{
    float4 _m0;
    float4 _m1;
    float4 _m2;
};

struct _79
{
    _77 _m0[1];
};

struct _80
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

struct _82
{
    _80 _m0[1];
};

struct _84
{
    uint _m0[1];
};

struct _86
{
    uint _m0[1];
};

struct _88
{
    _76 _m0[1];
};

struct _234
{
    float4x4 _m0;
    spvUnsafeArray<float4, 3> _m1;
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

struct gl_MeshPerVertexEXT
{
    float4 gl_Position [[position]];
};

constant uint3 gl_WorkGroupSize [[maybe_unused]] = uint3(32u, 1u, 1u);

struct spvPerVertex
{
    float4 gl_Position [[position]];
    float3 m_353 [[user(locn0)]];
    float3 m_359 [[user(locn1)]];
    float4 m_366 [[user(locn2)]];
    float2 m_373 [[user(locn3)]];
    uint m_381 [[user(locn4)]];
    float3 m_386 [[user(locn5)]];
};

struct spvPerPrimitive
{
    uint2 m_454 [[user(locn6)]];
};

using spvMesh_t = mesh<spvPerVertex, spvPerPrimitive, 128, 128, topology::triangle>;

static inline __attribute__((always_inline))
void _4(constant _51& _90, thread uint3& gl_WorkGroupID, threadgroup spvUnsafeArray<gl_MeshPerVertexEXT, 128>& gl_MeshVerticesEXT, threadgroup spvUnsafeArray<float3, 128>& _353, threadgroup spvUnsafeArray<float3, 128>& _359, threadgroup spvUnsafeArray<float4, 128>& _366, threadgroup spvUnsafeArray<float2, 128>& _373, threadgroup spvUnsafeArray<uint, 128>& _381, threadgroup spvUnsafeArray<float3, 128>& _386, thread uint& gl_LocalInvocationIndex, threadgroup spvUnsafeArray<uint3, 128>& gl_PrimitiveTriangleIndicesEXT, threadgroup spvUnsafeArray<uint2, 128>& _454, threadgroup uint2& spvMeshSizes)
{
    spvSetMeshOutputsEXT(gl_LocalInvocationIndex, spvMeshSizes, _90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_90._m1->_m0[gl_WorkGroupID.x].y]._m6, _90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_90._m1->_m0[gl_WorkGroupID.x].y]._m8);
    for (uint _798 = gl_LocalInvocationIndex; _798 < _90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_90._m1->_m0[gl_WorkGroupID.x].y]._m6; )
    {
        uint _538 = _90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_90._m1->_m0[gl_WorkGroupID.x].y]._m5 + _798;
        _15 _550;
        _550._m0 = _90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m0->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m2->_m0[_538]]._m0;
        _550._m1 = _90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m0->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m2->_m0[_538]]._m1;
        _550._m2 = _90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m0->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m2->_m0[_538]]._m2;
        _234 _563;
        _563._m0 = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m0;
        _563._m1[0] = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m1[0];
        _563._m1[1] = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m1[1];
        _563._m1[2] = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m1[2];
        _563._m2 = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m2;
        _563._m3 = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m3;
        _563._m4 = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m4;
        _563._m5 = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m5;
        _563._m6 = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m6;
        _563._m7 = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m7;
        _563._m8 = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m8;
        _563._m9 = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m9;
        _563._m10 = _90._m2->_m0[_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4]._m10;
        float4 _573 = _563._m0 * float4(_550._m0.xyz, 1.0);
        gl_MeshVerticesEXT[_798].gl_Position = _90._m0 * _573;
        _353[_798] = _573.xyz;
        _359[_798] = float3x3(float3(_563._m1[0].xyz), float3(_563._m1[1].xyz), float3(_563._m1[2].xyz)) * _550._m1.xyz;
        _366[_798] = float4(float3x3(_563._m0[0].xyz, _563._m0[1].xyz, _563._m0[2].xyz) * _550._m2.xyz, _550._m2.w * _563._m1[0].w);
        _373[_798] = float2(_550._m0.w, _550._m1.w);
        _381[_798] = _90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m4;
        _386[_798] = _550._m0.xyz;
        _798 += 32u;
        continue;
    }
    for (uint _799 = gl_LocalInvocationIndex; _799 < _90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_90._m1->_m0[gl_WorkGroupID.x].y]._m8; )
    {
        uint _695 = _90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m1->_m0[_90._m1->_m0[gl_WorkGroupID.x].y]._m7 + _799;
        gl_PrimitiveTriangleIndicesEXT[_799] = uint3(_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m3->_m0[_695] & 255u, (_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m3->_m0[_695] >> 8u) & 255u, (_90._m4->_m0[_90._m1->_m0[gl_WorkGroupID.x].x]._m3->_m0[_695] >> 16u) & 255u);
        _454[_799] = uint2(_90._m1->_m0[gl_WorkGroupID.x].y, _799);
        _799 += 32u;
        continue;
    }
}

[[mesh]] void main0(constant _51& _90 [[buffer(0)]], uint3 gl_WorkGroupID [[threadgroup_position_in_grid]], uint gl_LocalInvocationIndex [[thread_index_in_threadgroup]], spvMesh_t spvMesh)
{
    threadgroup uint2 spvMeshSizes;
    threadgroup spvUnsafeArray<gl_MeshPerVertexEXT, 128> gl_MeshVerticesEXT;
    threadgroup spvUnsafeArray<float3, 128> _353;
    threadgroup spvUnsafeArray<float3, 128> _359;
    threadgroup spvUnsafeArray<float4, 128> _366;
    threadgroup spvUnsafeArray<float2, 128> _373;
    threadgroup spvUnsafeArray<uint, 128> _381;
    threadgroup spvUnsafeArray<float3, 128> _386;
    threadgroup spvUnsafeArray<uint3, 128> gl_PrimitiveTriangleIndicesEXT;
    threadgroup spvUnsafeArray<uint2, 128> _454;
    if (gl_LocalInvocationIndex == 0) spvMeshSizes.y = 0u;
    _4(_90, gl_WorkGroupID, gl_MeshVerticesEXT, _353, _359, _366, _373, _381, _386, gl_LocalInvocationIndex, gl_PrimitiveTriangleIndicesEXT, _454, spvMeshSizes);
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
        spvV.gl_Position = gl_MeshVerticesEXT[spvVI].gl_Position;
        spvV.gl_Position.y = -(spvV.gl_Position.y);    // Invert Y-axis for Metal
        spvV.m_353 = _353[spvVI];
        spvV.m_359 = _359[spvVI];
        spvV.m_366 = _366[spvVI];
        spvV.m_373 = _373[spvVI];
        spvV.m_381 = _381[spvVI];
        spvV.m_386 = _386[spvVI];
        spvMesh.set_vertex(spvVI, spvV);
    }
    for (uint spvPI = gl_LocalInvocationIndex; spvPI < spvMeshSizes.y; spvPI += spvThreadCount)
    {
        spvMesh.set_index(spvPI * 3u + 0u, gl_PrimitiveTriangleIndicesEXT[spvPI].x);
        spvMesh.set_index(spvPI * 3u + 1u, gl_PrimitiveTriangleIndicesEXT[spvPI].y);
        spvMesh.set_index(spvPI * 3u + 2u, gl_PrimitiveTriangleIndicesEXT[spvPI].z);
        spvPerPrimitive spvP = {};
        spvP.m_454 = _454[spvPI];
        spvMesh.set_primitive(spvPI, spvP);
    }
}

