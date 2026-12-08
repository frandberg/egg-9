#pragma clang diagnostic ignored "-Wmissing-prototypes"

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct Vertices;
struct Draws;
struct Frames;
struct PointLights;
struct ClusterCells;
struct ClusterLights;
struct Vertex;

struct Vertex
{
    float4 position_u;
    float4 normal_v;
    float4 tangent;
};

struct PushConstants
{
    float4x4 view_projection;
    device Vertices* vertices;
    device Draws* draws;
    device Frames* frames;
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

struct main0_out
{
    float2 out_texcoord [[user(locn0)]];
    uint out_draw [[user(locn1)]];
    float4 gl_Position [[position]];
};

static inline __attribute__((always_inline))
void placeVertex(thread const Vertex& vertex0, thread const uint& draw_index, thread float2& out_texcoord, thread uint& out_draw, thread float4& gl_Position, constant PushConstants& push_constants)
{
    out_texcoord = float2(vertex0.position_u.w, vertex0.normal_v.w);
    out_draw = draw_index;
    gl_Position = (push_constants.view_projection * push_constants.draws->draws[draw_index].model) * float4(vertex0.position_u.xyz, 1.0);
}

vertex main0_out main0(constant PushConstants& push_constants [[buffer(0)]], uint gl_VertexIndex [[vertex_id]], uint gl_InstanceIndex [[instance_id]])
{
    main0_out out = {};
    Vertex _108;
    _108.position_u = push_constants.vertices->vertices[int(gl_VertexIndex)].position_u;
    _108.normal_v = push_constants.vertices->vertices[int(gl_VertexIndex)].normal_v;
    _108.tangent = push_constants.vertices->vertices[int(gl_VertexIndex)].tangent;
    Vertex param = _108;
    uint param_1 = uint(int(gl_InstanceIndex));
    placeVertex(param, param_1, out.out_texcoord, out.out_draw, out.gl_Position, push_constants);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

