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

struct Lines;
struct Line_1;

struct Line
{
    float4 from_width;
    float4 to;
    float4 color;
};

struct PushConstants
{
    float4x4 view_projection;
    device Lines* lines;
    float2 size;
    uint encode_srgb;
};

struct Line_1
{
    float4 from_width;
    float4 to;
    float4 color;
};

struct Lines
{
    Line_1 lines[1];
};

constant spvUnsafeArray<uint, 6> _46 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 1u, 3u });

struct main0_out
{
    float4 out_color [[user(locn0)]];
    float2 out_position [[user(locn1)]];
    float2 out_extent [[user(locn2)]];
    float4 gl_Position [[position]];
};

vertex main0_out main0(constant PushConstants& push_constants [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    int _33 = int(gl_VertexIndex) / 6;
    Line _37;
    _37.from_width = push_constants.lines->lines[_33].from_width;
    _37.to = push_constants.lines->lines[_33].to;
    _37.color = push_constants.lines->lines[_33].color;
    Line line = _37;
    uint corner = _46[int(gl_VertexIndex) % 6];
    float4 start = push_constants.view_projection * float4(line.from_width.xyz, 1.0);
    float4 end = push_constants.view_projection * float4(line.to.xyz, 1.0);
    bool _84 = start.z < 0.0;
    bool _90;
    if (_84)
    {
        _90 = end.z < 0.0;
    }
    else
    {
        _90 = _84;
    }
    if (_90)
    {
        out.gl_Position = float4(2.0, 2.0, 2.0, 1.0);
        out.out_color = float4(0.0);
        out.out_position = float2(0.0);
        out.out_extent = float2(0.0);
        out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
        return out;
    }
    if (start.z < 0.0)
    {
        start = mix(start, end, float4(start.z / (start.z - end.z)));
    }
    if (end.z < 0.0)
    {
        end = mix(end, start, float4(end.z / (end.z - start.z)));
    }
    float2 half_size = push_constants.size * 0.5;
    float2 start_pixels = (start.xy / float2(start.w)) * half_size;
    float2 end_pixels = (end.xy / float2(end.w)) * half_size;
    float2 along = end_pixels - start_pixels;
    float length_pixels = length(along);
    float2 _178;
    if (length_pixels > 9.9999999747524270787835121154785e-07)
    {
        _178 = along / float2(length_pixels);
    }
    else
    {
        _178 = float2(1.0, 0.0);
    }
    along = _178;
    float2 across = float2(-along.y, along.x);
    float half_width = line.from_width.w * 0.5;
    float reach = half_width + 0.5;
    bool at_end = corner >= 2u;
    float4 at = at_end ? end : start;
    float _215;
    if ((corner % 2u) == 0u)
    {
        _215 = -reach;
    }
    else
    {
        _215 = reach;
    }
    float side = _215;
    float _225;
    if (at_end)
    {
        _225 = reach;
    }
    else
    {
        _225 = -reach;
    }
    float past = _225;
    float2 offset = (across * side) + (along * past);
    out.out_position = float2((at_end ? length_pixels : 0.0) + past, side);
    out.out_extent = float2(length_pixels, half_width);
    out.gl_Position = float4(at.xy + ((offset / half_size) * at.w), at.z - (9.9999997473787516355514526367188e-05 * at.w), at.w);
    out.out_color = line.color;
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

