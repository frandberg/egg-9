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
struct Vertex;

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
};

struct PushConstants
{
    float4x4 view_projection;
    device Vertices* vertices;
    device Draws* draws;
    device Frames* frames;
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

struct Vertex_1
{
    float4 position_u;
    float4 normal_v;
    float4 tangent;
};

struct main0_out
{
    float3 out_world [[user(locn0)]];
    float3 out_normal [[user(locn1)]];
    float4 out_tangent [[user(locn2)]];
    float2 out_texcoord [[user(locn3)]];
    uint out_draw [[user(locn4)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant PushConstants& push_constants [[buffer(0)]], uint gl_InstanceIndex [[instance_id]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    Draw _57;
    _57.model = push_constants.draws->draws[int(gl_InstanceIndex)].model;
    _57.normal_matrix[0] = push_constants.draws->draws[int(gl_InstanceIndex)].normal_matrix[0];
    _57.normal_matrix[1] = push_constants.draws->draws[int(gl_InstanceIndex)].normal_matrix[1];
    _57.normal_matrix[2] = push_constants.draws->draws[int(gl_InstanceIndex)].normal_matrix[2];
    _57.base_color = push_constants.draws->draws[int(gl_InstanceIndex)].base_color;
    _57.emissive_cutoff = push_constants.draws->draws[int(gl_InstanceIndex)].emissive_cutoff;
    _57.factors = push_constants.draws->draws[int(gl_InstanceIndex)].factors;
    _57.textures = push_constants.draws->draws[int(gl_InstanceIndex)].textures;
    _57.more_textures = push_constants.draws->draws[int(gl_InstanceIndex)].more_textures;
    _57.samplers = push_constants.draws->draws[int(gl_InstanceIndex)].samplers;
    _57.more_samplers = push_constants.draws->draws[int(gl_InstanceIndex)].more_samplers;
    Draw draw = _57;
    Vertex_1 _70;
    _70.position_u = push_constants.vertices->vertices[int(gl_VertexIndex)].position_u;
    _70.normal_v = push_constants.vertices->vertices[int(gl_VertexIndex)].normal_v;
    _70.tangent = push_constants.vertices->vertices[int(gl_VertexIndex)].tangent;
    Vertex_1 vertex0 = _70;
    float4 world = draw.model * float4(vertex0.position_u.xyz, 1.0);
    float3x3 normal_matrix = float3x3(float3(draw.normal_matrix[0].xyz), float3(draw.normal_matrix[1].xyz), float3(draw.normal_matrix[2].xyz));
    out.out_world = world.xyz;
    out.out_normal = normal_matrix * vertex0.normal_v.xyz;
    out.out_tangent = float4(float3x3(draw.model[0].xyz, draw.model[1].xyz, draw.model[2].xyz) * vertex0.tangent.xyz, vertex0.tangent.w * draw.normal_matrix[0].w);
    out.out_texcoord = float2(vertex0.position_u.w, vertex0.normal_v.w);
    out.out_draw = uint(int(gl_InstanceIndex));
    out.gl_Position = push_constants.view_projection * world;
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

