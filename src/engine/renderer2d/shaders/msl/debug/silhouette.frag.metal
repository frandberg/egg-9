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
    uint shown_index;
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
    bool _66 = all(texel >= region.rect.xy);
    bool _79;
    if (_66)
    {
        _79 = all(texel < (region.rect.xy + region.rect.zw));
    }
    else
    {
        _79 = _66;
    }
    return _79;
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
uint fetchRankOf(thread const uint& index, thread const int2& texel, thread Region& region, const spvDescriptorArray<texture2d<float>> u_textures, constant PushConstants& push_constants, const spvDescriptorArray<sampler> u_samplers)
{
    int2 param = texel;
    if (!isInside(param, region))
    {
        return 0u;
    }
    return uint((u_textures[index].read(uint2(texel), 0).x * 255.0) + 0.5);
}

static inline __attribute__((always_inline))
uint fetchShown(thread const int2& texel, thread Region& region, const spvDescriptorArray<texture2d<float>> u_textures, constant PushConstants& push_constants, const spvDescriptorArray<sampler> u_samplers)
{
    uint param = push_constants.shown_index;
    int2 param_1 = texel;
    return fetchRankOf(param, param_1, region, u_textures, push_constants, u_samplers);
}

static inline __attribute__((always_inline))
float coverWithin(thread const float& _distance, thread const float& width)
{
    return fast::clamp((width + 1.0) - _distance, 0.0, 1.0);
}

static inline __attribute__((always_inline))
Member findMember(thread const uint& rank, thread Region& region, constant PushConstants& push_constants)
{
    uint _177 = (region.first_member + rank) - 1u;
    Member _182;
    _182.tone_from = push_constants.members->members[_177].tone_from;
    _182.tone = push_constants.members->members[_177].tone;
    _182.tone_distance = push_constants.members->members[_177].tone_distance;
    _182.edge_from = push_constants.members->members[_177].edge_from;
    _182.edge_near = push_constants.members->members[_177].edge_near;
    _182.edge_far = push_constants.members->members[_177].edge_far;
    _182.shadow_offset = push_constants.members->members[_177].shadow_offset;
    _182.shadow_darkness = push_constants.members->members[_177].shadow_darkness;
    _182.flags = push_constants.members->members[_177].flags;
    _182.padding = push_constants.members->members[_177].padding;
    Member _181 = _182;
    return _181;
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
    Region _245;
    _245.rect = push_constants.regions->regions[in.v_region].rect;
    _245.outline_color = push_constants.regions->regions[in.v_region].outline_color;
    _245.edge_color = push_constants.regions->regions[in.v_region].edge_color;
    _245.toward_light = push_constants.regions->regions[in.v_region].toward_light;
    _245.outline_width = push_constants.regions->regions[in.v_region].outline_width;
    _245.edge_width = push_constants.regions->regions[in.v_region].edge_width;
    _245.shade_offset = push_constants.regions->regions[in.v_region].shade_offset;
    _245.shade_darkness = push_constants.regions->regions[in.v_region].shade_darkness;
    _245.first_member = push_constants.regions->regions[in.v_region].first_member;
    _245.member_count = push_constants.regions->regions[in.v_region].member_count;
    Region region = _245;
    int2 texel = int2(gl_FragCoord.xy);
    float2 center = float2(texel) + float2(0.5);
    int2 param = texel;
    float4 color = fetchColor(param, region, u_textures, push_constants, u_samplers);
    int2 param_1 = texel;
    uint rank = fetchShown(param_1, region, u_textures, push_constants, u_samplers);
    if (rank == 0u)
    {
        uint param_2 = push_constants.ranks_index;
        int2 param_3 = texel;
        rank = fetchRankOf(param_2, param_3, region, u_textures, push_constants, u_samplers);
    }
    float _282;
    if (rank > 0u)
    {
        _282 = region.edge_width;
    }
    else
    {
        _282 = 0.0;
    }
    float reach = fast::max(region.outline_width, _282);
    int radius = int(ceil(reach));
    float outline = 0.0;
    float edge = 0.0;
    int _299 = -radius;
    for (int y = _299; y <= radius; y++)
    {
        int _310 = -radius;
        for (int x = _310; x <= radius; x++)
        {
            int2 at = texel + int2(x, y);
            float _distance = length(float2(float(x), float(y)));
            if (region.outline_width > 0.0)
            {
                int2 param_4 = at;
                float param_5 = _distance;
                float param_6 = region.outline_width;
                outline = fast::max(outline, fetchColor(param_4, region, u_textures, push_constants, u_samplers).w * coverWithin(param_5, param_6));
            }
            bool _352 = rank > 0u;
            bool _358;
            if (_352)
            {
                _358 = region.edge_width > 0.0;
            }
            else
            {
                _358 = _352;
            }
            if (_358)
            {
                int2 param_7 = at;
                uint other = fetchShown(param_7, region, u_textures, push_constants, u_samplers);
                if (other > rank)
                {
                    uint param_8 = other;
                    Member later = findMember(param_8, region, push_constants);
                    if ((later.flags & 4u) != 0u)
                    {
                        float param_9 = _distance;
                        float param_10 = region.edge_width;
                        Member param_11 = later;
                        float2 param_12 = center;
                        edge = fast::max(edge, coverWithin(param_9, param_10) * fadeEdge(param_11, param_12));
                    }
                }
            }
        }
    }
    if (rank > 0u)
    {
        if (region.shade_darkness > 0.0)
        {
            int2 behind = int2(floor(center - (region.toward_light * region.shade_offset)));
            int2 param_13 = behind;
            float4 _430 = color;
            float3 _432 = _430.xyz * (1.0 - (region.shade_darkness * (1.0 - fetchColor(param_13, region, u_textures, push_constants, u_samplers).w)));
            color.x = _432.x;
            color.y = _432.y;
            color.z = _432.z;
        }
        float shadow = 0.0;
        uint _442 = rank + 1u;
        for (uint later_1 = _442; later_1 <= region.member_count; later_1++)
        {
            uint param_14 = later_1;
            Member caster = findMember(param_14, region, push_constants);
            if (caster.shadow_darkness <= 0.0)
            {
                continue;
            }
            int2 param_15 = int2(floor(center + (region.toward_light * caster.shadow_offset)));
            if (fetchShown(param_15, region, u_textures, push_constants, u_samplers) == later_1)
            {
                shadow = fast::max(shadow, caster.shadow_darkness);
            }
        }
        float4 _486 = color;
        float3 _488 = _486.xyz * (1.0 - shadow);
        color.x = _488.x;
        color.y = _488.y;
        color.z = _488.z;
        float4 _495 = color;
        float _502 = color.w;
        float3 _509 = mix(_495.xyz, region.edge_color.xyz * _502, float3(edge * region.edge_color.w));
        color.x = _509.x;
        color.y = _509.y;
        color.z = _509.z;
    }
    float outline_alpha = region.outline_color.w * outline;
    out.frag_color = color + (float4(region.outline_color.xyz * outline_alpha, outline_alpha) * (1.0 - color.w));
    return out;
}

