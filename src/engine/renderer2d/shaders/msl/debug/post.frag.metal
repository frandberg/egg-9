#pragma clang diagnostic ignored "-Wmissing-prototypes"

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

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

struct Params
{
    uint encode_srgb;
    uint source_index;
    uint sampler_index;
    float exposure;
    uint tonemap;
    uint lit;
    uint light_index;
    uint mask_index;
    uint bloom;
    uint bloom_index;
    float bloom_intensity;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> u_textures [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> u_samplers [[id(0)]][1] /* unsized array hack */;
};

struct main0_out
{
    float4 frag_color [[color(0)]];
};

struct main0_in
{
    float2 v_texcoord [[user(locn0)]];
};

static inline __attribute__((always_inline))
float3 lit(thread const float3& color, thread const float3& light, thread const float& unlit)
{
    return color * mix(light, float3(1.0), float3(unlit));
}

static inline __attribute__((always_inline))
float3 sampleLit(thread const float3& color, thread const float2& uv, thread const uint& light_index, thread const uint& mask_index, thread const uint& sampler_index, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers)
{
    float3 light = u_textures[light_index].sample(u_samplers[sampler_index], uv).xyz;
    float unlit = u_textures[mask_index].sample(u_samplers[sampler_index], uv).x;
    float3 param = color;
    float3 param_1 = light;
    float param_2 = unlit;
    return lit(param, param_1, param_2);
}

static inline __attribute__((always_inline))
float3 tonemapped(thread const float3& color, thread const uint& tonemap)
{
    if (tonemap == 1u)
    {
        return color / (float3(1.0) + color);
    }
    if (tonemap == 2u)
    {
        return fast::clamp((color * ((color * 2.5099999904632568359375) + float3(0.02999999932944774627685546875))) / ((color * ((color * 2.4300000667572021484375) + float3(0.589999973773956298828125))) + float3(0.14000000059604644775390625)), float3(0.0), float3(1.0));
    }
    return color;
}

static inline __attribute__((always_inline))
float3 linearToSrgb(thread const float3& linear)
{
    float3 cutoff = step(float3(0.003130800090730190277099609375), linear);
    float3 low = linear * 12.9200000762939453125;
    float3 high = (powr(fast::max(linear, float3(0.0)), float3(0.4166666567325592041015625)) * 1.05499994754791259765625) - float3(0.054999999701976776123046875);
    return mix(low, high, cutoff);
}

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant Params& params [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    main0_out out = {};
    float4 color = u_textures[params.source_index].sample(u_samplers[params.sampler_index], in.v_texcoord);
    if (params.lit != 0u)
    {
        float3 param = color.xyz;
        float2 param_1 = in.v_texcoord;
        uint param_2 = params.light_index;
        uint param_3 = params.mask_index;
        uint param_4 = params.sampler_index;
        float3 _211 = sampleLit(param, param_1, param_2, param_3, param_4, u_textures, u_samplers);
        color.x = _211.x;
        color.y = _211.y;
        color.z = _211.z;
    }
    if (params.bloom != 0u)
    {
        float4 _242 = color;
        float3 _244 = _242.xyz + (u_textures[params.bloom_index].sample(u_samplers[params.sampler_index], in.v_texcoord).xyz * params.bloom_intensity);
        color.x = _244.x;
        color.y = _244.y;
        color.z = _244.z;
    }
    float3 param_5 = color.xyz * params.exposure;
    uint param_6 = params.tonemap;
    float3 _262 = tonemapped(param_5, param_6);
    color.x = _262.x;
    color.y = _262.y;
    color.z = _262.z;
    if (params.encode_srgb != 0u)
    {
        float3 param_7 = color.xyz;
        float3 _278 = linearToSrgb(param_7);
        color.x = _278.x;
        color.y = _278.y;
        color.z = _278.z;
    }
    out.frag_color = color;
    return out;
}

