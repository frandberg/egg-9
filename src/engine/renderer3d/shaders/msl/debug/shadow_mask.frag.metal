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

template<typename T>
struct spvDescriptor
{
    T value;
};

template<typename T>
struct spvDescriptorArray
{
    spvDescriptorArray(const device spvDescriptor<T>* ptr) : ptr(&ptr->value)
    {
    }
    const device T& operator [] (size_t i) const
    {
        return ptr[i];
    }
    const device T* ptr;
};

struct Vertices;
struct Draws;
struct Frames;
struct PointLights;
struct ClusterCells;
struct ClusterLights;
struct Draw_1;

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

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> u_textures [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> u_samplers [[id(0)]][1] /* unsized array hack */;
};

struct main0_in
{
    float2 in_texcoord [[user(locn0)]];
    uint in_draw [[user(locn1)]];
};

fragment void main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant PushConstants& push_constants [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    Draw _59;
    _59.model = push_constants.draws->draws[in.in_draw].model;
    _59.normal_matrix[0] = push_constants.draws->draws[in.in_draw].normal_matrix[0];
    _59.normal_matrix[1] = push_constants.draws->draws[in.in_draw].normal_matrix[1];
    _59.normal_matrix[2] = push_constants.draws->draws[in.in_draw].normal_matrix[2];
    _59.base_color = push_constants.draws->draws[in.in_draw].base_color;
    _59.emissive_cutoff = push_constants.draws->draws[in.in_draw].emissive_cutoff;
    _59.factors = push_constants.draws->draws[in.in_draw].factors;
    _59.textures = push_constants.draws->draws[in.in_draw].textures;
    _59.more_textures = push_constants.draws->draws[in.in_draw].more_textures;
    _59.samplers = push_constants.draws->draws[in.in_draw].samplers;
    _59.more_samplers = push_constants.draws->draws[in.in_draw].more_samplers;
    _59.detail = push_constants.draws->draws[in.in_draw].detail;
    _59.detail_factors = push_constants.draws->draws[in.in_draw].detail_factors;
    Draw draw = _59;
    float alpha = draw.base_color.w;
    if (draw.textures.x != 4294967295u)
    {
        uint _80 = draw.textures.x;
        uint _91 = draw.samplers.x;
        alpha *= u_textures[_80].sample(u_samplers[_91], in.in_texcoord).w;
    }
    if (alpha < draw.emissive_cutoff.w)
    {
        discard_fragment();
    }
}

