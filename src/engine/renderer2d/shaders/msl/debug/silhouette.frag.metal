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

struct Regions;
struct Members;
struct Member_1;
struct Region_1;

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

struct Region
{
    int4 rect;
    float4 outline_color;
    float4 edge_color;
    float2 toward_light;
    float outline_width;
    float edge_width;
    float shade_offset;
    float shade_darkness;
    uint first_member;
    uint member_count;
};

struct PushConstants
{
    float2 size;
    device Regions* regions;
    device Members* members;
    uint flat_index;
    uint ranks_index;
    uint sampler_index;
};

struct Region_1
{
    int4 rect;
    float4 outline_color;
    float4 edge_color;
    float2 toward_light;
    float outline_width;
    float edge_width;
    float shade_offset;
    float shade_darkness;
    uint first_member;
    uint member_count;
};

struct Regions
{
    Region_1 regions[1];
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

struct main0_out
{
    float4 frag_color [[color(0)]];
};

struct main0_in
{
    uint v_region [[user(locn0)]];
};

static inline __attribute__((always_inline))
bool isInside(thread const int2& texel, thread Region& region)
{
    bool _60 = all(texel >= region.rect.xy);
    bool _73;
    if (_60)
    {
        _73 = all(texel < (region.rect.xy + region.rect.zw));
    }
    else
    {
        _73 = _60;
    }
    return _73;
}

static inline __attribute__((always_inline))
float4 fetchColor(thread const int2& texel, thread Region& region, const spvDescriptorArray<texture2d<float>> u_textures, constant PushConstants& push_constants, const spvDescriptorArray<sampler> u_samplers)
{
    int2 param = texel;
    if (!isInside(param, region))
    {
        return float4(0.0);
    }
    return u_textures[push_constants.flat_index].read(uint2(texel), 0);
}

static inline __attribute__((always_inline))
uint fetchRank(thread const int2& texel, thread Region& region, const spvDescriptorArray<texture2d<float>> u_textures, constant PushConstants& push_constants, const spvDescriptorArray<sampler> u_samplers)
{
    int2 param = texel;
    if (!isInside(param, region))
    {
        return 0u;
    }
    return uint((u_textures[push_constants.ranks_index].read(uint2(texel), 0).x * 255.0) + 0.5);
}

static inline __attribute__((always_inline))
float coverWithin(thread const float& _distance, thread const float& width)
{
    return fast::clamp((width + 1.0) - _distance, 0.0, 1.0);
}

static inline __attribute__((always_inline))
Member findMember(thread const uint& rank, thread Region& region, constant PushConstants& push_constants)
{
    uint _164 = (region.first_member + rank) - 1u;
    Member _169;
    _169.tone_from = push_constants.members->members[_164].tone_from;
    _169.tone = push_constants.members->members[_164].tone;
    _169.tone_distance = push_constants.members->members[_164].tone_distance;
    _169.edge_from = push_constants.members->members[_164].edge_from;
    _169.edge_near = push_constants.members->members[_164].edge_near;
    _169.edge_far = push_constants.members->members[_164].edge_far;
    _169.shadow_offset = push_constants.members->members[_164].shadow_offset;
    _169.shadow_darkness = push_constants.members->members[_164].shadow_darkness;
    _169.flags = push_constants.members->members[_164].flags;
    _169.padding = push_constants.members->members[_164].padding;
    Member _168 = _169;
    return _168;
}

static inline __attribute__((always_inline))
float fadeEdge(thread const Member& member, thread const float2& center)
{
    if ((member.flags & 2u) == 0u)
    {
        return 1.0;
    }
    float _distance = length(center - member.edge_from);
    if (member.edge_far <= member.edge_near)
    {
        return float(_distance >= member.edge_far);
    }
    return fast::clamp((_distance - member.edge_near) / (member.edge_far - member.edge_near), 0.0, 1.0);
}

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant PushConstants& push_constants [[buffer(2)]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    main0_out out = {};
    Region _231;
    _231.rect = push_constants.regions->regions[in.v_region].rect;
    _231.outline_color = push_constants.regions->regions[in.v_region].outline_color;
    _231.edge_color = push_constants.regions->regions[in.v_region].edge_color;
    _231.toward_light = push_constants.regions->regions[in.v_region].toward_light;
    _231.outline_width = push_constants.regions->regions[in.v_region].outline_width;
    _231.edge_width = push_constants.regions->regions[in.v_region].edge_width;
    _231.shade_offset = push_constants.regions->regions[in.v_region].shade_offset;
    _231.shade_darkness = push_constants.regions->regions[in.v_region].shade_darkness;
    _231.first_member = push_constants.regions->regions[in.v_region].first_member;
    _231.member_count = push_constants.regions->regions[in.v_region].member_count;
    Region region = _231;
    int2 texel = int2(gl_FragCoord.xy);
    float2 center = float2(texel) + float2(0.5);
    int2 param = texel;
    float4 color = fetchColor(param, region, u_textures, push_constants, u_samplers);
    int2 param_1 = texel;
    uint rank = fetchRank(param_1, region, u_textures, push_constants, u_samplers);
    float _258;
    if (rank > 0u)
    {
        _258 = region.edge_width;
    }
    else
    {
        _258 = 0.0;
    }
    float reach = fast::max(region.outline_width, _258);
    int radius = int(ceil(reach));
    float outline = 0.0;
    float edge = 0.0;
    int _275 = -radius;
    for (int y = _275; y <= radius; y++)
    {
        int _286 = -radius;
        for (int x = _286; x <= radius; x++)
        {
            int2 at = texel + int2(x, y);
            float _distance = length(float2(float(x), float(y)));
            if (region.outline_width > 0.0)
            {
                int2 param_2 = at;
                float param_3 = _distance;
                float param_4 = region.outline_width;
                outline = fast::max(outline, fetchColor(param_2, region, u_textures, push_constants, u_samplers).w * coverWithin(param_3, param_4));
            }
            bool _328 = rank > 0u;
            bool _334;
            if (_328)
            {
                _334 = region.edge_width > 0.0;
            }
            else
            {
                _334 = _328;
            }
            if (_334)
            {
                int2 param_5 = at;
                uint other = fetchRank(param_5, region, u_textures, push_constants, u_samplers);
                if (other > rank)
                {
                    float param_6 = _distance;
                    float param_7 = region.edge_width;
                    uint param_8 = other;
                    Member param_9 = findMember(param_8, region, push_constants);
                    float2 param_10 = center;
                    edge = fast::max(edge, coverWithin(param_6, param_7) * fadeEdge(param_9, param_10));
                }
            }
        }
    }
    if (rank > 0u)
    {
        uint param_11 = rank;
        Member member = findMember(param_11, region, push_constants);
        float tone = member.tone;
        if ((member.flags & 1u) != 0u)
        {
            tone = mix(1.0, member.tone, fast::clamp(length(center - member.tone_from) / member.tone_distance, 0.0, 1.0));
        }
        float4 _397 = color;
        float3 _399 = _397.xyz * tone;
        color.x = _399.x;
        color.y = _399.y;
        color.z = _399.z;
        if (region.shade_darkness > 0.0)
        {
            int2 behind = int2(floor(center - (region.toward_light * region.shade_offset)));
            int2 param_12 = behind;
            float4 _433 = color;
            float3 _435 = _433.xyz * (1.0 - (region.shade_darkness * (1.0 - fetchColor(param_12, region, u_textures, push_constants, u_samplers).w)));
            color.x = _435.x;
            color.y = _435.y;
            color.z = _435.z;
        }
        float shadow = 0.0;
        uint _445 = rank + 1u;
        for (uint later = _445; later <= region.member_count; later++)
        {
            uint param_13 = later;
            Member caster = findMember(param_13, region, push_constants);
            if (caster.shadow_darkness <= 0.0)
            {
                continue;
            }
            int2 param_14 = int2(floor(center + (region.toward_light * caster.shadow_offset)));
            if (fetchRank(param_14, region, u_textures, push_constants, u_samplers) == later)
            {
                shadow = fast::max(shadow, caster.shadow_darkness);
            }
        }
        float4 _489 = color;
        float3 _491 = _489.xyz * (1.0 - shadow);
        color.x = _491.x;
        color.y = _491.y;
        color.z = _491.z;
        float4 _498 = color;
        float _505 = color.w;
        float3 _512 = mix(_498.xyz, region.edge_color.xyz * _505, float3(edge * region.edge_color.w));
        color.x = _512.x;
        color.y = _512.y;
        color.z = _512.z;
    }
    float outline_alpha = region.outline_color.w * outline;
    out.frag_color = color + (float4(region.outline_color.xyz * outline_alpha, outline_alpha) * (1.0 - color.w));
    return out;
}

