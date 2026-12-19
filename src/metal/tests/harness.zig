//! A real Metal device for tests, with no window: `zig build test-gpu` and `zig build test-golden`.
//!
//! The device tests beside this file import it directly; code outside the module reaches it as
//! `metal.testing`, which `root.zig` exports only when `builtin.is_test`. Each test gets the backend
//! through `device(cfg)` and must destroy what it creates — the device is shared.

const std = @import("std");
const config = @import("config");
const Backend = @import("../backend.zig").Backend;

/// The headless backend for `cfg`, created on first use and kept for the rest of the process: one per
/// config, since `max_frames_in_flight` changes the `Backend` type, allocated from `page_allocator`
/// because it outlives every test's leak check, and never torn down.
///
/// Returns `error.SkipZigTest`, after printing why, on a machine whose Metal the backend cannot drive.
/// A skip is reported by the runner as a skip, never as a pass.
pub fn device(comptime cfg: config.GpuConfig) !*Backend(cfg) {
    const Holder = Shared(cfg);
    if (Holder.failed) return error.SkipZigTest;
    if (Holder.backend) |backend| return backend;

    const allocator = std.heap.page_allocator;
    const backend = try allocator.create(Backend(cfg));
    errdefer allocator.destroy(backend);
    backend.* = Backend(cfg).init(allocator) catch |err| switch (err) {
        error.MetalDeviceMissing, error.MetalDeviceUnsupported, error.OperatingSystemUnsupported => {
            Holder.failed = true;
            std.debug.print("\nSKIPPING Metal device tests: {t}.\n", .{err});
            return error.SkipZigTest;
        },
        else => |e| return e,
    };
    Holder.backend = backend;
    return backend;
}

fn Shared(comptime cfg: config.GpuConfig) type {
    return struct {
        // Heap-allocated so the backend never moves: what it hands out points into it.
        var backend: ?*Backend(cfg) = null;
        var failed = false;
    };
}

/// The configs the tests use, named once so two tests asking for depth 3 share one device.
pub fn headless(comptime frames: u32) config.GpuConfig {
    return .{
        .rendering = true,
        .presentation = false,
        .max_frames_in_flight = frames,
    };
}

/// A device that presents as well, for the tests of a surface: a layer made in the test, never shown in
/// a window, its drawables asked of it directly.
pub fn presenting(comptime frames: u32) config.GpuConfig {
    return .{
        .rendering = true,
        .presentation = true,
        .max_frames_in_flight = frames,
    };
}

/// Drop a frame a failing test left open, so the next test on the shared device does not fail with
/// `error.FrameAlreadyActive` and bury the real failure under a cascade. `errdefer` it right after
/// `beginRendering`; after a successful `submit` there is no open frame and it does nothing.
pub fn abandonFrame(backend: anytype) void {
    backend.cancelFrame();
}
