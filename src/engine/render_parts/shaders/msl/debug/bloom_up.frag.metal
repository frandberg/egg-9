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
float3 sampleSource(thread const float2& uv, const spvDescriptorArray<texture2d<float>> u_textures, constant Params& params, const spvDescriptorArray<sampler> u_samplers)
{
    return u_textures[params.source_index].sample(u_samplers[params.sampler_index], uv).xyz;
}

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant Params& params [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    main0_out out = {};
    float2 t = params.texel;
    float2 param = in.v_texcoord + float2((-t.x) * 2.0, 0.0);
    float3 sum = sampleSource(param, u_textures, params, u_samplers);
    float2 param_1 = in.v_texcoord + float2(-t.x, t.y);
    sum += (sampleSource(param_1, u_textures, params, u_samplers) * 2.0);
    float2 param_2 = in.v_texcoord + float2(0.0, t.y * 2.0);
    sum += sampleSource(param_2, u_textures, params, u_samplers);
    float2 param_3 = in.v_texcoord + float2(t.x, t.y);
    sum += (sampleSource(param_3, u_textures, params, u_samplers) * 2.0);
    float2 param_4 = in.v_texcoord + float2(t.x * 2.0, 0.0);
    sum += sampleSource(param_4, u_textures, params, u_samplers);
    float2 param_5 = in.v_texcoord + float2(t.x, -t.y);
    sum += (sampleSource(param_5, u_textures, params, u_samplers) * 2.0);
    float2 param_6 = in.v_texcoord + float2(0.0, (-t.y) * 2.0);
    sum += sampleSource(param_6, u_textures, params, u_samplers);
    float2 param_7 = in.v_texcoord + float2(-t.x, -t.y);
    sum += (sampleSource(param_7, u_textures, params, u_samplers) * 2.0);
    out.frag_color = float4(sum / float3(12.0), 1.0);
    return out;
}

