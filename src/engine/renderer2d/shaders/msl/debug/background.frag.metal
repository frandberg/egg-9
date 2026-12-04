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

struct Layer
{
    float2 ndc_x;
    float2 ndc_y;
    float2 camera;
    float2 offset;
    float2 tile_size;
    float2 parallax;
    float4 tint;
    uint texture_index;
    uint flags;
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
    float2 v_texcoord [[user(locn0)]];
};

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant Layer& layer [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    main0_out out = {};
    float2 ndc = (in.v_texcoord * 2.0) - float2(1.0);
    float2 world = (layer.camera + (layer.ndc_x * ndc.x)) + (layer.ndc_y * ndc.y);
    float2 tiles = ((world - (layer.camera * (float2(1.0) - layer.parallax))) - layer.offset) / layer.tile_size;
    float2 uv = float2(tiles.x, 1.0 - tiles.y);
    float4 texel = u_textures[layer.texture_index].sample(u_samplers[layer.sampler_index], uv);
    bool _106 = (layer.flags & 1u) == 0u;
    bool _120;
    if (_106)
    {
        bool _112 = tiles.y < 0.0;
        bool _119;
        if (!_112)
        {
            _119 = tiles.y >= 1.0;
        }
        else
        {
            _119 = _112;
        }
        _120 = _119;
    }
    else
    {
        _120 = _106;
    }
    if (_120)
    {
        discard_fragment();
    }
    out.frag_color = texel * layer.tint;
    return out;
}

