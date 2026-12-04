//! GLFW in the runtime: its backend, and the program run on a loop of its own, since GLFW's events are
//! polled.

const glfw = @import("glfw_api");
const loop = @import("../loop.zig");

pub const Backend = glfw.Backend;
pub const run = loop.run;
