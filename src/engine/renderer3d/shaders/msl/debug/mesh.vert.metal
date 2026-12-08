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
};

struct Vertices;
struct Draws;
struct Frames;
struct PointLights;
struct ClusterCells;
struct ClusterLights;
struct Draw_1;
struct Vertex_1;

struct Vertex
{
    float4 position_u;
    float4 normal_v;
    float4 tangent;
};

struct Draw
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

struct Draw_1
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
    Draw_1 draws[1];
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
    float3 out_world [[user(locn0)]];
    float3 out_normal [[user(locn1)]];
    float4 out_tangent [[user(locn2)]];
    float2 out_texcoord [[user(locn3)]];
    uint out_draw [[user(locn4)]];
    float3 out_local [[user(locn5)]];
    uint2 out_part [[user(locn6)]];
    float4 gl_Position [[position]];
};

static inline __attribute__((always_inline))
void placeVertex(thread const Vertex& vertex0, thread const uint& draw_index, constant PushConstants& push_constants, thread float3& out_world, thread float3& out_normal, thread float4& out_tangent, thread float2& out_texcoord, thread uint& out_draw, thread float3& out_local, thread uint2& out_part, thread uint& gl_VertexIndex, thread float4& gl_Position)
{
    Draw _65;
    _65.model = push_constants.draws->draws[draw_index].model;
    _65.normal_matrix[0] = push_constants.draws->draws[draw_index].normal_matrix[0];
    _65.normal_matrix[1] = push_constants.draws->draws[draw_index].normal_matrix[1];
    _65.normal_matrix[2] = push_constants.draws->draws[draw_index].normal_matrix[2];
    _65.base_color = push_constants.draws->draws[draw_index].base_color;
    _65.emissive_cutoff = push_constants.draws->draws[draw_index].emissive_cutoff;
    _65.factors = push_constants.draws->draws[draw_index].factors;
    _65.textures = push_constants.draws->draws[draw_index].textures;
    _65.more_textures = push_constants.draws->draws[draw_index].more_textures;
    _65.samplers = push_constants.draws->draws[draw_index].samplers;
    _65.more_samplers = push_constants.draws->draws[draw_index].more_samplers;
    _65.detail = push_constants.draws->draws[draw_index].detail;
    _65.detail_factors = push_constants.draws->draws[draw_index].detail_factors;
    Draw draw = _65;
    float4 world = draw.model * float4(vertex0.position_u.xyz, 1.0);
    float3x3 normal_matrix = float3x3(float3(draw.normal_matrix[0].xyz), float3(draw.normal_matrix[1].xyz), float3(draw.normal_matrix[2].xyz));
    out_world = world.xyz;
    out_normal = normal_matrix * vertex0.normal_v.xyz;
    out_tangent = float4(float3x3(draw.model[0].xyz, draw.model[1].xyz, draw.model[2].xyz) * vertex0.tangent.xyz, vertex0.tangent.w * draw.normal_matrix[0].w);
    out_texcoord = float2(vertex0.position_u.w, vertex0.normal_v.w);
    out_draw = draw_index;
    out_local = vertex0.position_u.xyz;
    out_part = uint2(2147483648u | draw.more_textures.z, uint(int(gl_VertexIndex)));
    gl_Position = push_constants.view_projection * world;
}

vertex main0_out main0(constant PushConstants& push_constants [[buffer(0)]], uint gl_VertexIndex [[vertex_id]], uint gl_InstanceIndex [[instance_id]])
{
    main0_out out = {};
    Vertex _192;
    _192.position_u = push_constants.vertices->vertices[int(gl_VertexIndex)].position_u;
    _192.normal_v = push_constants.vertices->vertices[int(gl_VertexIndex)].normal_v;
    _192.tangent = push_constants.vertices->vertices[int(gl_VertexIndex)].tangent;
    Vertex param = _192;
    uint param_1 = uint(int(gl_InstanceIndex));
    placeVertex(param, param_1, push_constants, out.out_world, out.out_normal, out.out_tangent, out.out_texcoord, out.out_draw, out.out_local, out.out_part, gl_VertexIndex, out.gl_Position);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

