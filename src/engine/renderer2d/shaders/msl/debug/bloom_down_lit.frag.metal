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
    uint source_index;
    uint sampler_index;
    float2 texel;
    uint first;
    uint extra_index0;
    uint extra_index1;
    float threshold;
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
float3 sampleSource(thread const float2& uv, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, constant Params& params)
{
    return u_textures[params.source_index].sample(u_samplers[params.sampler_index], uv).xyz;
}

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
float3 tap(thread const float2& uv, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, constant Params& params)
{
    float2 param = uv;
    float3 param_1 = sampleSource(param, u_textures, u_samplers, params);
    float2 param_2 = uv;
    uint param_3 = params.extra_index0;
    uint param_4 = params.extra_index1;
    uint param_5 = params.sampler_index;
    float3 color = sampleLit(param_1, param_2, param_3, param_4, param_5, u_textures, u_samplers);
    return fast::max(color - float3(params.threshold), float3(0.0));
}

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant Params& params [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    main0_out out = {};
    float2 param = in.v_texcoord;
    float2 param_1 = in.v_texcoord + float2((-params.texel.x) * 0.5, (-params.texel.y) * 0.5);
    float2 param_2 = in.v_texcoord + float2(params.texel.x * 0.5, (-params.texel.y) * 0.5);
    float2 param_3 = in.v_texcoord + float2((-params.texel.x) * 0.5, params.texel.y * 0.5);
    float2 param_4 = in.v_texcoord + float2(params.texel.x * 0.5, params.texel.y * 0.5);
    out.frag_color = float4((((((tap(param, u_textures, u_samplers, params) * 4.0) + tap(param_1, u_textures, u_samplers, params)) + tap(param_2, u_textures, u_samplers, params)) + tap(param_3, u_textures, u_samplers, params)) + tap(param_4, u_textures, u_samplers, params)) / float3(8.0), 1.0);
    return out;
}

