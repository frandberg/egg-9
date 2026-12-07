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

struct PointLights;
struct ClusterCells;
struct ClusterLights;
struct Vertices;
struct Draws;
struct Frames;
struct Draw_1;
struct FrameData_1;
struct PointLight;

struct FrameData
{
    float4 ambient;
    float4 camera_position;
    float4 sun_direction;
    float4 sun_radiance;
    device PointLights* lights;
    uint light_count;
    uint shadow_map;
    float4x4 shadow_view_projection;
    float shadow_texel;
    float shadow_distance;
    uint shadow_sampler;
    uint alpha_to_coverage;
    device ClusterCells* cluster_cells;
    device ClusterLights* cluster_lights;
    float4 depth_axis;
    float2 cluster_tile;
    float cluster_slice_scale;
    float cluster_slice_bias;
    uint cluster_logarithmic;
};

struct PointLight
{
    float4 position_range;
    float4 radiance;
};

struct PointLights
{
    PointLight lights[1];
};

struct ClusterCells
{
    uint2 cells[1];
};

struct ClusterLights
{
    uint indices[1];
};

struct Detail
{
    float texel;
    float weight;
    float3 facing;
    float3x3 axes;
};

struct Draw
{
    float4x4 model;
    spvUnsafeArray<float4, 3> normal_matrix;
    float4 base_color;
    float4 emissive_cutoff;
    float4 factors;
    uint4 textures;
    uint4 more_textures;
    uint4 samplers;
    uint4 more_samplers;
    uint4 detail;
    float4 detail_factors;
};

struct PushConstants
{
    float4x4 view_projection;
    device Vertices* vertices;
    device Draws* draws;
    device Frames* frames;
};

struct Vertex
{
    float4 position_u;
    float4 normal_v;
    float4 tangent;
};

struct Vertices
{
    Vertex vertices[1];
};

struct Draw_1
{
    float4x4 model;
    float4 normal_matrix[3];
    float4 base_color;
    float4 emissive_cutoff;
    float4 factors;
    uint4 textures;
    uint4 more_textures;
    uint4 samplers;
    uint4 more_samplers;
    uint4 detail;
    float4 detail_factors;
};

struct Draws
{
    Draw_1 draws[1];
};

struct FrameData_1
{
    float4 ambient;
    float4 camera_position;
    float4 sun_direction;
    float4 sun_radiance;
    device PointLights* lights;
    uint light_count;
    uint shadow_map;
    float4x4 shadow_view_projection;
    float shadow_texel;
    float shadow_distance;
    uint shadow_sampler;
    uint alpha_to_coverage;
    device ClusterCells* cluster_cells;
    device ClusterLights* cluster_lights;
    float4 depth_axis;
    float2 cluster_tile;
    float cluster_slice_scale;
    float cluster_slice_bias;
    uint cluster_logarithmic;
};

struct Frames
{
    FrameData_1 frame;
};

struct PointLight_1
{
    float4 position_range;
    float4 radiance;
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
    float3 in_world [[user(locn0)]];
    float3 in_normal [[user(locn1)]];
    float4 in_tangent [[user(locn2)]];
    float2 in_texcoord [[user(locn3)]];
    uint in_draw [[user(locn4)]];
    float3 in_local [[user(locn5)]];
};

static inline __attribute__((always_inline))
Detail findDetail(thread const Draw& draw, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& in_texcoord, thread float3& in_normal, thread float3& in_local)
{
    float3 local_x = dfdx(in_local);
    float3 local_y = dfdy(in_local);
    float2 uv_x = dfdx(in_texcoord);
    float2 uv_y = dfdy(in_texcoord);
    uint _976;
    if (draw.textures.x != 4294967295u)
    {
        _976 = draw.textures.x;
    }
    else
    {
        _976 = draw.textures.z;
    }
    uint base_index = _976;
    uint _989;
    if (draw.textures.x != 4294967295u)
    {
        _989 = draw.samplers.x;
    }
    else
    {
        _989 = draw.samplers.z;
    }
    uint base_sampler = _989;
    Detail detail;
    detail.texel = 0.0;
    detail.weight = fast::clamp(draw.detail_factors.y, 0.0, 1.0);
    if (base_index != 4294967295u)
    {
        uint _1010 = base_index;
        uint _1014 = base_sampler;
        float2 size = float2(int2(u_textures[_1010].get_width(), u_textures[_1010].get_height()));
        float texels_per_pixel = fast::max(length(uv_x * size), length(uv_y * size));
        float units_per_pixel = fast::max(length(local_x), length(local_y));
        detail.texel = units_per_pixel / fast::max(texels_per_pixel, 9.9999999392252902907785028219223e-09);
        detail.weight *= fast::clamp(-log2(fast::max(texels_per_pixel, 9.9999999392252902907785028219223e-09)), 0.0, 1.0);
    }
    detail.axes = float3x3(float3(fast::normalize(draw.model[0].xyz)), float3(fast::normalize(draw.model[1].xyz)), float3(fast::normalize(draw.model[2].xyz)));
    float3 facing = abs(transpose(detail.axes) * fast::normalize(in_normal));
    facing *= facing;
    facing *= facing;
    detail.facing = facing / float3((facing.x + facing.y) + facing.z);
    return detail;
}

static inline __attribute__((always_inline))
float4 sampleOr(thread const uint& texture_index, thread const uint& sampler_index, thread const float4& fallback, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& in_texcoord)
{
    if (texture_index == 4294967295u)
    {
        return fallback;
    }
    uint _142 = texture_index;
    uint _151 = sampler_index;
    return u_textures[_142].sample(u_samplers[_151], in_texcoord);
}

static inline __attribute__((always_inline))
float findCoarseLevel(thread const Detail& detail, thread const float& repeats, thread const float2& size)
{
    if (detail.texel == 0.0)
    {
        return 32.0;
    }
    return fast::max(log2((detail.texel * repeats) * fast::max(size.x, size.y)), 0.0);
}

static inline __attribute__((always_inline))
float2 projectDetailX(thread const float3& local)
{
    return float2(local.z, -local.y);
}

static inline __attribute__((always_inline))
float2 projectDetailY(thread const float3& local)
{
    return float2(local.x, -local.z);
}

static inline __attribute__((always_inline))
float2 projectDetailZ(thread const float3& local)
{
    return float2(local.x, -local.y);
}

static inline __attribute__((always_inline))
float4 sampleDetail(thread const uint& texture_index, thread const uint& sampler_index, thread const Detail& detail, thread const float3& at, thread const float& lod, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers)
{
    float4 x;
    float4 y;
    float4 z;
    if (lod < 0.0)
    {
        uint _513 = texture_index;
        uint _517 = sampler_index;
        float3 param = at;
        x = u_textures[_513].sample(u_samplers[_517], projectDetailX(param));
        uint _527 = texture_index;
        uint _531 = sampler_index;
        float3 param_1 = at;
        y = u_textures[_527].sample(u_samplers[_531], projectDetailY(param_1));
        uint _541 = texture_index;
        uint _545 = sampler_index;
        float3 param_2 = at;
        z = u_textures[_541].sample(u_samplers[_545], projectDetailZ(param_2));
    }
    else
    {
        uint _555 = texture_index;
        uint _559 = sampler_index;
        float3 param_3 = at;
        x = u_textures[_555].sample(u_samplers[_559], projectDetailX(param_3), level(lod));
        uint _569 = texture_index;
        uint _573 = sampler_index;
        float3 param_4 = at;
        y = u_textures[_569].sample(u_samplers[_573], projectDetailY(param_4), level(lod));
        uint _583 = texture_index;
        uint _587 = sampler_index;
        float3 param_5 = at;
        z = u_textures[_583].sample(u_samplers[_587], projectDetailZ(param_5), level(lod));
    }
    return ((x * detail.facing.x) + (y * detail.facing.y)) + (z * detail.facing.z);
}

static inline __attribute__((always_inline))
float3 findDetailColor(thread const Draw& draw, thread const Detail& detail, thread const float3& at, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers)
{
    uint index = draw.detail.x;
    uint sampler_index = draw.detail.z;
    uint _638 = index;
    uint _642 = sampler_index;
    Detail param = detail;
    float param_1 = draw.detail_factors.x;
    float2 param_2 = float2(int2(u_textures[_638].get_width(), u_textures[_638].get_height()));
    float coarse = findCoarseLevel(param, param_1, param_2);
    uint param_3 = index;
    uint param_4 = sampler_index;
    Detail param_5 = detail;
    float3 param_6 = at;
    float param_7 = -1.0;
    float3 fine = sampleDetail(param_3, param_4, param_5, param_6, param_7, u_textures, u_samplers).xyz;
    uint param_8 = index;
    uint param_9 = sampler_index;
    Detail param_10 = detail;
    float3 param_11 = at;
    float param_12 = coarse;
    float3 average = sampleDetail(param_8, param_9, param_10, param_11, param_12, u_textures, u_samplers).xyz;
    return mix(float3(1.0), fine / fast::max(average, float3(9.9999997473787516355514526367188e-05)), float3(detail.weight));
}

static inline __attribute__((always_inline))
float2 findSlope(thread const float4& texel)
{
    float3 n = (texel.xyz * 2.0) - float3(1.0);
    return n.xy / float2(fast::max(n.z, 0.001000000047497451305389404296875));
}

static inline __attribute__((always_inline))
float3 findDetailTilt(thread const Draw& draw, thread const Detail& detail, thread const float3& at, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers)
{
    uint index = draw.detail.y;
    uint sampler_index = draw.detail.w;
    uint _702 = index;
    uint _706 = sampler_index;
    Detail param = detail;
    float param_1 = draw.detail_factors.x;
    float2 param_2 = float2(int2(u_textures[_702].get_width(), u_textures[_702].get_height()));
    float coarse = findCoarseLevel(param, param_1, param_2);
    uint _722 = index;
    uint _726 = sampler_index;
    float3 param_3 = at;
    float4 param_4 = u_textures[_722].sample(u_samplers[_726], projectDetailX(param_3), level(coarse));
    float2 x = findSlope(param_4);
    uint _739 = index;
    uint _743 = sampler_index;
    float3 param_5 = at;
    float4 param_6 = u_textures[_739].sample(u_samplers[_743], projectDetailY(param_5), level(coarse));
    float2 y = findSlope(param_6);
    uint _756 = index;
    uint _760 = sampler_index;
    float3 param_7 = at;
    float4 param_8 = u_textures[_756].sample(u_samplers[_760], projectDetailZ(param_7), level(coarse));
    float2 z = findSlope(param_8);
    uint _772 = index;
    uint _776 = sampler_index;
    float3 param_9 = at;
    float4 param_10 = u_textures[_772].sample(u_samplers[_776], projectDetailX(param_9));
    x = findSlope(param_10) - x;
    uint _789 = index;
    uint _793 = sampler_index;
    float3 param_11 = at;
    float4 param_12 = u_textures[_789].sample(u_samplers[_793], projectDetailY(param_11));
    y = findSlope(param_12) - y;
    uint _806 = index;
    uint _810 = sampler_index;
    float3 param_13 = at;
    float4 param_14 = u_textures[_806].sample(u_samplers[_810], projectDetailZ(param_13));
    z = findSlope(param_14) - z;
    float3 local = ((float3(0.0, x.y, x.x) * detail.facing.x) + (float3(y.x, 0.0, y.y) * detail.facing.y)) + (float3(z.x, z.y, 0.0) * detail.facing.z);
    return (detail.axes * local) * detail.weight;
}

static inline __attribute__((always_inline))
float3 findNormal(thread const Draw& draw, thread const Detail& detail, thread const float3& at, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& in_texcoord, thread float3& in_normal, thread float4& in_tangent, thread bool& gl_FrontFacing)
{
    float3 n = fast::normalize(in_normal);
    if (draw.textures.z != 4294967295u)
    {
        float3 t = fast::normalize(in_tangent.xyz - (n * dot(n, in_tangent.xyz)));
        float3 b = cross(n, t) * in_tangent.w;
        uint param = draw.textures.z;
        uint param_1 = draw.samplers.z;
        float4 param_2 = float4(0.5, 0.5, 1.0, 1.0);
        float3 texel = (sampleOr(param, param_1, param_2, u_textures, u_samplers, in_texcoord).xyz * 2.0) - float3(1.0);
        float3 _909 = texel;
        float2 _911 = _909.xy * draw.factors.z;
        texel.x = _911.x;
        texel.y = _911.y;
        n = fast::normalize(((t * texel.x) + (b * texel.y)) + (n * texel.z));
    }
    if (draw.detail.y != 4294967295u)
    {
        Draw param_3 = draw;
        Detail param_4 = detail;
        float3 param_5 = at;
        n = fast::normalize(n + findDetailTilt(param_3, param_4, param_5, u_textures, u_samplers));
    }
    float3 _949;
    if (gl_FrontFacing)
    {
        _949 = n;
    }
    else
    {
        _949 = -n;
    }
    return _949;
}

static inline __attribute__((always_inline))
float findSunLight(thread const FrameData& frame, thread const float3& world, thread const float3& normal, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers)
{
    if (frame.shadow_map == 4294967295u)
    {
        return 1.0;
    }
    if (distance(world, frame.camera_position.xyz) > frame.shadow_distance)
    {
        return 1.0;
    }
    float4 clip = frame.shadow_view_projection * float4(world + (normal * (frame.shadow_texel * 1.5)), 1.0);
    float3 ndc = clip.xyz / float3(clip.w);
    float2 uv = (ndc.xy * 0.5) + float2(0.5);
    bool _366 = any(uv < float2(0.0));
    bool _374;
    if (!_366)
    {
        _374 = any(uv > float2(1.0));
    }
    else
    {
        _374 = _366;
    }
    bool _382;
    if (!_374)
    {
        _382 = ndc.z > 1.0;
    }
    else
    {
        _382 = _374;
    }
    if (_382)
    {
        return 1.0;
    }
    float2 texel = float2(1.0) / float2(int2(u_textures[frame.shadow_map].get_width(), u_textures[frame.shadow_map].get_height()));
    float lit = 0.0;
    for (int y = -1; y <= 1; y++)
    {
        for (int x = -1; x <= 1; x++)
        {
            float depth = u_textures[frame.shadow_map].sample(u_samplers[frame.shadow_sampler], (uv + (float2(float(x), float(y)) * texel))).x;
            lit += float(ndc.z <= depth);
        }
    }
    return lit / 9.0;
}

static inline __attribute__((always_inline))
float3 reflectFresnel(thread const float& v_dot_h, thread const float3& f0)
{
    return f0 + ((float3(1.0) - f0) * powr(1.0 - v_dot_h, 5.0));
}

static inline __attribute__((always_inline))
float distributeMicrofacets(thread const float& n_dot_h, thread const float& a)
{
    float a2 = a * a;
    float d = ((n_dot_h * n_dot_h) * (a2 - 1.0)) + 1.0;
    return a2 / ((3.1415927410125732421875 * d) * d);
}

static inline __attribute__((always_inline))
float maskMicrofacets(thread const float& n_dot_v, thread const float& n_dot_l, thread const float& a)
{
    float a2 = a * a;
    float from_view = n_dot_l * sqrt(((n_dot_v * n_dot_v) * (1.0 - a2)) + a2);
    float from_light = n_dot_v * sqrt(((n_dot_l * n_dot_l) * (1.0 - a2)) + a2);
    return 0.5 / (from_view + from_light);
}

static inline __attribute__((always_inline))
float3 shade(thread const float3& n, thread const float3& v, thread const float3& l, thread const float3& radiance, thread const float3& base, thread const float& metallic, thread const float& a)
{
    float n_dot_l = dot(n, l);
    if (n_dot_l <= 0.0)
    {
        return float3(0.0);
    }
    float n_dot_v = fast::max(dot(n, v), 9.9999997473787516355514526367188e-05);
    float3 h = fast::normalize(l + v);
    float3 f0 = mix(float3(0.039999999105930328369140625), base, float3(metallic));
    float param = fast::max(dot(v, h), 0.0);
    float3 param_1 = f0;
    float3 fresnel = reflectFresnel(param, param_1);
    float param_2 = fast::max(dot(n, h), 0.0);
    float param_3 = a;
    float param_4 = n_dot_v;
    float param_5 = n_dot_l;
    float param_6 = a;
    float3 specular = fresnel * (distributeMicrofacets(param_2, param_3) * maskMicrofacets(param_4, param_5, param_6));
    float3 diffuse = (((float3(1.0) - fresnel) * (1.0 - metallic)) * base) / float3(3.1415927410125732421875);
    return ((diffuse + specular) * radiance) * n_dot_l;
}

fragment main0_out main0(main0_in in [[stage_in]], const device spvDescriptorSetBuffer0& spvDescriptorSet0 [[buffer(0)]], const device spvDescriptorSetBuffer1& spvDescriptorSet1 [[buffer(1)]], constant PushConstants& push_constants [[buffer(2)]], bool gl_FrontFacing [[front_facing]], float4 gl_FragCoord [[position]])
{
    spvDescriptorArray<texture2d<float>> u_textures {spvDescriptorSet0.u_textures};
    spvDescriptorArray<sampler> u_samplers {spvDescriptorSet1.u_samplers};

    main0_out out = {};
    Draw _1132;
    _1132.model = push_constants.draws->draws[in.in_draw].model;
    _1132.normal_matrix[0] = push_constants.draws->draws[in.in_draw].normal_matrix[0];
    _1132.normal_matrix[1] = push_constants.draws->draws[in.in_draw].normal_matrix[1];
    _1132.normal_matrix[2] = push_constants.draws->draws[in.in_draw].normal_matrix[2];
    _1132.base_color = push_constants.draws->draws[in.in_draw].base_color;
    _1132.emissive_cutoff = push_constants.draws->draws[in.in_draw].emissive_cutoff;
    _1132.factors = push_constants.draws->draws[in.in_draw].factors;
    _1132.textures = push_constants.draws->draws[in.in_draw].textures;
    _1132.more_textures = push_constants.draws->draws[in.in_draw].more_textures;
    _1132.samplers = push_constants.draws->draws[in.in_draw].samplers;
    _1132.more_samplers = push_constants.draws->draws[in.in_draw].more_samplers;
    _1132.detail = push_constants.draws->draws[in.in_draw].detail;
    _1132.detail_factors = push_constants.draws->draws[in.in_draw].detail_factors;
    Draw draw = _1132;
    FrameData _1140;
    _1140.ambient = push_constants.frames->frame.ambient;
    _1140.camera_position = push_constants.frames->frame.camera_position;
    _1140.sun_direction = push_constants.frames->frame.sun_direction;
    _1140.sun_radiance = push_constants.frames->frame.sun_radiance;
    _1140.light_count = push_constants.frames->frame.light_count;
    _1140.shadow_map = push_constants.frames->frame.shadow_map;
    _1140.shadow_view_projection = push_constants.frames->frame.shadow_view_projection;
    _1140.shadow_texel = push_constants.frames->frame.shadow_texel;
    _1140.shadow_distance = push_constants.frames->frame.shadow_distance;
    _1140.shadow_sampler = push_constants.frames->frame.shadow_sampler;
    _1140.alpha_to_coverage = push_constants.frames->frame.alpha_to_coverage;
    _1140.depth_axis = push_constants.frames->frame.depth_axis;
    _1140.cluster_tile = push_constants.frames->frame.cluster_tile;
    _1140.cluster_slice_scale = push_constants.frames->frame.cluster_slice_scale;
    _1140.cluster_slice_bias = push_constants.frames->frame.cluster_slice_bias;
    _1140.cluster_logarithmic = push_constants.frames->frame.cluster_logarithmic;
    FrameData frame = _1140;
    Draw param = draw;
    Detail detail = findDetail(param, u_textures, u_samplers, in.in_texcoord, in.in_normal, in.in_local);
    float3 at = in.in_local * draw.detail_factors.x;
    uint param_1 = draw.textures.x;
    uint param_2 = draw.samplers.x;
    float4 param_3 = float4(1.0);
    float4 base = draw.base_color * sampleOr(param_1, param_2, param_3, u_textures, u_samplers, in.in_texcoord);
    if (draw.detail.x != 4294967295u)
    {
        Draw param_4 = draw;
        Detail param_5 = detail;
        float3 param_6 = at;
        float4 _1175 = base;
        float3 _1177 = _1175.xyz * findDetailColor(param_4, param_5, param_6, u_textures, u_samplers);
        base.x = _1177.x;
        base.y = _1177.y;
        base.z = _1177.z;
    }
    float alpha = 1.0;
    float cutoff = draw.emissive_cutoff.w;
    if (frame.alpha_to_coverage != 0u)
    {
        alpha = fast::clamp(((base.w - cutoff) / fast::max(fwidth(base.w), 9.9999997473787516355514526367188e-05)) + 0.5, 0.0, 1.0);
        if (alpha <= 0.0)
        {
            discard_fragment();
        }
    }
    else
    {
        if (base.w < cutoff)
        {
            discard_fragment();
        }
    }
    uint param_7 = draw.textures.y;
    uint param_8 = draw.samplers.y;
    float4 param_9 = float4(1.0);
    float4 _packed = sampleOr(param_7, param_8, param_9, u_textures, u_samplers, in.in_texcoord);
    float metallic = fast::clamp(draw.factors.x * _packed.z, 0.0, 1.0);
    float roughness = fast::clamp(draw.factors.y * _packed.y, 0.04500000178813934326171875, 1.0);
    float a = roughness * roughness;
    Draw param_10 = draw;
    Detail param_11 = detail;
    float3 param_12 = at;
    float3 n = findNormal(param_10, param_11, param_12, u_textures, u_samplers, in.in_texcoord, in.in_normal, in.in_tangent, gl_FrontFacing);
    float3 v = fast::normalize(frame.camera_position.xyz - in.in_world);
    uint param_13 = draw.textures.w;
    uint param_14 = draw.samplers.w;
    float4 param_15 = float4(1.0);
    float occlusion = 1.0 + (draw.factors.w * (sampleOr(param_13, param_14, param_15, u_textures, u_samplers, in.in_texcoord).x - 1.0));
    float3 color = (base.xyz * frame.ambient.xyz) * occlusion;
    if (frame.sun_direction.w != 0.0)
    {
        float3 surface = fast::normalize(in.in_normal) * (gl_FrontFacing ? 1.0 : (-1.0));
        FrameData param_16 = frame;
        float3 param_17 = in.in_world;
        float3 param_18 = surface;
        float sun = findSunLight(param_16, param_17, param_18, u_textures, u_samplers);
        float3 param_19 = n;
        float3 param_20 = v;
        float3 param_21 = frame.sun_direction.xyz;
        float3 param_22 = frame.sun_radiance.xyz * sun;
        float3 param_23 = base.xyz;
        float param_24 = metallic;
        float param_25 = a;
        color += shade(param_19, param_20, param_21, param_22, param_23, param_24, param_25);
    }
    uint2 cell = uint2(0u);
    if (frame.light_count > 0u)
    {
        uint2 tile = min(uint2(gl_FragCoord.xy / frame.cluster_tile), uint2(15u, 8u));
        float depth = dot(frame.depth_axis.xyz, in.in_world) + frame.depth_axis.w;
        float _1365;
        if (frame.cluster_logarithmic != 0u)
        {
            _1365 = log(fast::max(depth, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _1365 = depth;
        }
        float x = _1365;
        uint slice = uint(fast::clamp(floor((x * frame.cluster_slice_scale) - frame.cluster_slice_bias), 0.0, 23.0));
        cell = push_constants.frames->frame.cluster_cells->cells[(((slice * 9u) + tile.y) * 16u) + tile.x];
    }
    for (uint at_1 = 0u; at_1 < cell.y; at_1++)
    {
        uint index = push_constants.frames->frame.cluster_lights->indices[cell.x + at_1];
        PointLight_1 _1445;
        _1445.position_range = push_constants.frames->frame.lights->lights[index].position_range;
        _1445.radiance = push_constants.frames->frame.lights->lights[index].radiance;
        PointLight_1 light = _1445;
        float3 to_light = light.position_range.xyz - in.in_world;
        float distance_squared = fast::max(dot(to_light, to_light), 9.9999997473787516355514526367188e-05);
        float reach = distance_squared / (light.position_range.w * light.position_range.w);
        float window = fast::clamp(1.0 - (reach * reach), 0.0, 1.0);
        float3 radiance = light.radiance.xyz * ((window * window) / distance_squared);
        float3 param_26 = n;
        float3 param_27 = v;
        float3 param_28 = to_light * rsqrt(distance_squared);
        float3 param_29 = radiance;
        float3 param_30 = base.xyz;
        float param_31 = metallic;
        float param_32 = a;
        color += shade(param_26, param_27, param_28, param_29, param_30, param_31, param_32);
    }
    uint param_33 = draw.more_textures.x;
    uint param_34 = draw.more_samplers.x;
    float4 param_35 = float4(1.0);
    color += (draw.emissive_cutoff.xyz * sampleOr(param_33, param_34, param_35, u_textures, u_samplers, in.in_texcoord).xyz);
    out.frag_color = float4(color, alpha);
    return out;
}

