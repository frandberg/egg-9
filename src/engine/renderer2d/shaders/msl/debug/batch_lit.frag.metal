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

constant spvUnsafeArray<float2, 4> _252 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 frag_color [[color(0)]];
    float4 frag_unlit [[color(1)]];
    float4 frag_normal [[color(2)]];
};

struct main0_in
{
    float2 v_tex_coords [[user(locn0)]];
    uint v_tex_index [[user(locn1)]];
    float4 v_color [[user(locn2)]];
    uint v_flags [[user(locn3)]];
    uint v_normal_index [[user(locn4)]];
    float4 v_axes [[user(locn5), flat]];
    float v_field_range [[user(locn6), flat]];
    float2 v_local [[user(locn7)]];
    float v_ellipse_hole [[user(locn8), flat]];
};

static inline __attribute__((always_inline))
uint findSamplerIndex(thread uint& v_flags, constant PushConstants& push_constants)
{
    uint _43;
    if ((v_flags & 536870912u) != 0u)
    {
        _43 = push_constants.nearest_sampler;
    }
    else
    {
        _43 = push_constants.linear_sampler;
    }
    return _43;
}

static inline __attribute__((always_inline))
float coverDistance(thread const uint& sampler_index, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& v_tex_coords, thread uint& v_tex_index, thread float& v_field_range)
{
    float2 across_x = dfdx(v_tex_coords);
    float2 across_y = dfdy(v_tex_coords);
    uint _162 = v_tex_index;
    uint _166 = sampler_index;
    float2 size = float2(int2(u_textures[_162].get_width(), u_textures[_162].get_height()));
    float texels = fast::max(length(across_x * size), length(across_y * size));
    if (texels <= 1.0)
    {
        uint _190 = v_tex_index;
        uint _194 = sampler_index;
        float _distance = u_textures[_190].sample(u_samplers[_194], v_tex_coords).x;
        float width = fast::max(0.5 * length(float2(dfdx(_distance), dfdy(_distance))), 9.9999997473787516355514526367188e-05);
        return smoothstep(0.5 - width, 0.5 + width, _distance);
    }
    float2 quarter_x = across_x * 0.5;
    float2 quarter_y = across_y * 0.5;
    float span = fast::min((0.5 * texels) / v_field_range, 1.0);
    float coverage = 0.0;
    for (int i = 0; i < 4; i++)
    {
        float2 at = v_tex_coords + (((quarter_x * _252[i].x) + (quarter_y * _252[i].y)) * 0.5);
        uint _271 = v_tex_index;
        uint _275 = sampler_index;
        float _distance_1 = u_textures[_271].sample(u_samplers[_275], at, gradient2d(quarter_x, quarter_y)).x;
        coverage += fast::clamp(((_distance_1 - 0.5) / span) + 0.5, 0.0, 1.0);
    }
    return 0.25 * coverage;
}

static inline __attribute__((always_inline))
float4 findColor(thread uint& v_flags, constant PushConstants& push_constants, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& v_tex_coords, thread uint& v_tex_index, thread float& v_field_range, thread float4& v_color)
{
    if ((v_flags & 1073741824u) != 0u)
    {
        return v_color;
    }
    uint sampler_index = findSamplerIndex(v_flags, push_constants);
    if ((v_flags & 268435456u) != 0u)
    {
        uint param = sampler_index;
        return float4(v_color.xyz, v_color.w * coverDistance(param, u_textures, u_samplers, v_tex_coords, v_tex_index, v_field_range));
    }
    uint _373 = v_tex_index;
    uint _377 = sampler_index;
    float4 texel = u_textures[_373].sample(u_samplers[_377], v_tex_coords);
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
float4 shadeSprite(thread uint& v_flags, constant PushConstants& push_constants, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& v_tex_coords, thread uint& v_tex_index, thread float& v_field_range, thread float2& v_local, thread float& v_ellipse_hole, thread float4& v_color)
{
    float4 color = findColor(v_flags, push_constants, u_textures, u_samplers, v_tex_coords, v_tex_index, v_field_range, v_color);
    if ((v_flags & 67108864u) != 0u)
    {
        color.w *= coverEllipse(v_local, v_ellipse_hole);
    }
    return color;
}

static inline __attribute__((always_inline))
float4 shadeNormal(thread const float& coverage, thread uint& v_flags, constant PushConstants& push_constants, thread uint& v_normal_index, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& v_tex_coords, thread float4& v_axes)
{
    bool _64 = v_normal_index == 4294967295u;
    bool _72;
    if (!_64)
    {
        _72 = (v_flags & 1342177280u) != 0u;
    }
    else
    {
        _72 = _64;
    }
    if (_72)
    {
        return float4(0.5, 0.5, 0.0, coverage);
    }
    uint _87 = v_normal_index;
    uint _96 = findSamplerIndex(v_flags, push_constants);
    float4 texel = u_textures[_87].sample(u_samplers[_96], v_tex_coords);
    float2 local = (texel.xy * 2.0) - float2(1.0);
    if ((v_flags & 2147483648u) != 0u)
    {
        local = float2(-local.y, local.x);
    }
    float2 world = (v_axes.xy * local.x) + (v_axes.zw * local.y);
    return float4((world * 0.5) + float2(0.5), 1.0, coverage);
}

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant PushConstants& push_constants [[buffer(2)]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    main0_out out = {};
    float4 color = shadeSprite(in.v_flags, push_constants, u_textures, u_samplers, in.v_tex_coords, in.v_tex_index, in.v_field_range, in.v_local, in.v_ellipse_hole, in.v_color);
    out.frag_color = color;
    out.frag_unlit = float4(float((in.v_flags & 134217728u) != 0u), 0.0, 0.0, color.w);
    float param = color.w;
    out.frag_normal = shadeNormal(param, in.v_flags, push_constants, in.v_normal_index, u_textures, u_samplers, in.v_tex_coords, in.v_axes);
    return out;
}

