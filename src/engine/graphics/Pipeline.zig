const utils = @import("utils");
const Format = @import("format.zig");
const PipelineLayout = @import("PipelineLayout.zig");
const ShaderDataType = @import("ShaderDataType.zig").Type;

pub const Handle = utils.DistinctInt(.pipeline, u32);

pub const GraphicsDesc = struct {
    layout: PipelineLayout.Handle,
    vertex_shader: ShaderCode,
    fragment_shader: ShaderCode,
    vertex_layout: VertexLayout,
    color_formats: []const Format.Color,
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
    data_type: ShaderDataType,
};
