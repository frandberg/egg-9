// cgltf and MikkTSpace behind a narrow C interface, for `Gltf.zig` to declare by hand — the pattern the
// font's shim follows (font/truetype_shim.c): no translate-c, and no struct of cgltf's crossing into
// Zig. A model is cgltf's `cgltf_data`, kept on this side; Zig asks for plain values and the structs
// declared here, which `Gltf.zig` declares again as `extern struct`s.

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define CGLTF_IMPLEMENTATION
#include "cgltf.h"
#include "mikktspace.h"

// Reads a file the model names, `path` its name decoded, relative to the model. 0 with the file's bytes,
// which stay the caller's and need last only the call; 1 when it cannot be read; 2 when out of memory.
typedef int (*egg9_gltf_read_fn)(void *context, const char *path, const uint8_t **data, size_t *size);

typedef struct egg9_gltf_reader {
    egg9_gltf_read_fn read;
    void *context;
} egg9_gltf_reader;

// The bytes cgltf keeps — the model and each file it reads — are copied into memory of its own: it
// reads a buffer's values in place, as aligned as `malloc` makes them, and frees them with the model.
static void *egg9_copy(const void *bytes, size_t size) {
    void *copy = malloc(size > 0 ? size : 1);
    if (copy != NULL && size > 0) memcpy(copy, bytes, size);
    return copy;
}

static cgltf_result egg9_read_file(const struct cgltf_memory_options *memory, const struct cgltf_file_options *file,
                                   const char *path, cgltf_size *size, void **data) {
    (void)memory;
    const egg9_gltf_reader *reader = file->user_data;
    if (reader == NULL) return cgltf_result_file_not_found;
    const uint8_t *bytes = NULL;
    size_t length = 0;
    switch (reader->read(reader->context, path, &bytes, &length)) {
    case 0: break;
    case 2: return cgltf_result_out_of_memory;
    default: return cgltf_result_file_not_found;
    }
    // A buffer shorter than the model says would be read past its end.
    if (*size > length) return cgltf_result_data_too_short;
    void *copy = egg9_copy(bytes, length);
    if (copy == NULL) return cgltf_result_out_of_memory;
    *size = length;
    *data = copy;
    return cgltf_result_success;
}

static void egg9_release_file(const struct cgltf_memory_options *memory, const struct cgltf_file_options *file,
                              void *data, cgltf_size size) {
    (void)memory;
    (void)file;
    (void)size;
    free(data);
}

// Whether every accessor's values sit where glTF requires: its offset into its buffer, and its view's
// stride, a multiple of its component's size — sparse indices and values too. cgltf reads a value in
// place as its type, before `cgltf_validate` and in it, so a misaligned one is undefined behaviour.
static int egg9_is_aligned(size_t offset, size_t size) {
    return size == 0 || offset % size == 0;
}

static int egg9_accessors_aligned(const cgltf_data *model) {
    for (size_t i = 0; i < model->accessors_count; ++i) {
        const cgltf_accessor *accessor = &model->accessors[i];
        const size_t size = cgltf_component_size(accessor->component_type);
        if (accessor->buffer_view != NULL) {
            if (!egg9_is_aligned(accessor->buffer_view->offset + accessor->offset, size)) return 0;
            if (!egg9_is_aligned(accessor->buffer_view->stride, size)) return 0;
        }
        if (accessor->is_sparse) {
            const cgltf_accessor_sparse *sparse = &accessor->sparse;
            const size_t index_size = cgltf_component_size(sparse->indices_component_type);
            if (sparse->indices_buffer_view != NULL &&
                !egg9_is_aligned(sparse->indices_buffer_view->offset + sparse->indices_byte_offset, index_size)) return 0;
            if (sparse->values_buffer_view != NULL &&
                !egg9_is_aligned(sparse->values_buffer_view->offset + sparse->values_byte_offset, size)) return 0;
        }
    }
    return 1;
}

// Parses a `.gltf` or `.glb` file and loads its buffers, those beside it through `read`, and checks it.
// The bytes are copied, so need last only the call. 0 with the model in `out`; 1 when `data` is no glTF;
// 2 when out of memory; 3 when the model is invalid; 4 when a file it names cannot be read.
int egg9_gltf_open(const uint8_t *data, size_t size, egg9_gltf_read_fn read, void *context, cgltf_data **out) {
    egg9_gltf_reader reader = {read, context};
    cgltf_options options;
    memset(&options, 0, sizeof(options));
    options.file.read = egg9_read_file;
    options.file.release = egg9_release_file;
    options.file.user_data = &reader;

    void *copy = egg9_copy(data, size);
    if (copy == NULL) return 2;
    cgltf_data *model = NULL;
    cgltf_result result = cgltf_parse(&options, copy, size, &model);
    if (result != cgltf_result_success) {
        free(copy);
        return result == cgltf_result_out_of_memory ? 2 : 1;
    }
    // Freed with the model, as a file cgltf read itself is.
    model->file_data = copy;
    model->file_size = size;
    // An empty path: a buffer's path is its own name, which `read` resolves.
    result = cgltf_load_buffers(&options, model, "");
    if (result == cgltf_result_success && !egg9_accessors_aligned(model)) result = cgltf_result_invalid_gltf;
    if (result == cgltf_result_success) result = cgltf_validate(model);
    if (result != cgltf_result_success) {
        cgltf_free(model);
        switch (result) {
        case cgltf_result_out_of_memory: return 2;
        case cgltf_result_file_not_found:
        case cgltf_result_io_error: return 4;
        default: return 3;
        }
    }
    // Nothing reads through the options after this.
    model->file.user_data = NULL;
    *out = model;
    return 0;
}

void egg9_gltf_close(cgltf_data *model) {
    cgltf_free(model);
}

size_t egg9_gltf_required_extension_count(const cgltf_data *model) {
    return model->extensions_required_count;
}

// The scene the model shows: its default, else its first. -1 when it has none.
long egg9_gltf_scene(const cgltf_data *model) {
    if (model->scene != NULL) return (long)cgltf_scene_index(model, model->scene);
    return model->scenes_count > 0 ? 0 : -1;
}

size_t egg9_gltf_scene_node_count(const cgltf_data *model, size_t scene) {
    return model->scenes[scene].nodes_count;
}

size_t egg9_gltf_scene_node(const cgltf_data *model, size_t scene, size_t index) {
    return cgltf_node_index(model, model->scenes[scene].nodes[index]);
}

size_t egg9_gltf_node_child_count(const cgltf_data *model, size_t node) {
    return model->nodes[node].children_count;
}

size_t egg9_gltf_node_child(const cgltf_data *model, size_t node, size_t index) {
    return cgltf_node_index(model, model->nodes[node].children[index]);
}

// The node's mesh, -1 for none.
long egg9_gltf_node_mesh(const cgltf_data *model, size_t node) {
    const cgltf_mesh *mesh = model->nodes[node].mesh;
    return mesh == NULL ? -1 : (long)cgltf_mesh_index(model, mesh);
}

// The node's placement in the scene, its parents' applied: a column-major 4x4 matrix.
void egg9_gltf_node_world(const cgltf_data *model, size_t node, float *out) {
    cgltf_node_transform_world(&model->nodes[node], out);
}

size_t egg9_gltf_primitive_count(const cgltf_data *model, size_t mesh) {
    return model->meshes[mesh].primitives_count;
}

typedef struct egg9_gltf_primitive {
    // 1 when its mode is triangles.
    int triangles;
    // Its material, -1 for none.
    long material;
    size_t vertex_count;
    // 0 with `indexed` 0: its vertices are its triangles' corners, in order.
    int indexed;
    size_t index_count;
    int has_normals;
    int has_tangents;
    int has_texcoords;
} egg9_gltf_primitive;

void egg9_gltf_primitive_info(const cgltf_data *model, size_t mesh, size_t index, egg9_gltf_primitive *out) {
    const cgltf_primitive *primitive = &model->meshes[mesh].primitives[index];
    const cgltf_accessor *position = cgltf_find_accessor(primitive, cgltf_attribute_type_position, 0);
    out->triangles = primitive->type == cgltf_primitive_type_triangles;
    out->material = primitive->material == NULL ? -1 : (long)cgltf_material_index(model, primitive->material);
    out->vertex_count = position == NULL ? 0 : position->count;
    out->indexed = primitive->indices != NULL;
    out->index_count = primitive->indices == NULL ? 0 : primitive->indices->count;
    out->has_normals = cgltf_find_accessor(primitive, cgltf_attribute_type_normal, 0) != NULL;
    out->has_tangents = cgltf_find_accessor(primitive, cgltf_attribute_type_tangent, 0) != NULL;
    out->has_texcoords = cgltf_find_accessor(primitive, cgltf_attribute_type_texcoord, 0) != NULL;
}

// Which attribute `egg9_gltf_read_attribute` reads, and the floats a vertex has of it.
enum { egg9_position = 0, egg9_normal = 1, egg9_tangent = 2, egg9_texcoord = 3 };

// The attribute's values, `count` floats — its vertex count times its floats per vertex. 0 when read; 1
// when the primitive has none of that shape and count.
int egg9_gltf_read_attribute(const cgltf_data *model, size_t mesh, size_t index, int attribute, float *out, size_t count) {
    static const cgltf_attribute_type types[] = {cgltf_attribute_type_position, cgltf_attribute_type_normal,
                                                 cgltf_attribute_type_tangent, cgltf_attribute_type_texcoord};
    static const size_t widths[] = {3, 3, 4, 2};
    const cgltf_primitive *primitive = &model->meshes[mesh].primitives[index];
    const cgltf_accessor *accessor = cgltf_find_accessor(primitive, types[attribute], 0);
    if (accessor == NULL || cgltf_num_components(accessor->type) != widths[attribute]) return 1;
    if (accessor->count * widths[attribute] != count) return 1;
    return cgltf_accessor_unpack_floats(accessor, out, count) == count ? 0 : 1;
}

// The primitive's indices, `count` of them. 0 when read; 1 when they cannot be.
int egg9_gltf_read_indices(const cgltf_data *model, size_t mesh, size_t index, uint32_t *out, size_t count) {
    const cgltf_accessor *accessor = model->meshes[mesh].primitives[index].indices;
    if (accessor == NULL || accessor->count != count) return 1;
    return cgltf_accessor_unpack_indices(accessor, out, sizeof(uint32_t), count) == count ? 0 : 1;
}

size_t egg9_gltf_material_count(const cgltf_data *model) {
    return model->materials_count;
}

typedef struct egg9_gltf_texture_ref {
    // The texture, -1 for none.
    long texture;
    // Which set of texture coordinates it reads.
    int texcoord;
    // A normal texture's scale, an occlusion texture's strength.
    float scale;
} egg9_gltf_texture_ref;

typedef struct egg9_gltf_material {
    float base_color[4];
    float metallic;
    float roughness;
    // Times the emissive strength, where the material has one.
    float emissive[3];
    // 0 opaque, 1 mask, 2 blend.
    int alpha_mode;
    float alpha_cutoff;
    int double_sided;
    egg9_gltf_texture_ref base_color_texture;
    egg9_gltf_texture_ref metallic_roughness_texture;
    egg9_gltf_texture_ref normal_texture;
    egg9_gltf_texture_ref occlusion_texture;
    egg9_gltf_texture_ref emissive_texture;
} egg9_gltf_material;

static egg9_gltf_texture_ref egg9_texture_ref(const cgltf_data *model, const cgltf_texture_view *view) {
    egg9_gltf_texture_ref ref;
    ref.texture = view->texture == NULL ? -1 : (long)cgltf_texture_index(model, view->texture);
    ref.texcoord = view->texcoord;
    ref.scale = view->scale;
    return ref;
}

void egg9_gltf_material_info(const cgltf_data *model, size_t index, egg9_gltf_material *out) {
    const cgltf_material *material = &model->materials[index];
    const cgltf_pbr_metallic_roughness *pbr = &material->pbr_metallic_roughness;
    float strength = material->has_emissive_strength ? material->emissive_strength.emissive_strength : 1.0f;
    memcpy(out->base_color, pbr->base_color_factor, sizeof(out->base_color));
    out->metallic = pbr->metallic_factor;
    out->roughness = pbr->roughness_factor;
    for (int i = 0; i < 3; ++i) out->emissive[i] = material->emissive_factor[i] * strength;
    out->alpha_mode = material->alpha_mode == cgltf_alpha_mode_mask ? 1 : material->alpha_mode == cgltf_alpha_mode_blend ? 2 : 0;
    out->alpha_cutoff = material->alpha_cutoff;
    out->double_sided = material->double_sided;
    out->base_color_texture = egg9_texture_ref(model, &pbr->base_color_texture);
    out->metallic_roughness_texture = egg9_texture_ref(model, &pbr->metallic_roughness_texture);
    out->normal_texture = egg9_texture_ref(model, &material->normal_texture);
    out->occlusion_texture = egg9_texture_ref(model, &material->occlusion_texture);
    out->emissive_texture = egg9_texture_ref(model, &material->emissive_texture);
}

typedef struct egg9_gltf_texture {
    // The image, -1 for none.
    long image;
    // glTF's sampler values, 0 for a filter left undefined.
    int mag_filter;
    int min_filter;
    int wrap_s;
    int wrap_t;
} egg9_gltf_texture;

void egg9_gltf_texture_info(const cgltf_data *model, size_t index, egg9_gltf_texture *out) {
    const cgltf_texture *texture = &model->textures[index];
    const cgltf_sampler *sampler = texture->sampler;
    out->image = texture->image == NULL ? -1 : (long)cgltf_image_index(model, texture->image);
    out->mag_filter = sampler == NULL ? 0 : (int)sampler->mag_filter;
    out->min_filter = sampler == NULL ? 0 : (int)sampler->min_filter;
    out->wrap_s = sampler == NULL ? (int)cgltf_wrap_mode_repeat : (int)sampler->wrap_s;
    out->wrap_t = sampler == NULL ? (int)cgltf_wrap_mode_repeat : (int)sampler->wrap_t;
}

// An image's bytes when they are in the model's buffers, else its URI as the file holds it. 0 with one
// of the two; 1 with neither.
int egg9_gltf_image(const cgltf_data *model, size_t index, const uint8_t **bytes, size_t *size, const char **uri) {
    const cgltf_image *image = &model->images[index];
    *bytes = NULL;
    *size = 0;
    *uri = NULL;
    if (image->buffer_view != NULL) {
        const uint8_t *data = cgltf_buffer_view_data(image->buffer_view);
        if (data == NULL) return 1;
        *bytes = data;
        *size = image->buffer_view->size;
        return 0;
    }
    if (image->uri == NULL) return 1;
    *uri = image->uri;
    return 0;
}

// MikkTSpace over a mesh of separate triangles: corner `i` of `count` reads its position, normal and
// texture coordinates at `i` and writes its tangent and sign at `tangents[i * 4]`.
typedef struct egg9_corners {
    const float *positions;
    const float *normals;
    const float *texcoords;
    float *tangents;
    size_t count;
} egg9_corners;

static int egg9_mikk_faces(const SMikkTSpaceContext *context) {
    return (int)(((const egg9_corners *)context->m_pUserData)->count / 3);
}

static int egg9_mikk_face_corners(const SMikkTSpaceContext *context, const int face) {
    (void)context;
    (void)face;
    return 3;
}

static void egg9_mikk_position(const SMikkTSpaceContext *context, float out[], const int face, const int corner) {
    memcpy(out, ((const egg9_corners *)context->m_pUserData)->positions + (face * 3 + corner) * 3, 3 * sizeof(float));
}

static void egg9_mikk_normal(const SMikkTSpaceContext *context, float out[], const int face, const int corner) {
    memcpy(out, ((const egg9_corners *)context->m_pUserData)->normals + (face * 3 + corner) * 3, 3 * sizeof(float));
}

static void egg9_mikk_texcoord(const SMikkTSpaceContext *context, float out[], const int face, const int corner) {
    memcpy(out, ((const egg9_corners *)context->m_pUserData)->texcoords + (face * 3 + corner) * 2, 2 * sizeof(float));
}

static void egg9_mikk_set(const SMikkTSpaceContext *context, const float tangent[], const float sign, const int face, const int corner) {
    float *out = ((egg9_corners *)context->m_pUserData)->tangents + (face * 3 + corner) * 4;
    memcpy(out, tangent, 3 * sizeof(float));
    out[3] = sign;
}

// 1 when the tangents are written; 0 when out of memory, or when there are more corners than
// MikkTSpace counts.
int egg9_mikk_generate(const float *positions, const float *normals, const float *texcoords, size_t count, float *tangents) {
    if (count / 3 > (size_t)INT32_MAX) return 0;
    egg9_corners corners = {positions, normals, texcoords, tangents, count};
    SMikkTSpaceInterface interface;
    memset(&interface, 0, sizeof(interface));
    interface.m_getNumFaces = egg9_mikk_faces;
    interface.m_getNumVerticesOfFace = egg9_mikk_face_corners;
    interface.m_getPosition = egg9_mikk_position;
    interface.m_getNormal = egg9_mikk_normal;
    interface.m_getTexCoord = egg9_mikk_texcoord;
    interface.m_setTSpaceBasic = egg9_mikk_set;
    SMikkTSpaceContext context = {&interface, &corners};
    return genTangSpaceDefault(&context) ? 1 : 0;
}
