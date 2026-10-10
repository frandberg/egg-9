const utils = @import("utils");
const Write = @import("Write.zig");

pub const Handle = utils.DistinctInt(.buffer, u32);

pub const WriteHandle = Write.Handle;

pub const WriteDesc = struct {
    handle: WriteHandle,
    bytes: []u8,
};

pub const Binding = enum(u8) {
    vertex,
    index,
    uniform,
    storage,
};
