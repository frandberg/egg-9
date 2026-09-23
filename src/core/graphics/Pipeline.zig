const utils = @import("utils");
const fmt = @import("format.zig");
const Format = fmt.Format;
const PipelineLayout = @import("PipelineLayout.zig");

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
