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

struct PushConstants
{
    char _m0_pad[72];
    uint normals_index;
    uint sampler_index;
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
    float2 v_local [[user(locn0)]];
    float3 v_color [[user(locn1), flat]];
    float v_falloff [[user(locn2), flat]];
    float2 v_offset [[user(locn3)]];
    float v_height [[user(locn4), flat]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant PushConstants& push_constants [[buffer(2)]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    main0_out out = {};
    float reach = fast::max(1.0 - length(in.v_local), 0.0);
    float4 surface = u_textures[push_constants.normals_index].read(uint2(int2(gl_FragCoord.xy)), 0);
    float shade = 1.0;
    if (surface.z > 0.0)
    {
        float2 xy = (surface.xy * 2.0) - float2(1.0);
        float3 normal = float3(xy, sqrt(fast::max(1.0 - dot(xy, xy), 0.0)));
        float3 toward = fast::normalize(float3(-in.v_offset, in.v_height));
        shade = mix(1.0, fast::max(dot(normal, toward), 0.0), surface.z);
    }
    out.frag_color = float4((in.v_color * powr(reach, in.v_falloff)) * shade, 1.0);
    return out;
}

