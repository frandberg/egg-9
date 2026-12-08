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

struct VisibleClusters;
struct Draws;
struct Frames;
struct ClusterInstances;
struct PointLights;
struct ClusterCells;
struct ClusterLights;
struct Vertices;
struct Clusters;
struct ClusterIndices;
struct ClusterTriangles;
struct Vertex_1;
struct Draw;

struct ClusterDrawn
{
    uint instance;
    uint cluster;
    uint draw;
    uint vertex_count;
    uint triangle_count;
};

struct Vertex
{
    float4 position_u;
    float4 normal_v;
    float4 tangent;
};

struct Placed
{
    float4 position;
    float3 world;
    float3 normal;
    float4 tangent;
    float2 texcoord;
    float3 local;
};

struct PushConstants
{
    float4x4 view_projection;
    device VisibleClusters* visible;
    device Draws* draws;
    device Frames* frames;
    device ClusterInstances* instances;
};

struct VisibleClusters
{
    uint2 entries[1];
};

struct Draw
{
    float4x4 model;
    float4 normal_matrix[3];
    float4 base_color;
    float4 emissive_cutoff;
    float4 factors;
    uint4 textures;
    uint4 more_textures;
    uint4 samplers;
    uint4 more_samplers;
    uint4 detail;
    float4 detail_factors;
};

struct Draws
{
    Draw draws[1];
};

struct FrameData
{
    float4 ambient;
    float4 camera_position;
    float4 sun_direction;
    float4 sun_radiance;
    device PointLights* lights;
    uint light_count;
    uint shadow_map;
    float4x4 shadow_view_projection;
    float shadow_texel;
    float shadow_distance;
    uint shadow_sampler;
    uint alpha_to_coverage;
    device ClusterCells* cluster_cells;
    device ClusterLights* cluster_lights;
    float4 depth_axis;
    float2 cluster_tile;
    float cluster_slice_scale;
    float cluster_slice_bias;
    uint cluster_logarithmic;
    uint coloring;
};

struct PointLight
{
    float4 position_range;
    float4 radiance;
};

struct PointLights
{
    PointLight lights[1];
};

struct ClusterCells
{
    uint2 cells[1];
};

struct ClusterLights
{
    uint indices[1];
};

struct Frames
{
    FrameData frame;
};

struct ClusterInstance
{
    device Vertices* vertices;
    device Clusters* clusters;
    device ClusterIndices* indices;
    device ClusterTriangles* triangles;
    uint draw;
    uint list;
    uint visible_offset;
    uint first_cluster;
    uint cluster_count;
    float scale;
};

struct Vertex_1
{
    float4 position_u;
    float4 normal_v;
    float4 tangent;
};

struct Vertices
{
    Vertex_1 vertices[1];
};

struct Cluster
{
    float4 bounds;
    float4 sphere;
    float4 parent_sphere;
    float deviation;
    float parent_deviation;
    uint first_index;
    uint vertex_count;
    uint first_triangle;
    uint triangle_count;
    char _m0_final_padding[8];
};

struct Clusters
{
    Cluster clusters[1];
};

struct ClusterIndices
{
    uint indices[1];
};

struct ClusterTriangles
{
    uint triangles[1];
};

struct ClusterInstances
{
    ClusterInstance instances[1];
};

struct Draw_1
{
    float4x4 model;
    spvUnsafeArray<float4, 3> normal_matrix;
    float4 base_color;
    float4 emissive_cutoff;
    float4 factors;
    uint4 textures;
    uint4 more_textures;
    uint4 samplers;
    uint4 more_samplers;
    uint4 detail;
    float4 detail_factors;
};

struct gl_MeshPerVertexEXT
{
    float4 gl_Position [[position]];
};

constant uint3 gl_WorkGroupSize [[maybe_unused]] = uint3(32u, 1u, 1u);

struct spvPerVertex
{
    float4 gl_Position [[position]];
    float3 out_world [[user(locn0)]];
    float3 out_normal [[user(locn1)]];
    float4 out_tangent [[user(locn2)]];
    float2 out_texcoord [[user(locn3)]];
    uint out_draw [[user(locn4)]];
    float3 out_local [[user(locn5)]];
};

struct spvPerPrimitive
{
    uint2 out_part [[user(locn6)]];
};

using spvMesh_t = mesh<spvPerVertex, spvPerPrimitive, 128, 128, topology::triangle>;

static inline __attribute__((always_inline))
ClusterDrawn findClusterDrawn(constant PushConstants& push_constants, thread uint3& gl_WorkGroupID)
{
    uint2 entry = push_constants.visible->entries[gl_WorkGroupID.x];
    ClusterDrawn drawn;
    drawn.instance = entry.x;
    drawn.cluster = entry.y;
    drawn.draw = push_constants.instances->instances[entry.x].draw;
    drawn.vertex_count = push_constants.instances->instances[entry.x].clusters->clusters[entry.y].vertex_count;
    drawn.triangle_count = push_constants.instances->instances[entry.x].clusters->clusters[entry.y].triangle_count;
    return drawn;
}

static inline __attribute__((always_inline))
Vertex pullClusterVertex(thread const ClusterDrawn& drawn, thread const uint& at, constant PushConstants& push_constants)
{
    uint first = push_constants.instances->instances[drawn.instance].clusters->clusters[drawn.cluster].first_index;
    uint index = push_constants.instances->instances[drawn.instance].indices->indices[first + at];
    Vertex _196;
    _196.position_u = push_constants.instances->instances[drawn.instance].vertices->vertices[index].position_u;
    _196.normal_v = push_constants.instances->instances[drawn.instance].vertices->vertices[index].normal_v;
    _196.tangent = push_constants.instances->instances[drawn.instance].vertices->vertices[index].tangent;
    Vertex _195 = _196;
    return _195;
}

static inline __attribute__((always_inline))
Placed placeVertex(thread const Vertex& vertex0, thread const uint& draw_index, constant PushConstants& push_constants)
{
    Draw_1 _249;
    _249.model = push_constants.draws->draws[draw_index].model;
    _249.normal_matrix[0] = push_constants.draws->draws[draw_index].normal_matrix[0];
    _249.normal_matrix[1] = push_constants.draws->draws[draw_index].normal_matrix[1];
    _249.normal_matrix[2] = push_constants.draws->draws[draw_index].normal_matrix[2];
    _249.base_color = push_constants.draws->draws[draw_index].base_color;
    _249.emissive_cutoff = push_constants.draws->draws[draw_index].emissive_cutoff;
    _249.factors = push_constants.draws->draws[draw_index].factors;
    _249.textures = push_constants.draws->draws[draw_index].textures;
    _249.more_textures = push_constants.draws->draws[draw_index].more_textures;
    _249.samplers = push_constants.draws->draws[draw_index].samplers;
    _249.more_samplers = push_constants.draws->draws[draw_index].more_samplers;
    _249.detail = push_constants.draws->draws[draw_index].detail;
    _249.detail_factors = push_constants.draws->draws[draw_index].detail_factors;
    Draw_1 draw = _249;
    float4 world = draw.model * float4(vertex0.position_u.xyz, 1.0);
    float3x3 normal_matrix = float3x3(float3(draw.normal_matrix[0].xyz), float3(draw.normal_matrix[1].xyz), float3(draw.normal_matrix[2].xyz));
    Placed placed;
    placed.position = push_constants.view_projection * world;
    placed.world = world.xyz;
    placed.normal = normal_matrix * vertex0.normal_v.xyz;
    placed.tangent = float4(float3x3(draw.model[0].xyz, draw.model[1].xyz, draw.model[2].xyz) * vertex0.tangent.xyz, vertex0.tangent.w * draw.normal_matrix[0].w);
    placed.texcoord = float2(vertex0.position_u.w, vertex0.normal_v.w);
    placed.local = vertex0.position_u.xyz;
    return placed;
}

static inline __attribute__((always_inline))
void writeVertex(thread const uint& at, thread const Placed& placed, thread const uint& draw_index, threadgroup spvUnsafeArray<gl_MeshPerVertexEXT, 128>& gl_MeshVerticesEXT, threadgroup spvUnsafeArray<float3, 128>& out_world, threadgroup spvUnsafeArray<float3, 128>& out_normal, threadgroup spvUnsafeArray<float4, 128>& out_tangent, threadgroup spvUnsafeArray<float2, 128>& out_texcoord, threadgroup spvUnsafeArray<uint, 128>& out_draw, threadgroup spvUnsafeArray<float3, 128>& out_local)
{
    gl_MeshVerticesEXT[at].gl_Position = placed.position;
    out_world[at] = placed.world;
    out_normal[at] = placed.normal;
    out_tangent[at] = placed.tangent;
    out_texcoord[at] = placed.texcoord;
    out_draw[at] = draw_index;
    out_local[at] = placed.local;
}

static inline __attribute__((always_inline))
uint3 pullClusterTriangle(thread const ClusterDrawn& drawn, thread const uint& at, constant PushConstants& push_constants)
{
    uint first = push_constants.instances->instances[drawn.instance].clusters->clusters[drawn.cluster].first_triangle;
    uint corners = push_constants.instances->instances[drawn.instance].triangles->triangles[first + at];
    return uint3(corners & 255u, (corners >> 8u) & 255u, (corners >> 16u) & 255u);
}

static inline __attribute__((always_inline))
void _9(constant PushConstants& push_constants, thread uint3& gl_WorkGroupID, threadgroup spvUnsafeArray<gl_MeshPerVertexEXT, 128>& gl_MeshVerticesEXT, threadgroup spvUnsafeArray<float3, 128>& out_world, threadgroup spvUnsafeArray<float3, 128>& out_normal, threadgroup spvUnsafeArray<float4, 128>& out_tangent, threadgroup spvUnsafeArray<float2, 128>& out_texcoord, threadgroup spvUnsafeArray<uint, 128>& out_draw, threadgroup spvUnsafeArray<float3, 128>& out_local, thread uint& gl_LocalInvocationIndex, threadgroup spvUnsafeArray<uint3, 128>& gl_PrimitiveTriangleIndicesEXT, threadgroup spvUnsafeArray<uint2, 128>& out_part, threadgroup uint2& spvMeshSizes)
{
    ClusterDrawn drawn = findClusterDrawn(push_constants, gl_WorkGroupID);
    spvSetMeshOutputsEXT(gl_LocalInvocationIndex, spvMeshSizes, drawn.vertex_count, drawn.triangle_count);
    for (uint at = gl_LocalInvocationIndex; at < drawn.vertex_count; at += 32u)
    {
        ClusterDrawn param = drawn;
        uint param_1 = at;
        Vertex param_2 = pullClusterVertex(param, param_1, push_constants);
        uint param_3 = drawn.draw;
        uint param_4 = at;
        Placed param_5 = placeVertex(param_2, param_3, push_constants);
        uint param_6 = drawn.draw;
        writeVertex(param_4, param_5, param_6, gl_MeshVerticesEXT, out_world, out_normal, out_tangent, out_texcoord, out_draw, out_local);
    }
    for (uint at_1 = gl_LocalInvocationIndex; at_1 < drawn.triangle_count; at_1 += 32u)
    {
        ClusterDrawn param_7 = drawn;
        uint param_8 = at_1;
        gl_PrimitiveTriangleIndicesEXT[at_1] = pullClusterTriangle(param_7, param_8, push_constants);
        out_part[at_1] = uint2(drawn.cluster, at_1);
    }
}

[[mesh]] void main0(constant PushConstants& push_constants [[buffer(0)]], uint3 gl_WorkGroupID [[threadgroup_position_in_grid]], uint gl_LocalInvocationIndex [[thread_index_in_threadgroup]], spvMesh_t spvMesh)
{
    threadgroup uint2 spvMeshSizes;
    threadgroup spvUnsafeArray<gl_MeshPerVertexEXT, 128> gl_MeshVerticesEXT;
    threadgroup spvUnsafeArray<float3, 128> out_world;
    threadgroup spvUnsafeArray<float3, 128> out_normal;
    threadgroup spvUnsafeArray<float4, 128> out_tangent;
    threadgroup spvUnsafeArray<float2, 128> out_texcoord;
    threadgroup spvUnsafeArray<uint, 128> out_draw;
    threadgroup spvUnsafeArray<float3, 128> out_local;
    threadgroup spvUnsafeArray<uint3, 128> gl_PrimitiveTriangleIndicesEXT;
    threadgroup spvUnsafeArray<uint2, 128> out_part;
    if (gl_LocalInvocationIndex == 0) spvMeshSizes.y = 0u;
    _9(push_constants, gl_WorkGroupID, gl_MeshVerticesEXT, out_world, out_normal, out_tangent, out_texcoord, out_draw, out_local, gl_LocalInvocationIndex, gl_PrimitiveTriangleIndicesEXT, out_part, spvMeshSizes);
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
        spvV.out_world = out_world[spvVI];
        spvV.out_normal = out_normal[spvVI];
        spvV.out_tangent = out_tangent[spvVI];
        spvV.out_texcoord = out_texcoord[spvVI];
        spvV.out_draw = out_draw[spvVI];
        spvV.out_local = out_local[spvVI];
        spvMesh.set_vertex(spvVI, spvV);
    }
    for (uint spvPI = gl_LocalInvocationIndex; spvPI < spvMeshSizes.y; spvPI += spvThreadCount)
    {
        spvMesh.set_index(spvPI * 3u + 0u, gl_PrimitiveTriangleIndicesEXT[spvPI].x);
        spvMesh.set_index(spvPI * 3u + 1u, gl_PrimitiveTriangleIndicesEXT[spvPI].y);
        spvMesh.set_index(spvPI * 3u + 2u, gl_PrimitiveTriangleIndicesEXT[spvPI].z);
        spvPerPrimitive spvP = {};
        spvP.out_part = out_part[spvPI];
        spvMesh.set_primitive(spvPI, spvP);
    }
}

