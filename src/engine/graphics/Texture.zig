const math = @import("math");
const utils = @import("utils");
const Format = @import("format.zig");

pub const Handle = utils.DistinctInt(.texture, u32);

pub const Desc = struct {
    size: math.Size2Du,
    format: Format.Color,
};

pub const UploadDesc = struct {
    size: math.Size2Du,
    bytes_per_row: ?usize = null,
};
