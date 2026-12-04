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

struct Lights;
struct Light_1;

struct Light
{
    float2 center;
    float radius;
    float intensity;
    float3 color;
    float falloff;
    float height;
};

struct PushConstants
{
    float4x4 view_projection;
    device Lights* lights;
};

struct Light_1
{
    float2 center;
    float radius;
    float intensity;
    packed_float3 color;
    float falloff;
    float height;
    char _m0_final_padding[12];
};

struct Lights
{
    Light_1 lights[1];
};

constant spvUnsafeArray<uint, 6> _28 = spvUnsafeArray<uint, 6>({ 0u, 1u, 2u, 2u, 3u, 0u });
constant spvUnsafeArray<float2, 4> _74 = spvUnsafeArray<float2, 4>({ float2(-0.5), float2(0.5, -0.5), float2(0.5), float2(-0.5, 0.5) });

struct main0_out
{
    float2 out_local [[user(locn0)]];
    float3 out_color [[user(locn1)]];
    float out_falloff [[user(locn2)]];
    float2 out_offset [[user(locn3)]];
    float out_height [[user(locn4)]];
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
    return _28[uint(int(gl_VertexIndex)) % 6u];
}

vertex main0_out main0(constant PushConstants& push_constants [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint _59 = findQuadOfVertex(gl_VertexIndex);
    Light _63;
    _63.center = push_constants.lights->lights[_59].center;
    _63.radius = push_constants.lights->lights[_59].radius;
    _63.intensity = push_constants.lights->lights[_59].intensity;
    _63.color = float3(push_constants.lights->lights[_59].color);
    _63.falloff = push_constants.lights->lights[_59].falloff;
    _63.height = push_constants.lights->lights[_59].height;
    Light light = _63;
    float2 local = _74[findCornerOfVertex(gl_VertexIndex)] * 2.0;
    out.out_local = local;
    out.out_color = light.color * light.intensity;
    out.out_falloff = light.falloff;
    out.out_offset = local * light.radius;
    out.out_height = light.height;
    out.gl_Position = push_constants.view_projection * float4(light.center + (local * light.radius), 0.0, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

