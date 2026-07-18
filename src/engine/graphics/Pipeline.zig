const utils = @import("utils");

const Format = @import("format.zig").Format;

pub const Handle = utils.DistinctInt(.graphics_pipeline, u32);

pub const Desc = struct {
    vertex_shader: []const u32,
    fragment_shader: []const u32,
    color_format: Format,
};
