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

struct Regions;
struct Members;
struct Region_1;

struct Region
{
    int4 rect;
    float4 outline_color;
    float4 edge_color;
    float2 toward_light;
    float outline_width;
    float edge_width;
    float shade_offset;
    float shade_darkness;
    uint first_member;
    uint member_count;
};

struct PushConstants
{
    float2 size;
    device Regions* regions;
    device Members* members;
    uint flat_index;
    uint ranks_index;
    uint shown_index;
    uint sampler_index;
};

struct Region_1
{
    int4 rect;
    float4 outline_color;
    float4 edge_color;
    float2 toward_light;
    float outline_width;
    float edge_width;
    float shade_offset;
    float shade_darkness;
    uint first_member;
    uint member_count;
};

struct Regions
{
    Region_1 regions[1];
};

struct Member
{
    float2 tone_from;
    float tone;
    float tone_distance;
    float2 edge_from;
    float edge_near;
    float edge_far;
    float shadow_offset;
    float shadow_darkness;
    uint flags;
    uint padding;
};

struct Members
{
    Member members[1];
};

constant spvUnsafeArray<uint, 6> _30 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
constant spvUnsafeArray<float2, 4> _81 = spvUnsafeArray<float2, 4>({ float2(-0.5), float2(0.5, -0.5), float2(0.5), float2(-0.5, 0.5) });

struct main0_out
{
    uint out_region [[user(locn0)]];
    float4 gl_Position [[position]];
};

static inline __attribute__((always_inline))
uint findQuadOfVertex(thread uint& gl_VertexIndex)
{
    return uint(int(gl_VertexIndex)) / 6u;
}

static inline __attribute__((always_inline))
uint findCornerOfVertex(thread uint& gl_VertexIndex)
{
    return _30[uint(int(gl_VertexIndex)) % 6u];
}

vertex main0_out main0(constant PushConstants& push_constants [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint index = findQuadOfVertex(gl_VertexIndex);
    Region _70;
    _70.rect = push_constants.regions->regions[index].rect;
    _70.outline_color = push_constants.regions->regions[index].outline_color;
    _70.edge_color = push_constants.regions->regions[index].edge_color;
    _70.toward_light = push_constants.regions->regions[index].toward_light;
    _70.outline_width = push_constants.regions->regions[index].outline_width;
    _70.edge_width = push_constants.regions->regions[index].edge_width;
    _70.shade_offset = push_constants.regions->regions[index].shade_offset;
    _70.shade_darkness = push_constants.regions->regions[index].shade_darkness;
    _70.first_member = push_constants.regions->regions[index].first_member;
    _70.member_count = push_constants.regions->regions[index].member_count;
    Region region = _70;
    float2 corner = _81[findCornerOfVertex(gl_VertexIndex)] + float2(0.5);
    float2 pixel = float2(region.rect.xy) + (corner * float2(region.rect.zw));
    out.out_region = index;
    out.gl_Position = float4(((pixel / push_constants.size) * 2.0) - float2(1.0), 0.0, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

