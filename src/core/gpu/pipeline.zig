const utils = @import("utils");
const asset = @import("asset");
const fmt = @import("format.zig");
const Format = fmt.Format;
const PipelineLayout = @import("pipeline_layout.zig");
const Samples = @import("samples.zig").Samples;

pub const Handle = utils.DistinctInt(.pipeline, u32);

pub const GraphicsDesc = struct {
    layout: PipelineLayout.Handle,
    /// What makes the triangles it rasterizes.
    primitives: Primitives,
    /// `null` for a pipeline that writes depth alone — no color formats, a depth format — as a shadow
    /// map is drawn; a pipeline with a color format needs one (`error.FragmentShaderCodeMissing`).
    fragment_shader: ?ShaderCode,
    /// May be empty for a pipeline with a depth format; one with neither draws nothing anywhere
    /// (`error.AttachmentFormatMissing`).
    color_formats: []const Format.Color,
    /// Must match the depth attachment of every pass this pipeline is used in; `null` means the
    /// pipeline renders without one.
    depth_format: ?Format.Depth = null,
    /// Depth test/write behavior. `null` disables both, even when `depth_format` is set — that is
    /// how you attach a depth buffer a pipeline writes but does not test against, or vice versa.
    depth_state: ?DepthState = null,
    /// Color blending, applied to every color attachment. `null` writes fragments through
    /// unblended, which is the right default for opaque geometry.
    blend: ?BlendState = null,
    /// Which faces are not drawn, by `front_face`. `none` draws both, as a quad seen from either side
    /// needs.
    cull_mode: CullMode = .none,
    /// Which winding makes a triangle front-facing: the order its vertices go round on the target, in
    /// the target's pixels, x right and y down.
    front_face: FrontFace = .counter_clockwise,
    /// A depth offset added to every fragment, in the depth attachment's own terms: what keeps a
    /// surface from shadowing itself in a shadow map. `null` adds none.
    depth_bias: ?DepthBias = null,
    /// Samples each pixel rasterizes. Must match the attachments of every pass this pipeline is used in,
    /// as the formats must.
    samples: Samples = .one,
    /// The first color output's alpha taken as the share of a pixel's samples a fragment covers, so an
    /// edge cut by alpha is smoothed as a triangle's edge is. Only meaningful at four `samples`; at one,
    /// whether the one sample is kept is the device's choice.
    alpha_to_coverage: bool = false,
};

/// What makes the triangles a graphics pipeline rasterizes.
pub const Primitives = union(enum) {
    /// Vertices, drawn by `CommandBuffer.draw` and its kin: read from a bound vertex buffer as `layout`
    /// says — or none, an empty layout, for a shader pulling its own by address — each placed by
    /// `shader` (`error.VertexShaderCodeMissing` for one with no code for the backend; a layout with
    /// attributes and no stride is `error.VertexStrideInvalid`).
    vertices: struct {
        shader: ShaderCode,
        layout: VertexLayout,
    },
    /// A mesh shader's own, drawn by `CommandBuffer.drawMeshIndirect`: each threadgroup writes vertices
    /// and the triangles over them, in groups of the size its SPIR-V declares (`local_size`), so a
    /// vertex its triangles share is placed once. `error.MeshShadersUnsupported` where
    /// `Limits.mesh_shaders` is `false`, `error.MeshShaderCodeMissing` for a shader with no code for the
    /// backend, and `error.MeshShaderInvalid` for SPIR-V declaring no group size.
    mesh: ShaderCode,
};

/// A compute pipeline: one shader, dispatched in groups of the size it declares (`local_size`, read from
/// its SPIR-V).
pub const ComputeDesc = struct {
    layout: PipelineLayout.Handle,
    shader: ShaderCode,
};

pub const CullMode = enum {
    none,
    front,
    back,
};

pub const FrontFace = enum {
    counter_clockwise,
    clockwise,
};

/// `constant` times the smallest step the depth format resolves, plus `slope` times the triangle's
/// depth slope across a pixel, added to each fragment's depth.
pub const DepthBias = struct {
    constant: f32 = 0,
    slope: f32 = 0,
};

pub const BlendFactor = enum {
    zero,
    one,

    src_color,
    one_minus_src_color,
    dst_color,
    one_minus_dst_color,

    src_alpha,
    one_minus_src_alpha,
    dst_alpha,
    one_minus_dst_alpha,

    src_alpha_saturate,
};

pub const BlendOp = enum {
    add,
    subtract,
    reverse_subtract,
    min,
    max,
};

/// How a fragment combines with what is already in the attachment.
///
/// There are no `constant_color`/`constant_alpha` factors: blend constants cannot be set, so a factor
/// reading them would read a fixed zero.
pub const BlendState = struct {
    src_color: BlendFactor = .src_alpha,
    dst_color: BlendFactor = .one_minus_src_alpha,
    color_op: BlendOp = .add,
    src_alpha: BlendFactor = .one,
    dst_alpha: BlendFactor = .one_minus_src_alpha,
    alpha_op: BlendOp = .add,

    /// Standard non-premultiplied alpha blending — what a sprite renderer wants.
    pub const alpha: BlendState = .{};

    /// For textures whose color is already multiplied by their alpha.
    pub const premultiplied: BlendState = .{ .src_color = .one };

    /// Additive, for light and particle effects: destination is kept and the source added to it.
    pub const additive: BlendState = .{ .dst_color = .one, .dst_alpha = .one };
};

pub const DepthState = struct {
    test_enable: bool = true,
    write_enable: bool = true,
    compare_op: CompareOp = .less,
};

pub const CompareOp = enum {
    never,
    less,
    equal,
    less_or_equal,
    greater,
    not_equal,
    greater_or_equal,
    always,
};

/// A shader in each form a backend reads, made from one source: SPIR-V, which Vulkan reads, and the
/// Metal Shading Language, which Metal reads. Each backend reads its own and ignores the other, so the
/// code that makes a pipeline names no backend.
pub const ShaderCode = struct {
    spirv: []const u32,
    /// Its entry point is `msl_entry_point`, whatever the SPIR-V's.
    msl: [:0]const u8,
    /// The SPIR-V's entry point.
    entry_point: [:0]const u8 = "main",
};

/// The entry point of every shader's MSL: the converter names it so, since MSL reserves `main`.
pub const msl_entry_point: [:0]const u8 = asset.shader.msl_entry_point;

pub const VertexLayout = struct {
    stride: u32,
    attributes: []const VertexAttribute,
};

pub const VertexAttribute = struct {
    location: u32,
    offset: u32,
    data_type: VertexDataType,
};

pub const VertexDataType = enum {
    float,
    float2,
    float3,
    float4,

    int,
    int2,
    int3,
    int4,

    uint,
    uint2,
    uint3,
    uint4,

    unorm8,
    unorm8x2,
    unorm8x3,
    unorm8x4,
    snorm8,
    snorm8x2,
    snorm8x3,
    snorm8x4,

    unorm16,
    unorm16x2,
    unorm16x3,
    unorm16x4,
    snorm16,
    snorm16x2,
    snorm16x3,
    snorm16x4,
};
