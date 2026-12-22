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

struct Quads;
struct Quad_1;

struct Quad
{
    float4 axes;
    float3 origin;
    uint texture_and_flags;
    float4 source;
    float4 tint;
    uint normal_index;
    float field_range;
    float ellipse_hole;
    uint extra;
};

struct PushConstants
{
    float4x4 view_projection;
    device Quads* quads;
    uint linear_sampler;
    uint nearest_sampler;
    char _m4_pad[16];
    float2 target_size;
};

struct Quad_1
{
    float4 axes;
    packed_float3 origin;
    uint texture_and_flags;
    float4 source;
    float4 tint;
    uint normal_index;
    float field_range;
    float ellipse_hole;
    uint extra;
};

struct Quads
{
    Quad_1 quads[1];
};

constant spvUnsafeArray<uint, 6> _36 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
constant spvUnsafeArray<float2, 4> _104 = spvUnsafeArray<float2, 4>({ float2(-0.5), float2(0.5, -0.5), float2(0.5), float2(-0.5, 0.5) });
constant spvUnsafeArray<float2, 4> _252 = spvUnsafeArray<float2, 4>({ float2(0.0, 1.0), float2(1.0), float2(1.0, 0.0), float2(0.0) });

struct main0_out
{
    float2 out_texcoord [[user(locn0)]];
    uint out_texture_index [[user(locn1)]];
    float4 out_color [[user(locn2)]];
    uint out_flags [[user(locn3)]];
    uint out_normal_index [[user(locn4)]];
    float4 out_axes [[user(locn5)]];
    float out_field_range [[user(locn6)]];
    float2 out_local [[user(locn7)]];
    float out_ellipse_hole [[user(locn8)]];
    uint out_extra [[user(locn9)]];
    float4 out_box [[user(locn10)]];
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
    return _36[uint(int(gl_VertexIndex)) % 6u];
}

static inline __attribute__((always_inline))
float2 normalizeOrZero(thread const float2& v)
{
    float length_squared = dot(v, v);
    float2 _56;
    if (length_squared > 0.0)
    {
        _56 = v * rsqrt(length_squared);
    }
    else
    {
        _56 = float2(0.0);
    }
    return _56;
}

vertex main0_out main0(constant PushConstants& push_constants [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint quad_index = findQuadOfVertex(gl_VertexIndex);
    uint corner = findCornerOfVertex(gl_VertexIndex);
    Quad _94;
    _94.axes = push_constants.quads->quads[quad_index].axes;
    _94.origin = float3(push_constants.quads->quads[quad_index].origin);
    _94.texture_and_flags = push_constants.quads->quads[quad_index].texture_and_flags;
    _94.source = push_constants.quads->quads[quad_index].source;
    _94.tint = push_constants.quads->quads[quad_index].tint;
    _94.normal_index = push_constants.quads->quads[quad_index].normal_index;
    _94.field_range = push_constants.quads->quads[quad_index].field_range;
    _94.ellipse_hole = push_constants.quads->quads[quad_index].ellipse_hole;
    _94.extra = push_constants.quads->quads[quad_index].extra;
    Quad quad = _94;
    float2 local = _104[corner];
    uint flags = quad.texture_and_flags & 4278190080u;
    bool _119 = (flags & 1073741824u) != 0u;
    bool _126;
    if (_119)
    {
        _126 = (flags & 83886080u) != 0u;
    }
    else
    {
        _126 = _119;
    }
    if (_126)
    {
        float4 center = push_constants.view_projection * float4(quad.origin, 1.0);
        float2 to_pixels = (push_constants.target_size * 0.5) / float2(fast::max(abs(center.w), 9.9999999747524270787835121154785e-07));
        float2 x_pixels = (push_constants.view_projection * float4(quad.axes.xy, 0.0, 0.0)).xy * to_pixels;
        float2 y_pixels = (push_constants.view_projection * float4(quad.axes.zw, 0.0, 0.0)).xy * to_pixels;
        float2 pixel = float2(1.0) / fast::max(float2(length(x_pixels), length(y_pixels)), float2(9.9999999747524270787835121154785e-07));
        local *= (float2(1.0) + (fast::min(pixel, float2(1000000.0)) * 2.0));
    }
    float3 world = float3((quad.axes.xy * local.x) + (quad.axes.zw * local.y), 0.0) + quad.origin;
    bool rotated = (quad.texture_and_flags & 2147483648u) != 0u;
    uint _231;
    if (rotated)
    {
        _231 = (corner + 3u) % 4u;
    }
    else
    {
        _231 = corner;
    }
    uint sample_corner = _231;
    out.out_texcoord = quad.source.xy + (quad.source.zw * _252[sample_corner]);
    out.out_texture_index = quad.texture_and_flags & 16777215u;
    out.out_flags = quad.texture_and_flags & 4278190080u;
    out.out_normal_index = quad.normal_index;
    float2 param = quad.axes.xy;
    float2 param_1 = quad.axes.zw;
    out.out_axes = float4(normalizeOrZero(param), normalizeOrZero(param_1));
    out.out_color = quad.tint;
    out.out_field_range = quad.field_range;
    out.out_local = local;
    out.out_ellipse_hole = quad.ellipse_hole;
    out.out_extra = quad.extra;
    out.out_box = quad.source;
    out.gl_Position = push_constants.view_projection * float4(world, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

