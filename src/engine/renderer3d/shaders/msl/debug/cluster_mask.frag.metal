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
struct VisibleClusters;
struct Draws;
struct Frames;
struct ClusterInstances;
struct Vertices;
struct Clusters;
struct ClusterIndices;
struct ClusterTriangles;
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
    uint coloring;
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
    float3 at;
    float3 at_x;
    float3 at_y;
    float coarse;
    float weight;
    float3 facing;
    float3x3 axes;
};

struct Projections
{
    float4 x;
    float4 y;
    float4 z;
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
    device VisibleClusters* visible;
    device Draws* draws;
    device Frames* frames;
    device ClusterInstances* instances;
};

struct VisibleClusters
{
    uint2 entries[1];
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
    uint coloring;
};

struct Frames
{
    FrameData_1 frame;
};

struct ClusterInstance
{
    device Vertices* vertices;
    device Clusters* clusters;
    device ClusterIndices* indices;
    device ClusterTriangles* triangles;
    uint draw;
    uint list;
    uint visible_offset;
    uint first_cluster;
    uint cluster_count;
    float scale;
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

struct Cluster
{
    float4 bounds;
    float4 sphere;
    float4 parent_sphere;
    float deviation;
    float parent_deviation;
    uint first_index;
    uint vertex_count;
    uint first_triangle;
    uint triangle_count;
    char _m0_final_padding[8];
};

struct Clusters
{
    Cluster clusters[1];
};

struct ClusterIndices
{
    uint indices[1];
};

struct ClusterTriangles
{
    uint triangles[1];
};

struct ClusterInstances
{
    ClusterInstance instances[1];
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
    uint2 in_part [[user(locn6)]];
};

static inline __attribute__((always_inline))
Detail findDetail(thread const Draw& draw, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& in_texcoord, thread float3& in_normal, thread float3& in_local)
{
    float repeats = draw.detail_factors.x;
    Detail detail;
    detail.at = in_local * repeats;
    float3 local_x = dfdx(in_local);
    float3 local_y = dfdy(in_local);
    detail.at_x = local_x * repeats;
    detail.at_y = local_y * repeats;
    float pixel = fast::max(length(local_x), length(local_y));
    float2 uv_x = dfdx(in_texcoord);
    float2 uv_y = dfdy(in_texcoord);
    uint _1123;
    if (draw.textures.x != 4294967295u)
    {
        _1123 = draw.textures.x;
    }
    else
    {
        _1123 = draw.textures.z;
    }
    uint base_index = _1123;
    uint _1136;
    if (draw.textures.x != 4294967295u)
    {
        _1136 = draw.samplers.x;
    }
    else
    {
        _1136 = draw.samplers.z;
    }
    uint base_sampler = _1136;
    detail.coarse = 0.0;
    if (base_index != 4294967295u)
    {
        uint _1152 = base_index;
        uint _1156 = base_sampler;
        float2 size = float2(int2(u_textures[_1152].get_width(), u_textures[_1152].get_height()));
        float texels_per_pixel = fast::max(length(uv_x * size), length(uv_y * size));
        float texel = pixel / fast::max(texels_per_pixel, 9.9999999392252902907785028219223e-09);
        detail.coarse = fast::max(texel, pixel) * repeats;
    }
    detail.weight = draw.detail_factors.y;
    detail.axes = float3x3(float3(fast::normalize(draw.model[0].xyz)), float3(fast::normalize(draw.model[1].xyz)), float3(fast::normalize(draw.model[2].xyz)));
    float3 face = cross(local_x, local_y);
    float3 _1223;
    if (dot(face, face) > 0.0)
    {
        _1223 = abs(fast::normalize(face));
    }
    else
    {
        _1223 = abs(transpose(detail.axes) * fast::normalize(in_normal));
    }
    float3 facing = _1223;
    facing *= facing;
    facing *= facing;
    facing = fast::max((facing / float3((facing.x + facing.y) + facing.z)) - float3(0.0199999995529651641845703125), float3(0.0));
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
    uint _158 = texture_index;
    uint _167 = sampler_index;
    return u_textures[_158].sample(u_samplers[_167], in_texcoord);
}

static inline __attribute__((always_inline))
float findCoarseLevel(thread const uint& texture_index, thread const uint& sampler_index, thread const Detail& detail, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers)
{
    if (detail.coarse == 0.0)
    {
        return 32.0;
    }
    uint _794 = texture_index;
    uint _798 = sampler_index;
    float2 size = float2(int2(u_textures[_794].get_width(), u_textures[_794].get_height()));
    return fast::max(log2(detail.coarse * fast::max(size.x, size.y)), 0.0);
}

static inline __attribute__((always_inline))
float2 projectDetailX(thread const float3& at)
{
    return float2(at.z, -at.y);
}

static inline __attribute__((always_inline))
float2 projectDetailY(thread const float3& at)
{
    return float2(at.x, -at.z);
}

static inline __attribute__((always_inline))
float2 projectDetailZ(thread const float3& at)
{
    return float2(at.x, -at.y);
}

static inline __attribute__((always_inline))
Projections sampleProjections(thread const uint& texture_index, thread const uint& sampler_index, thread const Detail& detail, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers)
{
    Projections p = Projections{ float4(0.0), float4(0.0), float4(0.0) };
    if (detail.facing.x > 0.0)
    {
        uint _616 = texture_index;
        uint _620 = sampler_index;
        float3 param = detail.at;
        float3 param_1 = detail.at_x;
        float3 param_2 = detail.at_y;
        p.x = u_textures[_616].sample(u_samplers[_620], projectDetailX(param), gradient2d(projectDetailX(param_1), projectDetailX(param_2)));
    }
    if (detail.facing.y > 0.0)
    {
        uint _645 = texture_index;
        uint _649 = sampler_index;
        float3 param_3 = detail.at;
        float3 param_4 = detail.at_x;
        float3 param_5 = detail.at_y;
        p.y = u_textures[_645].sample(u_samplers[_649], projectDetailY(param_3), gradient2d(projectDetailY(param_4), projectDetailY(param_5)));
    }
    if (detail.facing.z > 0.0)
    {
        uint _673 = texture_index;
        uint _677 = sampler_index;
        float3 param_6 = detail.at;
        float3 param_7 = detail.at_x;
        float3 param_8 = detail.at_y;
        p.z = u_textures[_673].sample(u_samplers[_677], projectDetailZ(param_6), gradient2d(projectDetailZ(param_7), projectDetailZ(param_8)));
    }
    return p;
}

static inline __attribute__((always_inline))
float4 blendProjections(thread const Projections& p, thread const float3& facing)
{
    return ((p.x * facing.x) + (p.y * facing.y)) + (p.z * facing.z);
}

static inline __attribute__((always_inline))
Projections sampleProjectionsAt(thread const uint& texture_index, thread const uint& sampler_index, thread const Detail& detail, thread const float& lod, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers)
{
    Projections p = Projections{ float4(0.0), float4(0.0), float4(0.0) };
    if (detail.facing.x > 0.0)
    {
        uint _705 = texture_index;
        uint _709 = sampler_index;
        float3 param = detail.at;
        p.x = u_textures[_705].sample(u_samplers[_709], projectDetailX(param), level(lod));
    }
    if (detail.facing.y > 0.0)
    {
        uint _726 = texture_index;
        uint _730 = sampler_index;
        float3 param_1 = detail.at;
        p.y = u_textures[_726].sample(u_samplers[_730], projectDetailY(param_1), level(lod));
    }
    if (detail.facing.z > 0.0)
    {
        uint _747 = texture_index;
        uint _751 = sampler_index;
        float3 param_2 = detail.at;
        p.z = u_textures[_747].sample(u_samplers[_751], projectDetailZ(param_2), level(lod));
    }
    return p;
}

static inline __attribute__((always_inline))
float3 findDetailColor(thread const Draw& draw, thread const Detail& detail, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers)
{
    uint param = draw.detail.x;
    uint param_1 = draw.detail.z;
    Detail param_2 = detail;
    float coarse = findCoarseLevel(param, param_1, param_2, u_textures, u_samplers);
    uint param_3 = draw.detail.x;
    uint param_4 = draw.detail.z;
    Detail param_5 = detail;
    Projections param_6 = sampleProjections(param_3, param_4, param_5, u_textures, u_samplers);
    float3 param_7 = detail.facing;
    float3 fine = blendProjections(param_6, param_7).xyz;
    uint param_8 = draw.detail.x;
    uint param_9 = draw.detail.z;
    Detail param_10 = detail;
    float param_11 = coarse;
    Projections param_12 = sampleProjectionsAt(param_8, param_9, param_10, param_11, u_textures, u_samplers);
    float3 param_13 = detail.facing;
    float3 average = blendProjections(param_12, param_13).xyz;
    return mix(float3(1.0), fine / fast::max(average, float3(9.9999997473787516355514526367188e-05)), float3(detail.weight));
}

static inline __attribute__((always_inline))
float2 findSlope(thread const float4& texel)
{
    float3 n = (texel.xyz * 2.0) - float3(1.0);
    return n.xy / float2(fast::max(n.z, 0.001000000047497451305389404296875));
}

static inline __attribute__((always_inline))
float3 findDetailTilt(thread const Draw& draw, thread const Detail& detail, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers)
{
    uint param = draw.detail.y;
    uint param_1 = draw.detail.w;
    Detail param_2 = detail;
    float coarse = findCoarseLevel(param, param_1, param_2, u_textures, u_samplers);
    uint param_3 = draw.detail.y;
    uint param_4 = draw.detail.w;
    Detail param_5 = detail;
    Projections fine = sampleProjections(param_3, param_4, param_5, u_textures, u_samplers);
    uint param_6 = draw.detail.y;
    uint param_7 = draw.detail.w;
    Detail param_8 = detail;
    float param_9 = coarse;
    Projections average = sampleProjectionsAt(param_6, param_7, param_8, param_9, u_textures, u_samplers);
    float4 param_10 = fine.x;
    float4 param_11 = average.x;
    float2 x = findSlope(param_10) - findSlope(param_11);
    float4 param_12 = fine.y;
    float4 param_13 = average.y;
    float2 y = findSlope(param_12) - findSlope(param_13);
    float4 param_14 = fine.z;
    float4 param_15 = average.z;
    float2 z = findSlope(param_14) - findSlope(param_15);
    float3 local = ((float3(0.0, x.y, x.x) * detail.facing.x) + (float3(y.x, 0.0, y.y) * detail.facing.y)) + (float3(z.x, z.y, 0.0) * detail.facing.z);
    return (detail.axes * local) * detail.weight;
}

static inline __attribute__((always_inline))
float3 findNormal(thread const Draw& draw, thread const Detail& detail, const spvDescriptorArray<texture2d<float>> u_textures, const spvDescriptorArray<sampler> u_samplers, thread float2& in_texcoord, thread float3& in_normal, thread float4& in_tangent, thread bool& gl_FrontFacing)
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
        float3 _1036 = texel;
        float2 _1038 = _1036.xy * draw.factors.z;
        texel.x = _1038.x;
        texel.y = _1038.y;
        n = fast::normalize(((t * texel.x) + (b * texel.y)) + (n * texel.z));
    }
    if (draw.detail.y != 4294967295u)
    {
        Draw param_3 = draw;
        Detail param_4 = detail;
        n = fast::normalize(n + findDetailTilt(param_3, param_4, u_textures, u_samplers));
    }
    float3 _1074;
    if (gl_FrontFacing)
    {
        _1074 = n;
    }
    else
    {
        _1074 = -n;
    }
    return _1074;
}

static inline __attribute__((always_inline))
uint scramble(thread const uint& value)
{
    uint state = (value * 747796405u) + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

static inline __attribute__((always_inline))
float3 findColoring(thread const FrameData& frame, thread uint2& in_part, thread float3& in_world)
{
    uint param = in_part.x;
    uint key = scramble(param);
    if (frame.coloring == 1u)
    {
        uint param_1 = key + in_part.y;
        key = scramble(param_1);
    }
    float3 color = float3(0.20000000298023223876953125) + ((float3(uint3(key, key >> 8u, key >> 16u) & uint3(255u)) * 0.800000011920928955078125) / float3(255.0));
    float3 face = cross(dfdx(in_world), dfdy(in_world));
    float _559;
    if (dot(face, face) > 0.0)
    {
        _559 = abs(dot(fast::normalize(face), fast::normalize(frame.depth_axis.xyz)));
    }
    else
    {
        _559 = 0.0;
    }
    float facing = _559;
    return color * (0.300000011920928955078125 + (0.699999988079071044921875 * facing));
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
    bool _383 = any(uv < float2(0.0));
    bool _391;
    if (!_383)
    {
        _391 = any(uv > float2(1.0));
    }
    else
    {
        _391 = _383;
    }
    bool _399;
    if (!_391)
    {
        _399 = ndc.z > 1.0;
    }
    else
    {
        _399 = _391;
    }
    if (_399)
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
    Draw _1316;
    _1316.model = push_constants.draws->draws[in.in_draw].model;
    _1316.normal_matrix[0] = push_constants.draws->draws[in.in_draw].normal_matrix[0];
    _1316.normal_matrix[1] = push_constants.draws->draws[in.in_draw].normal_matrix[1];
    _1316.normal_matrix[2] = push_constants.draws->draws[in.in_draw].normal_matrix[2];
    _1316.base_color = push_constants.draws->draws[in.in_draw].base_color;
    _1316.emissive_cutoff = push_constants.draws->draws[in.in_draw].emissive_cutoff;
    _1316.factors = push_constants.draws->draws[in.in_draw].factors;
    _1316.textures = push_constants.draws->draws[in.in_draw].textures;
    _1316.more_textures = push_constants.draws->draws[in.in_draw].more_textures;
    _1316.samplers = push_constants.draws->draws[in.in_draw].samplers;
    _1316.more_samplers = push_constants.draws->draws[in.in_draw].more_samplers;
    _1316.detail = push_constants.draws->draws[in.in_draw].detail;
    _1316.detail_factors = push_constants.draws->draws[in.in_draw].detail_factors;
    Draw draw = _1316;
    FrameData _1324;
    _1324.ambient = push_constants.frames->frame.ambient;
    _1324.camera_position = push_constants.frames->frame.camera_position;
    _1324.sun_direction = push_constants.frames->frame.sun_direction;
    _1324.sun_radiance = push_constants.frames->frame.sun_radiance;
    _1324.light_count = push_constants.frames->frame.light_count;
    _1324.shadow_map = push_constants.frames->frame.shadow_map;
    _1324.shadow_view_projection = push_constants.frames->frame.shadow_view_projection;
    _1324.shadow_texel = push_constants.frames->frame.shadow_texel;
    _1324.shadow_distance = push_constants.frames->frame.shadow_distance;
    _1324.shadow_sampler = push_constants.frames->frame.shadow_sampler;
    _1324.alpha_to_coverage = push_constants.frames->frame.alpha_to_coverage;
    _1324.depth_axis = push_constants.frames->frame.depth_axis;
    _1324.cluster_tile = push_constants.frames->frame.cluster_tile;
    _1324.cluster_slice_scale = push_constants.frames->frame.cluster_slice_scale;
    _1324.cluster_slice_bias = push_constants.frames->frame.cluster_slice_bias;
    _1324.cluster_logarithmic = push_constants.frames->frame.cluster_logarithmic;
    _1324.coloring = push_constants.frames->frame.coloring;
    FrameData frame = _1324;
    bool _1327 = draw.detail.x != 4294967295u;
    bool _1334;
    if (!_1327)
    {
        _1334 = draw.detail.y != 4294967295u;
    }
    else
    {
        _1334 = _1327;
    }
    Detail detail;
    if (_1334)
    {
        Draw param = draw;
        detail = findDetail(param, u_textures, u_samplers, in.in_texcoord, in.in_normal, in.in_local);
    }
    uint param_1 = draw.textures.x;
    uint param_2 = draw.samplers.x;
    float4 param_3 = float4(1.0);
    float4 base = draw.base_color * sampleOr(param_1, param_2, param_3, u_textures, u_samplers, in.in_texcoord);
    if (draw.detail.x != 4294967295u)
    {
        Draw param_4 = draw;
        Detail param_5 = detail;
        float4 _1364 = base;
        float3 _1366 = _1364.xyz * findDetailColor(param_4, param_5, u_textures, u_samplers);
        base.x = _1366.x;
        base.y = _1366.y;
        base.z = _1366.z;
    }
    uint param_6 = draw.textures.y;
    uint param_7 = draw.samplers.y;
    float4 param_8 = float4(1.0);
    float4 _packed = sampleOr(param_6, param_7, param_8, u_textures, u_samplers, in.in_texcoord);
    uint param_9 = draw.textures.w;
    uint param_10 = draw.samplers.w;
    float4 param_11 = float4(1.0);
    float occlusion = 1.0 + (draw.factors.w * (sampleOr(param_9, param_10, param_11, u_textures, u_samplers, in.in_texcoord).x - 1.0));
    Draw param_12 = draw;
    Detail param_13 = detail;
    float3 n = findNormal(param_12, param_13, u_textures, u_samplers, in.in_texcoord, in.in_normal, in.in_tangent, gl_FrontFacing);
    uint param_14 = draw.more_textures.x;
    uint param_15 = draw.more_samplers.x;
    float4 param_16 = float4(1.0);
    float3 emissive = draw.emissive_cutoff.xyz * sampleOr(param_14, param_15, param_16, u_textures, u_samplers, in.in_texcoord).xyz;
    float3 _1421;
    if (frame.coloring != 0u)
    {
        FrameData param_17 = frame;
        _1421 = findColoring(param_17, in.in_part, in.in_world);
    }
    else
    {
        _1421 = float3(0.0);
    }
    float3 coloring = _1421;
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
    if (frame.coloring != 0u)
    {
        out.frag_color = float4(coloring, alpha);
        return out;
    }
    float metallic = fast::clamp(draw.factors.x * _packed.z, 0.0, 1.0);
    float roughness = fast::clamp(draw.factors.y * _packed.y, 0.04500000178813934326171875, 1.0);
    float a = roughness * roughness;
    float3 v = fast::normalize(frame.camera_position.xyz - in.in_world);
    float3 color = (base.xyz * frame.ambient.xyz) * occlusion;
    if (frame.sun_direction.w != 0.0)
    {
        float3 surface = fast::normalize(in.in_normal) * (gl_FrontFacing ? 1.0 : (-1.0));
        FrameData param_18 = frame;
        float3 param_19 = in.in_world;
        float3 param_20 = surface;
        float sun = findSunLight(param_18, param_19, param_20, u_textures, u_samplers);
        float3 param_21 = n;
        float3 param_22 = v;
        float3 param_23 = frame.sun_direction.xyz;
        float3 param_24 = frame.sun_radiance.xyz * sun;
        float3 param_25 = base.xyz;
        float param_26 = metallic;
        float param_27 = a;
        color += shade(param_21, param_22, param_23, param_24, param_25, param_26, param_27);
    }
    uint2 cell = uint2(0u);
    if (frame.light_count > 0u)
    {
        uint2 tile = min(uint2(gl_FragCoord.xy / frame.cluster_tile), uint2(15u, 8u));
        float depth = dot(frame.depth_axis.xyz, in.in_world) + frame.depth_axis.w;
        float _1590;
        if (frame.cluster_logarithmic != 0u)
        {
            _1590 = log(fast::max(depth, 9.9999999747524270787835121154785e-07));
        }
        else
        {
            _1590 = depth;
        }
        float x = _1590;
        uint slice = uint(fast::clamp(floor((x * frame.cluster_slice_scale) - frame.cluster_slice_bias), 0.0, 23.0));
        cell = push_constants.frames->frame.cluster_cells->cells[(((slice * 9u) + tile.y) * 16u) + tile.x];
    }
    for (uint at = 0u; at < cell.y; at++)
    {
        uint index = push_constants.frames->frame.cluster_lights->indices[cell.x + at];
        PointLight_1 _1669;
        _1669.position_range = push_constants.frames->frame.lights->lights[index].position_range;
        _1669.radiance = push_constants.frames->frame.lights->lights[index].radiance;
        PointLight_1 light = _1669;
        float3 to_light = light.position_range.xyz - in.in_world;
        float distance_squared = fast::max(dot(to_light, to_light), 9.9999997473787516355514526367188e-05);
        float reach = distance_squared / (light.position_range.w * light.position_range.w);
        float window = fast::clamp(1.0 - (reach * reach), 0.0, 1.0);
        float3 radiance = light.radiance.xyz * ((window * window) / distance_squared);
        float3 param_28 = n;
        float3 param_29 = v;
        float3 param_30 = to_light * rsqrt(distance_squared);
        float3 param_31 = radiance;
        float3 param_32 = base.xyz;
        float param_33 = metallic;
        float param_34 = a;
        color += shade(param_28, param_29, param_30, param_31, param_32, param_33, param_34);
    }
    color += emissive;
    out.frag_color = float4(color, alpha);
    return out;
}

