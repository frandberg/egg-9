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
    if (params.bloom != 0u)
    {
        float4 _156 = color;
        float3 _158 = _156.xyz + (u_textures[params.bloom_index].sample(u_samplers[params.sampler_index], in.v_texcoord).xyz * params.bloom_intensity);
        color.x = _158.x;
        color.y = _158.y;
        color.z = _158.z;
    }
    float3 param = color.xyz * params.exposure;
    uint param_1 = params.tonemap;
    float3 _177 = tonemapped(param, param_1);
    color.x = _177.x;
    color.y = _177.y;
    color.z = _177.z;
    if (params.encode_srgb != 0u)
    {
        float3 param_2 = color.xyz;
        float3 _193 = linearToSrgb(param_2);
        color.x = _193.x;
        color.y = _193.y;
        color.z = _193.z;
    }
    out.frag_color = float4(color.xyz, 1.0);
    return out;
}

