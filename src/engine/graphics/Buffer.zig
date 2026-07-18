const utils = @import("utils");
pub const Handle = utils.DistinctInt(.buffer, u32);

pub const Binding = enum {
    vertex,
    index,
};
