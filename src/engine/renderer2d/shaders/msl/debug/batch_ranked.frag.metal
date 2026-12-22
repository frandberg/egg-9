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

struct Members;
struct Member_1;

struct Member
{
    float2 tone_from;
    float tone;
    float tone_distance;
    float2 edge_from;
    float edge_near;
    float edge_far;
    float shadow_offset;
    float shadow_darkness;
    uint flags;
    uint padding;
};

struct PushConstants
{
    char _m0_pad[72];
    uint linear_sampler;
    uint nearest_sampler;
    uint encode_srgb;
    device Members* members;
};

struct Member_1
{
    float2 tone_from;
    float tone;
    float tone_distance;
    float2 edge_from;
    float edge_near;
    float edge_far;
    float shadow_offset;
    float shadow_darkness;
    uint flags;
    uint padding;
};

struct Members
{
    Member_1 members[1];
};

struct spvDescriptorSetBuffer0
{
    spvDescriptor<texture2d<float>> u_textures [[id(0)]][1] /* unsized array hack */;
};

struct spvDescriptorSetBuffer1
{
    spvDescriptor<sampler> u_samplers [[id(0)]][1] /* unsized array hack */;
};

constant spvUnsafeArray<float2, 4> _229 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

struct main0_out
{
    float4 frag_color [[color(0)]];
    float4 frag_rank [[color(1)]];
    float4 frag_shown [[color(2)]];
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
    float4 v_box [[user(locn10), flat]];
};

static inline __attribute__((always_inline))
float4 compositeSilhouette(constant PushConstants& push_constants, thread float2& v_tex_coords, const spvDescriptorArray<texture2d<float>> u_textures, thread uint& v_tex_index, const spvDescriptorArray<sampler> u_samplers, thread float& v_field_range, thread float& v_ellipse_hole, thread uint& v_extra)
{
    int2 texel = int2(floor(v_tex_coords));
    uint _629 = v_extra;
    float rank = floor((u_textures[_629].read(uint2(texel), 0).x * 255.0) + 0.5);
    bool _647 = rank < v_field_range;
    bool _654;
    if (!_647)
    {
        _654 = rank > v_ellipse_hole;
    }
    else
    {
        _654 = _647;
    }
    if (_654)
    {
        return float4(0.0);
    }
    uint _661 = v_tex_index;
    float4 color = u_textures[_661].read(uint2(texel), 0);
    float4 _675;
    if (color.w > 0.0)
    {
        _675 = float4(color.xyz / float3(color.w), color.w);
    }
    else
    {
        _675 = float4(0.0);
    }
    return _675;
}

static inline __attribute__((always_inline))
uint findSamplerIndex(thread uint& v_flags, constant PushConstants& push_constants)
{
    uint _97;
    if ((v_flags & 536870912u) != 0u)
    {
        _97 = push_constants.nearest_sampler;
    }
    else
    {
        _97 = push_constants.linear_sampler;
    }
    return _97;
}

static inline __attribute__((always_inline))
float coverDistance(thread const uint& sampler_index, thread float2& v_tex_coords, const spvDescriptorArray<texture2d<float>> u_textures, thread uint& v_tex_index, const spvDescriptorArray<sampler> u_samplers, thread float& v_field_range)
{
    float2 across_x = dfdx(v_tex_coords);
    float2 across_y = dfdy(v_tex_coords);
    uint _131 = v_tex_index;
    uint _140 = sampler_index;
    float2 size = float2(int2(u_textures[_131].get_width(), u_textures[_131].get_height()));
    float texels = fast::max(length(across_x * size), length(across_y * size));
    if (texels <= 1.0)
    {
        uint _166 = v_tex_index;
        uint _170 = sampler_index;
        float _distance = u_textures[_166].sample(u_samplers[_170], v_tex_coords).x;
        float width = fast::max(0.5 * length(float2(dfdx(_distance), dfdy(_distance))), 9.9999997473787516355514526367188e-05);
        return smoothstep(0.5 - width, 0.5 + width, _distance);
    }
    float2 quarter_x = across_x * 0.5;
    float2 quarter_y = across_y * 0.5;
    float span = fast::min((0.5 * texels) / v_field_range, 1.0);
    float coverage = 0.0;
    for (int i = 0; i < 4; i++)
    {
        float2 at = v_tex_coords + (((quarter_x * _229[i].x) + (quarter_y * _229[i].y)) * 0.5);
        uint _248 = v_tex_index;
        uint _252 = sampler_index;
        float _distance_1 = u_textures[_248].sample(u_samplers[_252], at, gradient2d(quarter_x, quarter_y)).x;
        coverage += fast::clamp(((_distance_1 - 0.5) / span) + 0.5, 0.0, 1.0);
    }
    return 0.25 * coverage;
}

static inline __attribute__((always_inline))
float4 findColor(thread uint& v_flags, constant PushConstants& push_constants, thread float2& v_tex_coords, const spvDescriptorArray<texture2d<float>> u_textures, thread uint& v_tex_index, const spvDescriptorArray<sampler> u_samplers, thread float& v_field_range, thread float& v_ellipse_hole, thread uint& v_extra, thread float4& v_color)
{
    if ((v_flags & 33554432u) != 0u)
    {
        return compositeSilhouette(push_constants, v_tex_coords, u_textures, v_tex_index, u_samplers, v_field_range, v_ellipse_hole, v_extra);
    }
    if ((v_flags & 1073741824u) != 0u)
    {
        return v_color;
    }
    uint sampler_index = findSamplerIndex(v_flags, push_constants);
    if ((v_flags & 268435456u) != 0u)
    {
        uint param = sampler_index;
        return float4(v_color.xyz, v_color.w * coverDistance(param, v_tex_coords, u_textures, v_tex_index, u_samplers, v_field_range));
    }
    uint _735 = v_tex_index;
    uint _739 = sampler_index;
    float4 texel = u_textures[_735].sample(u_samplers[_739], v_tex_coords);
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
    float _344;
    if (length_squared > 0.0)
    {
        _344 = fast::clamp(dot(p - start, span) / length_squared, 0.0, 1.0);
    }
    else
    {
        _344 = 0.0;
    }
    float share = _344;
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
    bool _483 = from_left.y >= 0.0;
    bool _490;
    if (_483)
    {
        _490 = dot(from_left, along) <= 0.0;
    }
    else
    {
        _490 = _483;
    }
    bool in_left_cone = _490;
    float2 from_right = p - right_center;
    bool _498 = from_right.y >= 0.0;
    bool _505;
    if (_498)
    {
        _505 = dot(from_right, along) >= 0.0;
    }
    else
    {
        _505 = _498;
    }
    bool in_right_cone = _505;
    if (in_left_cone)
    {
        nearest = fast::min(nearest, abs(length(from_left) - box.w));
    }
    if (in_right_cone)
    {
        nearest = fast::min(nearest, abs(length(from_right) - right_radius));
    }
    bool _531 = p.x >= left;
    bool _538;
    if (_531)
    {
        _538 = p.x <= right;
    }
    else
    {
        _538 = _531;
    }
    bool _550;
    if (_538)
    {
        _550 = dot(p - float2(left, box.y), inward) >= 0.0;
    }
    else
    {
        _550 = _538;
    }
    bool in_box = _550;
    bool _560;
    if (in_left_cone)
    {
        _560 = length(from_left) > box.w;
    }
    else
    {
        _560 = in_left_cone;
    }
    bool _572;
    if (!_560)
    {
        bool _571;
        if (in_right_cone)
        {
            _571 = length(from_right) > right_radius;
        }
        else
        {
            _571 = in_right_cone;
        }
        _572 = _571;
    }
    else
    {
        _572 = _560;
    }
    bool in_pocket = _572;
    float _577;
    if (in_box && (!in_pocket))
    {
        _577 = -nearest;
    }
    else
    {
        _577 = nearest;
    }
    return _577;
}

static inline __attribute__((always_inline))
float coverRounded(thread float& v_field_range, thread float2& v_local, thread float4& v_box)
{
    float2 param = float2(v_local.x * v_box.x, v_local.y);
    float4 param_1 = v_box;
    float param_2 = v_field_range;
    float _603 = measureRounded(param, param_1, param_2);
    float _distance = _603;
    float width = fast::max(0.5 * length(float2(dfdx(_distance), dfdy(_distance))), 9.9999997473787516355514526367188e-05);
    return 1.0 - smoothstep(-width, width, _distance);
}

static inline __attribute__((always_inline))
float4 shadeSprite(thread uint& v_flags, constant PushConstants& push_constants, thread float2& v_tex_coords, const spvDescriptorArray<texture2d<float>> u_textures, thread uint& v_tex_index, const spvDescriptorArray<sampler> u_samplers, thread float& v_field_range, thread float2& v_local, thread float& v_ellipse_hole, thread float4& v_box, thread uint& v_extra, thread float4& v_color)
{
    float4 color = findColor(v_flags, push_constants, v_tex_coords, u_textures, v_tex_index, u_samplers, v_field_range, v_ellipse_hole, v_extra, v_color);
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
float findTone(thread const Member& member, thread const float2& center)
{
    if ((member.flags & 1u) == 0u)
    {
        return member.tone;
    }
    return mix(1.0, member.tone, fast::clamp(length(center - member.tone_from) / member.tone_distance, 0.0, 1.0));
}

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant PushConstants& push_constants [[buffer(2)]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    main0_out out = {};
    float4 color = shadeSprite(in.v_flags, push_constants, in.v_tex_coords, u_textures, in.v_tex_index, u_samplers, in.v_field_range, in.v_local, in.v_ellipse_hole, in.v_box, in.v_extra, in.v_color);
    uint _784 = in.v_extra >> uint(8);
    Member _790;
    _790.tone_from = push_constants.members->members[_784].tone_from;
    _790.tone = push_constants.members->members[_784].tone;
    _790.tone_distance = push_constants.members->members[_784].tone_distance;
    _790.edge_from = push_constants.members->members[_784].edge_from;
    _790.edge_near = push_constants.members->members[_784].edge_near;
    _790.edge_far = push_constants.members->members[_784].edge_far;
    _790.shadow_offset = push_constants.members->members[_784].shadow_offset;
    _790.shadow_darkness = push_constants.members->members[_784].shadow_darkness;
    _790.flags = push_constants.members->members[_784].flags;
    _790.padding = push_constants.members->members[_784].padding;
    Member param = _790;
    float2 param_1 = gl_FragCoord.xy;
    float4 _795 = color;
    float3 _797 = _795.xyz * findTone(param, param_1);
    color.x = _797.x;
    color.y = _797.y;
    color.z = _797.z;
    out.frag_color = color;
    float rank = float(in.v_extra & 255u) / 255.0;
    float _817;
    if (in.v_color.w > 0.0)
    {
        _817 = color.w / in.v_color.w;
    }
    else
    {
        _817 = 0.0;
    }
    float coverage = _817;
    bool covers = color.w >= 0.0039215688593685626983642578125;
    out.frag_rank = float4(rank, 0.0, 0.0, float(covers));
    out.frag_shown = float4(rank, 0.0, 0.0, float(covers && (coverage >= 0.5)));
    return out;
}

