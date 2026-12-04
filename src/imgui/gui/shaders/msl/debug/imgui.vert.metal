#pragma clang diagnostic ignored "-Wmissing-prototypes"

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct Words;

struct PushConstants
{
    float2 scale;
    float2 translate;
    device Words* vertices;
    device Words* indices;
    uint vertex_base;
    uint texture_index;
    uint decode_srgb;
    uint sampler_index;
};

struct Words
{
    uint words[1];
};

struct main0_out
{
    float2 out_texcoord [[user(locn0)]];
    float4 out_color [[user(locn1)]];
    uint out_texture_index [[user(locn2)]];
    float4 gl_Position [[position]];
};

static inline __attribute__((always_inline))
float3 srgbToLinear(thread const float3& c)
{
    return select(c / float3(12.9200000762939453125), powr((c + float3(0.054999999701976776123046875)) / float3(1.05499994754791259765625), float3(2.400000095367431640625)), c > float3(0.040449999272823333740234375));
}

vertex main0_out main0(constant PushConstants& push_constants [[buffer(0)]], uint gl_VertexIndex [[vertex_id]])
{
    main0_out out = {};
    uint position = uint(int(gl_VertexIndex));
    uint index_word = push_constants.indices->words[position >> uint(1)];
    uint index = (index_word >> ((position & 1u) * 16u)) & 65535u;
    uint base = (push_constants.vertex_base + index) * 5u;
    float2 pos = float2(as_type<float>(push_constants.vertices->words[base]), as_type<float>(push_constants.vertices->words[base + 1u]));
    float2 uv = float2(as_type<float>(push_constants.vertices->words[base + 2u]), as_type<float>(push_constants.vertices->words[base + 3u]));
    float4 color = unpack_unorm4x8_to_float(push_constants.vertices->words[base + 4u]);
    if (push_constants.decode_srgb != 0u)
    {
        float3 param = color.xyz;
        float3 _139 = srgbToLinear(param);
        color.x = _139.x;
        color.y = _139.y;
        color.z = _139.z;
    }
    out.out_texcoord = uv;
    out.out_color = color;
    out.out_texture_index = push_constants.texture_index;
    out.gl_Position = float4((pos * push_constants.scale) + push_constants.translate, 0.0, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

