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

constant spvUnsafeArray<float2, 4> _268 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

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
    uint v_extra [[user(locn9)]];
    float4 v_box [[user(locn10), flat]];
};

static inline __attribute__((always_inline))
float4 compositeSilhouette(constant PushConstants& push_constants, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& v_tex_coords, thread uint& v_tex_index, thread float& v_field_range, thread float& v_ellipse_hole, thread uint& v_extra)
{
    int2 texel = int2(floor(v_tex_coords));
    uint _666 = v_extra;
    float rank = floor((u_textures[_666].read(uint2(texel), 0).x * 255.0) + 0.5);
    bool _684 = rank < v_field_range;
    bool _691;
    if (!_684)
    {
        _691 = rank > v_ellipse_hole;
    }
    else
    {
        _691 = _684;
    }
    if (_691)
    {
        return float4(0.0);
    }
    uint _698 = v_tex_index;
    float4 color = u_textures[_698].read(uint2(texel), 0);
    float4 _712;
    if (color.w > 0.0)
    {
        _712 = float4(color.xyz / float3(color.w), color.w);
    }
    else
    {
        _712 = float4(0.0);
    }
    return _712;
}

static inline __attribute__((always_inline))
uint findSamplerIndex(thread uint& v_flags, constant PushConstants& push_constants)
{
    uint _62;
    if ((v_flags & 536870912u) != 0u)
    {
        _62 = push_constants.nearest_sampler;
    }
    else
    {
        _62 = push_constants.linear_sampler;
    }
    return _62;
}

static inline __attribute__((always_inline))
float coverDistance(thread const uint& sampler_index, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& v_tex_coords, thread uint& v_tex_index, thread float& v_field_range)
{
    float2 across_x = dfdx(v_tex_coords);
    float2 across_y = dfdy(v_tex_coords);
    uint _178 = v_tex_index;
    uint _182 = sampler_index;
    float2 size = float2(int2(u_textures[_178].get_width(), u_textures[_178].get_height()));
    float texels = fast::max(length(across_x * size), length(across_y * size));
    if (texels <= 1.0)
    {
        uint _206 = v_tex_index;
        uint _210 = sampler_index;
        float _distance = u_textures[_206].sample(u_samplers[_210], v_tex_coords).x;
        float width = fast::max(0.5 * length(float2(dfdx(_distance), dfdy(_distance))), 9.9999997473787516355514526367188e-05);
        return smoothstep(0.5 - width, 0.5 + width, _distance);
    }
    float2 quarter_x = across_x * 0.5;
    float2 quarter_y = across_y * 0.5;
    float span = fast::min((0.5 * texels) / v_field_range, 1.0);
    float coverage = 0.0;
    for (int i = 0; i < 4; i++)
    {
        float2 at = v_tex_coords + (((quarter_x * _268[i].x) + (quarter_y * _268[i].y)) * 0.5);
        uint _287 = v_tex_index;
        uint _291 = sampler_index;
        float _distance_1 = u_textures[_287].sample(u_samplers[_291], at, gradient2d(quarter_x, quarter_y)).x;
        coverage += fast::clamp(((_distance_1 - 0.5) / span) + 0.5, 0.0, 1.0);
    }
    return 0.25 * coverage;
}

static inline __attribute__((always_inline))
float4 findColor(thread uint& v_flags, constant PushConstants& push_constants, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& v_tex_coords, thread uint& v_tex_index, thread float& v_field_range, thread float& v_ellipse_hole, thread uint& v_extra, thread float4& v_color)
{
    if ((v_flags & 33554432u) != 0u)
    {
        return compositeSilhouette(push_constants, u_textures, u_samplers, v_tex_coords, v_tex_index, v_field_range, v_ellipse_hole, v_extra);
    }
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
    uint _772 = v_tex_index;
    uint _776 = sampler_index;
    float4 texel = u_textures[_772].sample(u_samplers[_776], v_tex_coords);
    return texel * v_color;
}

static inline __attribute__((always_inline))
float coverEllipse(thread float& v_field_range, thread float2& v_local, thread float& v_ellipse_hole)
{
    float height = fast::max(mix(1.0, v_field_range, v_local.x + 0.5) / fast::max(1.0, v_field_range), 9.9999997473787516355514526367188e-05);
    float d = length(float2(v_local.x, v_local.y / height) * 2.0);
    float width = fast::max(0.5 * length(float2(dfdx(d), dfdy(d))), 9.9999997473787516355514526367188e-05);
    float coverage = 1.0 - smoothstep(1.0 - width, 1.0 + width, d);
    if (v_ellipse_hole > 0.0)
    {
        coverage *= smoothstep(v_ellipse_hole - width, v_ellipse_hole + width, d);
    }
    return coverage;
}

static inline __attribute__((always_inline))
float measureToSegment(thread const float2& p, thread const float2& start, thread const float2& end)
{
    float2 span = end - start;
    float length_squared = dot(span, span);
    float _382;
    if (length_squared > 0.0)
    {
        _382 = fast::clamp(dot(p - start, span) / length_squared, 0.0, 1.0);
    }
    else
    {
        _382 = 0.0;
    }
    float share = _382;
    return length(p - (start + (span * share)));
}

static inline __attribute__((always_inline))
float measureRounded(thread float2& p, thread const float4& box, thread const float& right_radius)
{
    p.y = abs(p.y);
    float left = (-0.5) * box.x;
    float right = 0.5 * box.x;
    float2 along = fast::normalize(float2(box.x, box.z - box.y));
    float2 inward = float2(along.y, -along.x);
    float2 left_center = float2(left + box.w, box.y - ((box.w * (1.0 - along.y)) / along.x));
    float2 right_center = float2(right - right_radius, box.z - ((right_radius * (1.0 + along.y)) / along.x));
    float2 param = p;
    float2 param_1 = float2(left, 0.0);
    float2 param_2 = float2(left, left_center.y);
    float2 param_3 = p;
    float2 param_4 = float2(right, 0.0);
    float2 param_5 = float2(right, right_center.y);
    float nearest = fast::min(measureToSegment(param, param_1, param_2), measureToSegment(param_3, param_4, param_5));
    float2 param_6 = p;
    float2 param_7 = left_center - (inward * box.w);
    float2 param_8 = right_center - (inward * right_radius);
    nearest = fast::min(nearest, measureToSegment(param_6, param_7, param_8));
    float2 from_left = p - left_center;
    bool _521 = from_left.y >= 0.0;
    bool _528;
    if (_521)
    {
        _528 = dot(from_left, along) <= 0.0;
    }
    else
    {
        _528 = _521;
    }
    bool in_left_cone = _528;
    float2 from_right = p - right_center;
    bool _536 = from_right.y >= 0.0;
    bool _543;
    if (_536)
    {
        _543 = dot(from_right, along) >= 0.0;
    }
    else
    {
        _543 = _536;
    }
    bool in_right_cone = _543;
    if (in_left_cone)
    {
        nearest = fast::min(nearest, abs(length(from_left) - box.w));
    }
    if (in_right_cone)
    {
        nearest = fast::min(nearest, abs(length(from_right) - right_radius));
    }
    bool _569 = p.x >= left;
    bool _576;
    if (_569)
    {
        _576 = p.x <= right;
    }
    else
    {
        _576 = _569;
    }
    bool _588;
    if (_576)
    {
        _588 = dot(p - float2(left, box.y), inward) >= 0.0;
    }
    else
    {
        _588 = _576;
    }
    bool in_box = _588;
    bool _598;
    if (in_left_cone)
    {
        _598 = length(from_left) > box.w;
    }
    else
    {
        _598 = in_left_cone;
    }
    bool _610;
    if (!_598)
    {
        bool _609;
        if (in_right_cone)
        {
            _609 = length(from_right) > right_radius;
        }
        else
        {
            _609 = in_right_cone;
        }
        _610 = _609;
    }
    else
    {
        _610 = _598;
    }
    bool in_pocket = _610;
    float _615;
    if (in_box && (!in_pocket))
    {
        _615 = -nearest;
    }
    else
    {
        _615 = nearest;
    }
    return _615;
}

static inline __attribute__((always_inline))
float coverRounded(thread float& v_field_range, thread float2& v_local, thread float4& v_box)
{
    float2 param = float2(v_local.x * v_box.x, v_local.y);
    float4 param_1 = v_box;
    float param_2 = v_field_range;
    float _640 = measureRounded(param, param_1, param_2);
    float _distance = _640;
    float width = fast::max(0.5 * length(float2(dfdx(_distance), dfdy(_distance))), 9.9999997473787516355514526367188e-05);
    return 1.0 - smoothstep(-width, width, _distance);
}

static inline __attribute__((always_inline))
float4 shadeSprite(thread uint& v_flags, constant PushConstants& push_constants, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& v_tex_coords, thread uint& v_tex_index, thread float& v_field_range, thread float2& v_local, thread float& v_ellipse_hole, thread float4& v_box, thread uint& v_extra, thread float4& v_color)
{
    float4 color = findColor(v_flags, push_constants, u_textures, u_samplers, v_tex_coords, v_tex_index, v_field_range, v_ellipse_hole, v_extra, v_color);
    if ((v_flags & 67108864u) != 0u)
    {
        color.w *= coverEllipse(v_field_range, v_local, v_ellipse_hole);
    }
    if ((v_flags & 16777216u) != 0u)
    {
        color.w *= coverRounded(v_field_range, v_local, v_box);
    }
    return color;
}

static inline __attribute__((always_inline))
float4 shadeNormal(thread const float& coverage, thread uint& v_flags, constant PushConstants& push_constants, thread uint& v_normal_index, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& v_tex_coords, thread float4& v_axes)
{
    bool _83 = v_normal_index == 4294967295u;
    bool _91;
    if (!_83)
    {
        _91 = (v_flags & 1342177280u) != 0u;
    }
    else
    {
        _91 = _83;
    }
    if (_91)
    {
        return float4(0.5, 0.5, 0.0, coverage);
    }
    uint _105 = v_normal_index;
    uint _114 = findSamplerIndex(v_flags, push_constants);
    float4 texel = u_textures[_105].sample(u_samplers[_114], v_tex_coords);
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
    float4 color = shadeSprite(in.v_flags, push_constants, u_textures, u_samplers, in.v_tex_coords, in.v_tex_index, in.v_field_range, in.v_local, in.v_ellipse_hole, in.v_box, in.v_extra, in.v_color);
    out.frag_color = color;
    out.frag_unlit = float4(float((in.v_flags & 134217728u) != 0u), 0.0, 0.0, color.w);
    float param = color.w;
    out.frag_normal = shadeNormal(param, in.v_flags, push_constants, in.v_normal_index, u_textures, u_samplers, in.v_tex_coords, in.v_axes);
    return out;
}

