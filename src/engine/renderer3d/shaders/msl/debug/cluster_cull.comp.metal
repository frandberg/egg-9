#pragma clang diagnostic ignored "-Wmissing-prototypes"
#pragma clang diagnostic ignored "-Wunused-variable"

#include <metal_stdlib>
#include <simd/simd.h>
#include <metal_atomic>

using namespace metal;

struct CullFrames;
struct ClusterChunks;
struct ClusterInstances;
struct Draws;
struct VisibleClusters;
struct ClusterArgs;
struct ClusterCounts;
struct Vertices;
struct Clusters;
struct ClusterIndices;
struct ClusterTriangles;
struct Cluster;

struct CullConstants
{
    device CullFrames* frames;
};

struct CullFrame
{
    float4 planes[6];
    float4 eye_pixels_per_unit;
    float w_per_depth;
    float w_constant;
    float max_pixels;
    uint counting;
    device ClusterChunks* chunks;
    device ClusterInstances* instances;
    device Draws* draws;
    device VisibleClusters* visible;
    device ClusterArgs* args;
    device ClusterCounts* counted;
};

struct ClusterChunks
{
    uint2 chunks[1];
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

struct Vertex
{
    float4 position_u;
    float4 normal_v;
    float4 tangent;
};

struct Vertices
{
    Vertex vertices[1];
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

struct VisibleClusters
{
    uint2 entries[1];
};

struct ClusterArgs
{
    uint words[1];
};

struct ClusterCounts
{
    uint counts[1];
};

struct CullFrames
{
    CullFrame frame;
};

struct Cluster_1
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
};

static inline __attribute__((always_inline))
float measurePixels(thread const float& deviation, thread const float3& center, thread const float& radius, constant CullConstants& push_constants)
{
    float4 eye = push_constants.frames->frame.eye_pixels_per_unit;
    float _distance = length(center - eye.xyz) - radius;
    float w = (push_constants.frames->frame.w_per_depth * _distance) + push_constants.frames->frame.w_constant;
    if (w <= 0.0)
    {
        return (deviation > 0.0) ? 3.4028230607370965250836333559001e+38 : 0.0;
    }
    return (deviation * eye.w) / w;
}

kernel void main0(constant CullConstants& push_constants [[buffer(0)]], uint3 gl_WorkGroupID [[threadgroup_position_in_grid]], uint3 gl_LocalInvocationID [[thread_position_in_threadgroup]])
{
    uint2 chunk = push_constants.frames->frame.chunks->chunks[gl_WorkGroupID.x];
    uint instance = chunk.x;
    uint at = chunk.y + gl_LocalInvocationID.x;
    if (at >= push_constants.frames->frame.instances->instances[instance].cluster_count)
    {
        return;
    }
    uint cluster_index = push_constants.frames->frame.instances->instances[instance].first_cluster + at;
    Cluster_1 _192;
    _192.bounds = push_constants.frames->frame.instances->instances[instance].clusters->clusters[cluster_index].bounds;
    _192.sphere = push_constants.frames->frame.instances->instances[instance].clusters->clusters[cluster_index].sphere;
    _192.parent_sphere = push_constants.frames->frame.instances->instances[instance].clusters->clusters[cluster_index].parent_sphere;
    _192.deviation = push_constants.frames->frame.instances->instances[instance].clusters->clusters[cluster_index].deviation;
    _192.parent_deviation = push_constants.frames->frame.instances->instances[instance].clusters->clusters[cluster_index].parent_deviation;
    _192.first_index = push_constants.frames->frame.instances->instances[instance].clusters->clusters[cluster_index].first_index;
    _192.vertex_count = push_constants.frames->frame.instances->instances[instance].clusters->clusters[cluster_index].vertex_count;
    _192.first_triangle = push_constants.frames->frame.instances->instances[instance].clusters->clusters[cluster_index].first_triangle;
    _192.triangle_count = push_constants.frames->frame.instances->instances[instance].clusters->clusters[cluster_index].triangle_count;
    Cluster_1 cluster = _192;
    uint draw_index = push_constants.frames->frame.instances->instances[instance].draw;
    float4x4 model = push_constants.frames->frame.draws->draws[draw_index].model;
    float scale = push_constants.frames->frame.instances->instances[instance].scale;
    float max_pixels = push_constants.frames->frame.max_pixels;
    float param = cluster.deviation * scale;
    float3 param_1 = (model * float4(cluster.sphere.xyz, 1.0)).xyz;
    float param_2 = cluster.sphere.w * scale;
    float own = measurePixels(param, param_1, param_2, push_constants);
    float param_3 = cluster.parent_deviation * scale;
    float3 param_4 = (model * float4(cluster.parent_sphere.xyz, 1.0)).xyz;
    float param_5 = cluster.parent_sphere.w * scale;
    float parent = measurePixels(param_3, param_4, param_5, push_constants);
    if ((own > max_pixels) || (parent <= max_pixels))
    {
        return;
    }
    float3 center = (model * float4(cluster.bounds.xyz, 1.0)).xyz;
    float radius = cluster.bounds.w * scale;
    for (int side = 0; side < 6; side++)
    {
        float4 plane = push_constants.frames->frame.planes[side];
        if ((dot(plane.xyz, center) + plane.w) < (-radius))
        {
            return;
        }
    }
    uint list = push_constants.frames->frame.instances->instances[instance].list;
    uint _351 = atomic_fetch_add_explicit((device atomic_uint*)&push_constants.frames->frame.args->words[(list * 4u) + 1u], 1u, memory_order_relaxed);
    uint slot = _351;
    uint offset = push_constants.frames->frame.instances->instances[instance].visible_offset;
    push_constants.frames->frame.visible->entries[offset + slot] = uint2(instance, cluster_index);
    if (push_constants.frames->frame.counting != 0u)
    {
        uint _386 = atomic_fetch_add_explicit((device atomic_uint*)&push_constants.frames->frame.counted->counts[0], 1u, memory_order_relaxed);
        uint _394 = atomic_fetch_add_explicit((device atomic_uint*)&push_constants.frames->frame.counted->counts[1], cluster.triangle_count, memory_order_relaxed);
    }
}

