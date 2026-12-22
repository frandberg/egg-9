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

constant spvUnsafeArray<float2, 4> _223 = spvUnsafeArray<float2, 4>({ float2(-1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0) });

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
    uint _501 = v_extra;
    float rank = floor((u_textures[_501].read(uint2(texel), 0).x * 255.0) + 0.5);
    bool _519 = rank < v_field_range;
    bool _526;
    if (!_519)
    {
        _526 = rank > v_ellipse_hole;
    }
    else
    {
        _526 = _519;
    }
    if (_526)
    {
        return float4(0.0);
    }
    uint _533 = v_tex_index;
    float4 color = u_textures[_533].read(uint2(texel), 0);
    float4 _547;
    if (color.w > 0.0)
    {
        _547 = float4(color.xyz / float3(color.w), color.w);
    }
    else
    {
        _547 = float4(0.0);
    }
    return _547;
}

static inline __attribute__((always_inline))
uint findSamplerIndex(thread uint& v_flags, constant PushConstants& push_constants)
{
    uint _91;
    if ((v_flags & 536870912u) != 0u)
    {
        _91 = push_constants.nearest_sampler;
    }
    else
    {
        _91 = push_constants.linear_sampler;
    }
    return _91;
}

static inline __attribute__((always_inline))
float coverDistance(thread const uint& sampler_index, thread float2& v_tex_coords, const spvDescriptorArray<texture2d<float>> u_textures, thread uint& v_tex_index, const spvDescriptorArray<sampler> u_samplers, thread float& v_field_range)
{
    float2 across_x = dfdx(v_tex_coords);
    float2 across_y = dfdy(v_tex_coords);
    uint _125 = v_tex_index;
    uint _134 = sampler_index;
    float2 size = float2(int2(u_textures[_125].get_width(), u_textures[_125].get_height()));
    float texels = fast::max(length(across_x * size), length(across_y * size));
    if (texels <= 1.0)
    {
        uint _160 = v_tex_index;
        uint _164 = sampler_index;
        float _distance = u_textures[_160].sample(u_samplers[_164], v_tex_coords).x;
        float width = fast::max(0.5 * length(float2(dfdx(_distance), dfdy(_distance))), 9.9999997473787516355514526367188e-05);
        return smoothstep(0.5 - width, 0.5 + width, _distance);
    }
    float2 quarter_x = across_x * 0.5;
    float2 quarter_y = across_y * 0.5;
    float span = fast::min((0.5 * texels) / v_field_range, 1.0);
    float coverage = 0.0;
    for (int i = 0; i < 4; i++)
    {
        float2 at = v_tex_coords + (((quarter_x * _223[i].x) + (quarter_y * _223[i].y)) * 0.5);
        uint _242 = v_tex_index;
        uint _246 = sampler_index;
        float _distance_1 = u_textures[_242].sample(u_samplers[_246], at, gradient2d(quarter_x, quarter_y)).x;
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
    uint _607 = v_tex_index;
    uint _611 = sampler_index;
    float4 texel = u_textures[_607].sample(u_samplers[_611], v_tex_coords);
    return texel * v_color;
}

static inline __attribute__((always_inline))
float coverEllipse(thread float& v_field_range, thread float2& v_local, thread float& v_ellipse_hole)
{
    float height = mix(1.0, v_field_range, v_local.x + 0.5) / fast::max(1.0, v_field_range);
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
float measureRounded(thread float2& p, thread const float4& box, thread const float& right_radius)
{
    p.y = abs(p.y);
    float left = (-0.5) * box.x;
    float right = 0.5 * box.x;
    float2 along = fast::normalize(float2(box.x, box.z - box.y));
    float2 left_center = float2(left + box.w, box.y - ((box.w * (1.0 - along.y)) / along.x));
    float2 right_center = float2(right - right_radius, box.z - ((right_radius * (1.0 + along.y)) / along.x));
    float2 from_left = p - left_center;
    bool _391 = from_left.y >= 0.0;
    bool _398;
    if (_391)
    {
        _398 = dot(from_left, along) <= 0.0;
    }
    else
    {
        _398 = _391;
    }
    if (_398)
    {
        return length(from_left) - box.w;
    }
    float2 from_right = p - right_center;
    bool _413 = from_right.y >= 0.0;
    bool _420;
    if (_413)
    {
        _420 = dot(from_right, along) >= 0.0;
    }
    else
    {
        _420 = _413;
    }
    if (_420)
    {
        return length(from_right) - right_radius;
    }
    float side = -((along.y * (p.x - left)) - (along.x * (p.y - box.y)));
    return fast::max(fast::max(left - p.x, p.x - right), side);
}

static inline __attribute__((always_inline))
float coverRounded(thread float& v_field_range, thread float2& v_local, thread float4& v_box)
{
    float2 param = float2(v_local.x * v_box.x, v_local.y);
    float4 param_1 = v_box;
    float param_2 = v_field_range;
    float _475 = measureRounded(param, param_1, param_2);
    float _distance = _475;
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
    uint _656 = in.v_extra >> uint(8);
    Member _662;
    _662.tone_from = push_constants.members->members[_656].tone_from;
    _662.tone = push_constants.members->members[_656].tone;
    _662.tone_distance = push_constants.members->members[_656].tone_distance;
    _662.edge_from = push_constants.members->members[_656].edge_from;
    _662.edge_near = push_constants.members->members[_656].edge_near;
    _662.edge_far = push_constants.members->members[_656].edge_far;
    _662.shadow_offset = push_constants.members->members[_656].shadow_offset;
    _662.shadow_darkness = push_constants.members->members[_656].shadow_darkness;
    _662.flags = push_constants.members->members[_656].flags;
    _662.padding = push_constants.members->members[_656].padding;
    Member param = _662;
    float2 param_1 = gl_FragCoord.xy;
    float4 _667 = color;
    float3 _669 = _667.xyz * findTone(param, param_1);
    color.x = _669.x;
    color.y = _669.y;
    color.z = _669.z;
    out.frag_color = color;
    float rank = float(in.v_extra & 255u) / 255.0;
    float _689;
    if (in.v_color.w > 0.0)
    {
        _689 = color.w / in.v_color.w;
    }
    else
    {
        _689 = 0.0;
    }
    float coverage = _689;
    bool covers = color.w >= 0.0039215688593685626983642578125;
    out.frag_rank = float4(rank, 0.0, 0.0, float(covers));
    out.frag_shown = float4(rank, 0.0, 0.0, float(covers && (coverage >= 0.5)));
    return out;
}

