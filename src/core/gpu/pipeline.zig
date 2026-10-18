const utils = @import("utils");
const fmt = @import("format.zig");
const Format = fmt.Format;
const PipelineLayout = @import("pipeline_layout.zig");

pub const Handle = utils.DistinctInt(.pipeline, u32);

pub const GraphicsDesc = struct {
    layout: PipelineLayout.Handle,
    vertex_shader: ShaderCode,
    fragment_shader: ShaderCode,
    vertex_layout: VertexLayout,
    color_formats: []const Format.Color,
    /// Must match the depth attachment of every pass this pipeline is used in; `null` means the
    /// pipeline renders without one.
    depth_format: ?Format.Depth = null,
    /// Depth test/write behaviour. `null` disables both, even when `depth_format` is set — that is
    /// how you attach a depth buffer a pipeline writes but does not test against, or vice versa.
    depth_state: ?DepthState = null,
    /// Colour blending, applied to every colour attachment. `null` writes fragments through
    /// unblended, which is the right default for opaque geometry.
    blend: ?BlendState = null,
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
/// The `constant_color`/`constant_alpha` factors Vulkan offers are deliberately absent: the blend
/// constants they read are fixed at zero and there is no way to set them, so naming them would imply
/// support that does not exist. They belong with whatever makes those constants settable.
pub const BlendState = struct {
    src_color: BlendFactor = .src_alpha,
    dst_color: BlendFactor = .one_minus_src_alpha,
    color_op: BlendOp = .add,
    src_alpha: BlendFactor = .one,
    dst_alpha: BlendFactor = .one_minus_src_alpha,
    alpha_op: BlendOp = .add,

    /// Standard non-premultiplied alpha blending — what a sprite renderer wants.
    pub const alpha: BlendState = .{};

    /// For textures whose colour is already multiplied by their alpha.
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

pub const ShaderCode = struct {
    code: []const u32,
    entry_point: [:0]const u8 = "main",
};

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
