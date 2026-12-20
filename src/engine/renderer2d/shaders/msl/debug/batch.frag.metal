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
    uint linear_sampler;
    uint nearest_sampler;
    uint encode_srgb;
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> u_textures [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> u_samplers [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _235 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 frag_color [[color(0)]];
};

struct main0_in
{
    float2 v_tex_coords [[user(locn0)]];
    uint v_tex_index [[user(locn1)]];
    float4 v_color [[user(locn2)]];
    uint v_flags [[user(locn3)]];
    float v_field_range [[user(locn6), flat]];
    float2 v_local [[user(locn7)]];
    float v_ellipse_hole [[user(locn8), flat]];
    uint v_extra [[user(locn9)]];
};

static inline __attribute__((always_inline))
float4 compositeSilhouette(constant PushConstants& push_constants, thread float2& v_tex_coords, const spvDescriptorArray<texture2d<float>> u_textures, thread uint& v_tex_index, const spvDescriptorArray<sampler> u_samplers, thread float& v_field_range, thread float& v_ellipse_hole, thread uint& v_extra)
{
    int2 texel = int2(floor(v_tex_coords));
    uint _331 = v_extra;
    float rank = floor((u_textures[_331].read(uint2(texel), 0).x * 255.0) + 0.5);
    bool _349 = rank < v_field_range;
    bool _356;
    if (!_349)
    {
        _356 = rank > v_ellipse_hole;
    }
    else
    {
        _356 = _349;
    }
    if (_356)
    {
        return float4(0.0);
    }
    uint _363 = v_tex_index;
    float4 color = u_textures[_363].read(uint2(texel), 0);
    float4 _378;
    if (color.w > 0.0)
    {
        _378 = float4(color.xyz / float3(color.w), color.w);
    }
    else
    {
        _378 = float4(0.0);
    }
    return _378;
}

static inline __attribute__((always_inline))
uint findSamplerIndex(constant PushConstants& push_constants, thread uint& v_flags)
{
    uint _106;
    if ((v_flags & 536870912u) != 0u)
    {
        _106 = push_constants.nearest_sampler;
    }
    else
    {
        _106 = push_constants.linear_sampler;
    }
    return _106;
}

static inline __attribute__((always_inline))
float coverDistance(thread const uint& sampler_index, thread float2& v_tex_coords, const spvDescriptorArray<texture2d<float>> u_textures, thread uint& v_tex_index, const spvDescriptorArray<sampler> u_samplers, thread float& v_field_range)
{
    float2 across_x = dfdx(v_tex_coords);
    float2 across_y = dfdy(v_tex_coords);
    uint _136 = v_tex_index;
    uint _145 = sampler_index;
    float2 size = float2(int2(u_textures[_136].get_width(), u_textures[_136].get_height()));
    float texels = fast::max(length(across_x * size), length(across_y * size));
    if (texels <= 1.0)
    {
        uint _172 = v_tex_index;
        uint _176 = sampler_index;
        float _distance = u_textures[_172].sample(u_samplers[_176], v_tex_coords).x;
        float width = fast::max(0.5 * length(float2(dfdx(_distance), dfdy(_distance))), 9.9999997473787516355514526367188e-05);
        return smoothstep(0.5 - width, 0.5 + width, _distance);
    }
    float2 quarter_x = across_x * 0.5;
    float2 quarter_y = across_y * 0.5;
    float span = fast::min((0.5 * texels) / v_field_range, 1.0);
    float coverage = 0.0;
    for (int i = 0; i < 4; i++)
    {
        float2 at = v_tex_coords + (((quarter_x * _235[i].x) + (quarter_y * _235[i].y)) * 0.5);
        uint _254 = v_tex_index;
        uint _258 = sampler_index;
        float _distance_1 = u_textures[_254].sample(u_samplers[_258], at, gradient2d(quarter_x, quarter_y)).x;
        coverage += fast::clamp(((_distance_1 - 0.5) / span) + 0.5, 0.0, 1.0);
    }
    return 0.25 * coverage;
}

static inline __attribute__((always_inline))
float4 findColor(constant PushConstants& push_constants, thread uint& v_flags, thread float2& v_tex_coords, const spvDescriptorArray<texture2d<float>> u_textures, thread uint& v_tex_index, const spvDescriptorArray<sampler> u_samplers, thread float& v_field_range, thread float& v_ellipse_hole, thread uint& v_extra, thread float4& v_color)
{
    if ((v_flags & 33554432u) != 0u)
    {
        return compositeSilhouette(push_constants, v_tex_coords, u_textures, v_tex_index, u_samplers, v_field_range, v_ellipse_hole, v_extra);
    }
    if ((v_flags & 1073741824u) != 0u)
    {
        return v_color;
    }
    uint sampler_index = findSamplerIndex(push_constants, v_flags);
    if ((v_flags & 268435456u) != 0u)
    {
        uint param = sampler_index;
        return float4(v_color.xyz, v_color.w * coverDistance(param, v_tex_coords, u_textures, v_tex_index, u_samplers, v_field_range));
    }
    uint _438 = v_tex_index;
    uint _442 = sampler_index;
    float4 texel = u_textures[_438].sample(u_samplers[_442], v_tex_coords);
    return texel * v_color;
}

static inline __attribute__((always_inline))
float coverEllipse(thread float2& v_local, thread float& v_ellipse_hole)
{
    float d = length(v_local * 2.0);
    float width = fast::max(0.5 * length(float2(dfdx(d), dfdy(d))), 9.9999997473787516355514526367188e-05);
    float coverage = 1.0 - smoothstep(1.0 - width, 1.0 + width, d);
    if (v_ellipse_hole > 0.0)
    {
        coverage *= smoothstep(v_ellipse_hole - width, v_ellipse_hole + width, d);
    }
    return coverage;
}

static inline __attribute__((always_inline))
float4 shadeSprite(constant PushConstants& push_constants, thread uint& v_flags, thread float2& v_tex_coords, const spvDescriptorArray<texture2d<float>> u_textures, thread uint& v_tex_index, const spvDescriptorArray<sampler> u_samplers, thread float& v_field_range, thread float2& v_local, thread float& v_ellipse_hole, thread uint& v_extra, thread float4& v_color)
{
    float4 color = findColor(push_constants, v_flags, v_tex_coords, u_textures, v_tex_index, u_samplers, v_field_range, v_ellipse_hole, v_extra, v_color);
    if ((v_flags & 67108864u) != 0u)
    {
        color.w *= coverEllipse(v_local, v_ellipse_hole);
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

static inline __attribute__((always_inline))
float4 encoded(thread float4& color, constant PushConstants& push_constants)
{
    if (push_constants.encode_srgb != 0u)
    {
        float3 param = color.xyz;
        float3 _87 = linearToSrgb(param);
        color.x = _87.x;
        color.y = _87.y;
        color.z = _87.z;
    }
    return color;
}

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant PushConstants& push_constants [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    main0_out out = {};
    float4 param = shadeSprite(push_constants, in.v_flags, in.v_tex_coords, u_textures, in.v_tex_index, u_samplers, in.v_field_range, in.v_local, in.v_ellipse_hole, in.v_extra, in.v_color);
    float4 _473 = encoded(param, push_constants);
    out.frag_color = _473;
    return out;
}

