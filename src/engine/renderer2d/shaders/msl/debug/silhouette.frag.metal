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
    bool _61 = all(texel >= region.rect.xy);
    bool _74;
    if (_61)
    {
        _74 = all(texel < (region.rect.xy + region.rect.zw));
    }
    else
    {
        _74 = _61;
    }
    return _74;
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
    uint _165 = (region.first_member + rank) - 1u;
    Member _170;
    _170.tone_from = push_constants.members->members[_165].tone_from;
    _170.tone = push_constants.members->members[_165].tone;
    _170.tone_distance = push_constants.members->members[_165].tone_distance;
    _170.edge_from = push_constants.members->members[_165].edge_from;
    _170.edge_near = push_constants.members->members[_165].edge_near;
    _170.edge_far = push_constants.members->members[_165].edge_far;
    _170.shadow_offset = push_constants.members->members[_165].shadow_offset;
    _170.shadow_darkness = push_constants.members->members[_165].shadow_darkness;
    _170.flags = push_constants.members->members[_165].flags;
    _170.padding = push_constants.members->members[_165].padding;
    Member _169 = _170;
    return _169;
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
    Region _232;
    _232.rect = push_constants.regions->regions[in.v_region].rect;
    _232.outline_color = push_constants.regions->regions[in.v_region].outline_color;
    _232.edge_color = push_constants.regions->regions[in.v_region].edge_color;
    _232.toward_light = push_constants.regions->regions[in.v_region].toward_light;
    _232.outline_width = push_constants.regions->regions[in.v_region].outline_width;
    _232.edge_width = push_constants.regions->regions[in.v_region].edge_width;
    _232.shade_offset = push_constants.regions->regions[in.v_region].shade_offset;
    _232.shade_darkness = push_constants.regions->regions[in.v_region].shade_darkness;
    _232.first_member = push_constants.regions->regions[in.v_region].first_member;
    _232.member_count = push_constants.regions->regions[in.v_region].member_count;
    Region region = _232;
    int2 texel = int2(gl_FragCoord.xy);
    float2 center = float2(texel) + float2(0.5);
    int2 param = texel;
    float4 color = fetchColor(param, region, u_textures, push_constants, u_samplers);
    int2 param_1 = texel;
    uint rank = fetchRank(param_1, region, u_textures, push_constants, u_samplers);
    float _259;
    if (rank > 0u)
    {
        _259 = region.edge_width;
    }
    else
    {
        _259 = 0.0;
    }
    float reach = fast::max(region.outline_width, _259);
    int radius = int(ceil(reach));
    float outline = 0.0;
    float edge = 0.0;
    int _276 = -radius;
    for (int y = _276; y <= radius; y++)
    {
        int _287 = -radius;
        for (int x = _287; x <= radius; x++)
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
            bool _329 = rank > 0u;
            bool _335;
            if (_329)
            {
                _335 = region.edge_width > 0.0;
            }
            else
            {
                _335 = _329;
            }
            if (_335)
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
        if (region.shade_darkness > 0.0)
        {
            int2 behind = int2(floor(center - (region.toward_light * region.shade_offset)));
            int2 param_11 = behind;
            float4 _399 = color;
            float3 _401 = _399.xyz * (1.0 - (region.shade_darkness * (1.0 - fetchColor(param_11, region, u_textures, push_constants, u_samplers).w)));
            color.x = _401.x;
            color.y = _401.y;
            color.z = _401.z;
        }
        float shadow = 0.0;
        uint _411 = rank + 1u;
        for (uint later = _411; later <= region.member_count; later++)
        {
            uint param_12 = later;
            Member caster = findMember(param_12, region, push_constants);
            if (caster.shadow_darkness <= 0.0)
            {
                continue;
            }
            int2 param_13 = int2(floor(center + (region.toward_light * caster.shadow_offset)));
            if (fetchRank(param_13, region, u_textures, push_constants, u_samplers) == later)
            {
                shadow = fast::max(shadow, caster.shadow_darkness);
            }
        }
        float4 _455 = color;
        float3 _457 = _455.xyz * (1.0 - shadow);
        color.x = _457.x;
        color.y = _457.y;
        color.z = _457.z;
        float4 _464 = color;
        float _471 = color.w;
        float3 _478 = mix(_464.xyz, region.edge_color.xyz * _471, float3(edge * region.edge_color.w));
        color.x = _478.x;
        color.y = _478.y;
        color.z = _478.z;
    }
    float outline_alpha = region.outline_color.w * outline;
    out.frag_color = color + (float4(region.outline_color.xyz * outline_alpha, outline_alpha) * (1.0 - color.w));
    return out;
}

