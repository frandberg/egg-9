const std = @import("std");
const config = @import("config");
const interface = @import("interface.zig");

pub const reflect = @import("reflect.zig");

pub const Application = interface.Application;
pub const Config = config.Config;
pub const GpuApi = config.GpuApi;
pub const WindowSystemApi = config.WindowSystemApi;
pub const RuntimeContext = interface.RuntimeContext;
pub const RuntimeControls = interface.RuntimeControls;

pub const Desc = struct {
    application: type,
    config: Config,
    /// How long one `onUpdate` step is. The app's choice — a game's physics is tuned to its step —
    /// which the runtime used to fix at 60 Hz with no way to say otherwise. Built from nanoseconds:
    /// `fromSeconds(1 / 60)` is `0`, both operands being comptime integers (root `CLAUDE.md`).
    fixed_time_step: std.Io.Duration = .fromNanoseconds(@divTrunc(std.time.ns_per_s, 60)),
};
