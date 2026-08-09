const utils = @import("utils");
pub const Handle = utils.DistinctInt(.buffer, u32);

pub const Binding = enum(u8) {
    vertex,
    index,
    uniform,
    storage,
};
