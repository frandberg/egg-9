const math = @import("math");

pub const Event = union(enum) {
    window_quit: void,
};
