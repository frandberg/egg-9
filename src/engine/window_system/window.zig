const std = @import("std");
const math = @import("math");
const utils = @import("utils");

pub const Handle = utils.DistinctHandle(.window, u32);

pub const CreateError = error{api_error}!std.mem.Allocator.Error;

pub const Spec = struct {
    size: math.Size2Du,
    title: [:0]const u8,
};
