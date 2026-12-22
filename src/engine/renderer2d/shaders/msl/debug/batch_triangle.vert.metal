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

struct Triangles;
struct Triangle_1;

struct Triangle
{
    spvUnsafeArray<float2, 3> corners;
    float depth;
    uint texture_and_flags;
    spvUnsafeArray<float2, 3> texcoords;
    uint normal_index;
    uint extra;
    float4 tint;
    float4 axes;
};

struct PushConstants
{
    float4x4 view_projection;
    device Triangles* triangles;
    uint linear_sampler;
    uint nearest_sampler;
};

struct Triangle_1
{
    float2 corners[3];
    float depth;
    uint texture_and_flags;
    float2 texcoords[3];
    uint normal_index;
    uint extra;
    float4 tint;
    float4 axes;
};

struct Triangles
{
    Triangle_1 triangles[1];
};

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

vertex main0_out main0(constant PushConstants& push_constants [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint corner = uint(int(gl_VertexIndex)) % 3u;
    uint _42 = uint(int(gl_VertexIndex)) / 3u;
    Triangle _46;
    _46.corners[0] = push_constants.triangles->triangles[_42].corners[0];
    _46.corners[1] = push_constants.triangles->triangles[_42].corners[1];
    _46.corners[2] = push_constants.triangles->triangles[_42].corners[2];
    _46.depth = push_constants.triangles->triangles[_42].depth;
    _46.texture_and_flags = push_constants.triangles->triangles[_42].texture_and_flags;
    _46.texcoords[0] = push_constants.triangles->triangles[_42].texcoords[0];
    _46.texcoords[1] = push_constants.triangles->triangles[_42].texcoords[1];
    _46.texcoords[2] = push_constants.triangles->triangles[_42].texcoords[2];
    _46.normal_index = push_constants.triangles->triangles[_42].normal_index;
    _46.extra = push_constants.triangles->triangles[_42].extra;
    _46.tint = push_constants.triangles->triangles[_42].tint;
    _46.axes = push_constants.triangles->triangles[_42].axes;
    Triangle triangle = _46;
    out.out_texcoord = triangle.texcoords[corner];
    out.out_texture_index = triangle.texture_and_flags & 16777215u;
    out.out_flags = triangle.texture_and_flags & 4278190080u;
    out.out_normal_index = triangle.normal_index;
    out.out_axes = triangle.axes;
    out.out_color = triangle.tint;
    out.out_field_range = 0.0;
    out.out_local = float2(0.0);
    out.out_ellipse_hole = 0.0;
    out.out_extra = triangle.extra;
    out.out_box = float4(0.0);
    out.gl_Position = push_constants.view_projection * float4(triangle.corners[corner], triangle.depth, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

