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
};

static inline __attribute__((always_inline))
float4 sampleOr(thread const uint& texture_index, thread const uint& sampler_index, thread const float4& fallback, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& in_texcoord)
{
    if (texture_index == 4294967295u)
    {
        return fallback;
    }
    uint _94 = texture_index;
    uint _103 = sampler_index;
    return u_textures[_94].sample(u_samplers[_103], in_texcoord);
}

static inline __attribute__((always_inline))
float3 findNormal(thread const Draw& draw, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& in_texcoord, thread float3& in_normal, thread float4& in_tangent, thread bool& gl_FrontFacing)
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
        float3 _464 = texel;
        float2 _466 = _464.xy * draw.factors.z;
        texel.x = _466.x;
        texel.y = _466.y;
        n = fast::normalize(((t * texel.x) + (b * texel.y)) + (n * texel.z));
    }
    float3 _490;
    if (gl_FrontFacing)
    {
        _490 = n;
    }
    else
    {
        _490 = -n;
    }
    return _490;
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
    bool _319 = any(uv < float2(0.0));
    bool _327;
    if (!_319)
    {
        _327 = any(uv > float2(1.0));
    }
    else
    {
        _327 = _319;
    }
    bool _335;
    if (!_327)
    {
        _335 = ndc.z > 1.0;
    }
    else
    {
        _335 = _327;
    }
    if (_335)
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
    Draw _526;
    _526.model = push_constants.draws->draws[in.in_draw].model;
    _526.normal_matrix[0] = push_constants.draws->draws[in.in_draw].normal_matrix[0];
    _526.normal_matrix[1] = push_constants.draws->draws[in.in_draw].normal_matrix[1];
    _526.normal_matrix[2] = push_constants.draws->draws[in.in_draw].normal_matrix[2];
    _526.base_color = push_constants.draws->draws[in.in_draw].base_color;
    _526.emissive_cutoff = push_constants.draws->draws[in.in_draw].emissive_cutoff;
    _526.factors = push_constants.draws->draws[in.in_draw].factors;
    _526.textures = push_constants.draws->draws[in.in_draw].textures;
    _526.more_textures = push_constants.draws->draws[in.in_draw].more_textures;
    _526.samplers = push_constants.draws->draws[in.in_draw].samplers;
    _526.more_samplers = push_constants.draws->draws[in.in_draw].more_samplers;
    Draw draw = _526;
    FrameData _535;
    _535.ambient = push_constants.frames->frame.ambient;
    _535.camera_position = push_constants.frames->frame.camera_position;
    _535.sun_direction = push_constants.frames->frame.sun_direction;
    _535.sun_radiance = push_constants.frames->frame.sun_radiance;
    _535.light_count = push_constants.frames->frame.light_count;
    _535.shadow_map = push_constants.frames->frame.shadow_map;
    _535.shadow_view_projection = push_constants.frames->frame.shadow_view_projection;
    _535.shadow_texel = push_constants.frames->frame.shadow_texel;
    _535.shadow_distance = push_constants.frames->frame.shadow_distance;
    _535.shadow_sampler = push_constants.frames->frame.shadow_sampler;
    _535.alpha_to_coverage = push_constants.frames->frame.alpha_to_coverage;
    _535.depth_axis = push_constants.frames->frame.depth_axis;
    _535.cluster_tile = push_constants.frames->frame.cluster_tile;
    _535.cluster_slice_scale = push_constants.frames->frame.cluster_slice_scale;
    _535.cluster_slice_bias = push_constants.frames->frame.cluster_slice_bias;
    _535.cluster_logarithmic = push_constants.frames->frame.cluster_logarithmic;
    FrameData frame = _535;
    uint param = draw.textures.x;
    uint param_1 = draw.samplers.x;
    float4 param_2 = float4(1.0);
    float4 base = draw.base_color * sampleOr(param, param_1, param_2, u_textures, u_samplers, in.in_texcoord);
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
    uint param_3 = draw.textures.y;
    uint param_4 = draw.samplers.y;
    float4 param_5 = float4(1.0);
    float4 _packed = sampleOr(param_3, param_4, param_5, u_textures, u_samplers, in.in_texcoord);
    float metallic = fast::clamp(draw.factors.x * _packed.z, 0.0, 1.0);
    float roughness = fast::clamp(draw.factors.y * _packed.y, 0.04500000178813934326171875, 1.0);
    float a = roughness * roughness;
    Draw param_6 = draw;
    float3 n = findNormal(param_6, u_textures, u_samplers, in.in_texcoord, in.in_normal, in.in_tangent, gl_FrontFacing);
    float3 v = fast::normalize(frame.camera_position.xyz - in.in_world);
    uint param_7 = draw.textures.w;
    uint param_8 = draw.samplers.w;
    float4 param_9 = float4(1.0);
    float occlusion = 1.0 + (draw.factors.w * (sampleOr(param_7, param_8, param_9, u_textures, u_samplers, in.in_texcoord).x - 1.0));
    float3 color = (base.xyz * frame.ambient.xyz) * occlusion;
    if (frame.sun_direction.w != 0.0)
    {
        float3 surface = fast::normalize(in.in_normal) * (gl_FrontFacing ? 1.0 : (-1.0));
        FrameData param_10 = frame;
        float3 param_11 = in.in_world;
        float3 param_12 = surface;
        float sun = findSunLight(param_10, param_11, param_12, u_textures, u_samplers);
        float3 param_13 = n;
        float3 param_14 = v;
        float3 param_15 = frame.sun_direction.xyz;
        float3 param_16 = frame.sun_radiance.xyz * sun;
        float3 param_17 = base.xyz;
        float param_18 = metallic;
        float param_19 = a;
        color += shade(param_13, param_14, param_15, param_16, param_17, param_18, param_19);
    }
    uint2 cell = uint2(0u);
    if (frame.light_count > 0u)
    {
        uint2 tile = min(uint2(gl_FragCoord.xy / frame.cluster_tile), uint2(15u, 8u));
        float depth = dot(frame.depth_axis.xyz, in.in_world) + frame.depth_axis.w;
        float _727;
        if (frame.cluster_logarithmic != 0u)
        {
            _727 = log(fast::max(depth, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _727 = depth;
        }
        float x = _727;
        uint slice = uint(fast::clamp(floor((x * frame.cluster_slice_scale) - frame.cluster_slice_bias), 0.0, 23.0));
        cell = push_constants.frames->frame.cluster_cells->cells[(((slice * 9u) + tile.y) * 16u) + tile.x];
    }
    for (uint at = 0u; at < cell.y; at++)
    {
        uint index = push_constants.frames->frame.cluster_lights->indices[cell.x + at];
        PointLight_1 _807;
        _807.position_range = push_constants.frames->frame.lights->lights[index].position_range;
        _807.radiance = push_constants.frames->frame.lights->lights[index].radiance;
        PointLight_1 light = _807;
        float3 to_light = light.position_range.xyz - in.in_world;
        float distance_squared = fast::max(dot(to_light, to_light), 9.9999997473787516355514526367188e-05);
        float reach = distance_squared / (light.position_range.w * light.position_range.w);
        float window = fast::clamp(1.0 - (reach * reach), 0.0, 1.0);
        float3 radiance = light.radiance.xyz * ((window * window) / distance_squared);
        float3 param_20 = n;
        float3 param_21 = v;
        float3 param_22 = to_light * rsqrt(distance_squared);
        float3 param_23 = radiance;
        float3 param_24 = base.xyz;
        float param_25 = metallic;
        float param_26 = a;
        color += shade(param_20, param_21, param_22, param_23, param_24, param_25, param_26);
    }
    uint param_27 = draw.more_textures.x;
    uint param_28 = draw.more_samplers.x;
    float4 param_29 = float4(1.0);
    color += (draw.emissive_cutoff.xyz * sampleOr(param_27, param_28, param_29, u_textures, u_samplers, in.in_texcoord).xyz);
    out.frag_color = float4(color, alpha);
    return out;
}

