const math = @import("math");
const utils = @import("utils");

pub const Handle = utils.DistinctInt(.window, u32);

pub const Spec = struct {
    size: math.Size2Du,
    title: [:0]const u8,
};
