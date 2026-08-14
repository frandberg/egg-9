const math = @import("math");
const utils = @import("utils");
const fmt = @import("format.zig");
const Format = fmt.Format;
const Write = @import("Write.zig");

pub const Handle = utils.DistinctInt(.texture, u32);

pub const WriteHandle = Write.Handle;

pub const Desc = struct {
    size: math.Size2Du,
    format: Format.Color,
};

pub const UploadDesc = struct {
    size: math.Size2Du,
    bytes_per_row: ?usize = null,
};

pub const WriteDesc = struct {
    handle: WriteHandle,
    bytes: []u8,
    bytes_per_row: usize,
};
