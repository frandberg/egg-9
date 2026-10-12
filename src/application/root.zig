//! The contract between the runtime and the program it runs: what an application is (`Desc`, the
//! `on*` methods `reflect` adapts), and what the runtime hands it (`RuntimeContext`, `Presentation`).
//!
//! Its own module, between `core` and the two sides of the contract — the runtime, and the programs
//! (`shell`, the editor). It used to be `core.application`, but `core` is the vocabulary engine code
//! and games program against, and neither ever names this. See `CLAUDE.md` beside this file.

const std = @import("std");
const config = @import("config");
const interface = @import("interface.zig");

pub const reflect = @import("reflect.zig");

pub const Application = interface.Application;
/// What the app declares of its platform: a window system, a GPU and what it needs of one.
pub const Config = config.Config;
pub const RuntimeContext = interface.RuntimeContext;
pub const RuntimeControls = interface.RuntimeControls;
/// Surfaces for an app's windows. See `Presentation.zig`.
pub const Presentation = @import("Presentation.zig");

pub const Desc = struct {
    application: type,
    config: Config,
    /// How long one `onUpdate` step is. The app's choice — a game's physics is tuned to its step —
    /// which the runtime used to fix at 60 Hz with no way to say otherwise. Built from nanoseconds:
    /// `fromSeconds(1 / 60)` is `0`, both operands being comptime integers (root `CLAUDE.md`).
    fixed_time_step: std.Io.Duration = .fromNanoseconds(@divTrunc(std.time.ns_per_s, 60)),
};

test {
    // Zig collects tests only from files the root pulls in for analysis; a `pub const` alone is not
    // enough (root `CLAUDE.md`).
    _ = @import("reflect.zig");
}
