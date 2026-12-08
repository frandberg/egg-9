#pragma clang diagnostic ignored "-Wmissing-prototypes"

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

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

struct Vertex
{
    float4 position_u;
    float4 normal_v;
    float4 tangent;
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

struct main0_out
{
    float2 out_texcoord [[user(locn0)]];
    uint out_draw [[user(locn1)]];
    float4 gl_Position [[position]];
};

static inline __attribute__((always_inline))
bool pullClusterVertex(thread Vertex& vertex0, thread uint& draw_index, thread uint& cluster, constant PushConstants& push_constants, thread uint& gl_InstanceIndex, thread uint& gl_VertexIndex)
{
    uint2 entry = push_constants.visible->entries[int(gl_InstanceIndex)];
    draw_index = push_constants.instances->instances[entry.x].draw;
    cluster = entry.y;
    uint count = push_constants.instances->instances[entry.x].clusters->clusters[entry.y].triangle_count;
    if (uint(int(gl_VertexIndex)) >= (count * 3u))
    {
        return false;
    }
    uint first_triangle = push_constants.instances->instances[entry.x].clusters->clusters[entry.y].first_triangle;
    uint triangle = push_constants.instances->instances[entry.x].triangles->triangles[first_triangle + (uint(int(gl_VertexIndex)) / 3u)];
    uint corner = (triangle >> (8u * (uint(int(gl_VertexIndex)) % 3u))) & 255u;
    uint first = push_constants.instances->instances[entry.x].clusters->clusters[entry.y].first_index;
    uint index = push_constants.instances->instances[entry.x].indices->indices[first + corner];
    Vertex _240;
    _240.position_u = push_constants.instances->instances[entry.x].vertices->vertices[index].position_u;
    _240.normal_v = push_constants.instances->instances[entry.x].vertices->vertices[index].normal_v;
    _240.tangent = push_constants.instances->instances[entry.x].vertices->vertices[index].tangent;
    vertex0 = _240;
    return true;
}

static inline __attribute__((always_inline))
void placeVertex(thread const Vertex& vertex0, thread const uint& draw_index, thread float2& out_texcoord, thread uint& out_draw, thread float4& gl_Position, constant PushConstants& push_constants)
{
    out_texcoord = float2(vertex0.position_u.w, vertex0.normal_v.w);
    out_draw = draw_index;
    gl_Position = (push_constants.view_projection * push_constants.draws->draws[draw_index].model) * float4(vertex0.position_u.xyz, 1.0);
}

vertex main0_out main0(constant PushConstants& push_constants [[buffer(0)]], uint gl_InstanceIndex [[instance_id]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    Vertex param;
    uint param_1;
    uint param_2;
    bool _250 = pullClusterVertex(param, param_1, param_2, push_constants, gl_InstanceIndex, gl_VertexIndex);
    Vertex vertex0 = param;
    uint draw_index = param_1;
    uint cluster = param_2;
    if (_250)
    {
        Vertex param_3 = vertex0;
        uint param_4 = draw_index;
        placeVertex(param_3, param_4, out.out_texcoord, out.out_draw, out.gl_Position, push_constants);
    }
    else
    {
        out.out_draw = draw_index;
        out.gl_Position = float4(2.0, 2.0, 2.0, 1.0);
    }
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

