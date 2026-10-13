//! A real Vulkan device for tests, with no window: `zig build test-gpu` and `zig build test-golden`.
//!
//! The device tests beside this file import it directly. Code outside the module — the golden test —
//! reaches it as `vulkan.testing`, which `root.zig` exports only when `builtin.is_test`, so a normal
//! build cannot see it. One harness rather than a copy per consumer, so the two cannot drift. Each
//! test gets the backend through `device(cfg)` and must destroy what it creates — the device is
//! shared.
//!
//! **Validation errors fail the test without anything here asking.** The debug messenger logs them
//! at `.err` under `std.log.scoped(.vulkan)`, and Zig's test runner fails any test that logs at
//! `.err`. Warnings do not fail. So a test that makes legal calls and finishes has also been checked
//! by the validation layer — provided one loaded, which needs a Khronos loader rather than a bare ICD
//! (`Loader.has_loader`). `device` prints a line when it did not.

const std = @import("std");
const config = @import("config");
const Backend = @import("../backend.zig").Backend;
const Loader = @import("../device/Loader.zig");
const Queue = @import("../device/Queue.zig");

/// The headless backend for `cfg`, created on first use and kept for the rest of the process.
///
/// One per config rather than one per test: creation costs a few hundred milliseconds, and the test
/// runner is one sequential process. Generic because `max_frames_in_flight` changes the `Backend`
/// *type*, and the frame-slot tests need several depths.
///
/// Never torn down. It is allocated from `page_allocator` rather than `std.testing.allocator`, because
/// the latter checks for leaks at the end of every test and this outlives them all.
///
/// Returns `error.SkipZigTest`, after printing why, when no Vulkan library can be opened. A skip is
/// reported by the runner as a skip, never as a pass.
pub fn device(comptime cfg: config.GpuConfig) !*Backend(cfg) {
    const Holder = Shared(cfg);
    if (Holder.failed) return error.SkipZigTest;
    if (Holder.state) |state| return &state.backend;

    const allocator = std.heap.page_allocator;
    const state = try allocator.create(Holder.State);
    errdefer allocator.destroy(state);

    state.environ = try std.testing.environ.createMap(allocator);

    state.loader = Loader.init(.{ .portable = false, .dist = false }, allocator, state.environ.get("VULKAN_SDK")) catch |err| {
        Holder.failed = true;
        std.debug.print(
            "\nSKIPPING device tests: could not open a Vulkan library ({t}). On macOS, set VULKAN_SDK to an SDK carrying lib/libvulkan.1.dylib.\n",
            .{err},
        );
        return error.SkipZigTest;
    };
    if (!state.loader.has_loader) {
        std.debug.print("\nNOTE: no Khronos loader, so no validation layer — device tests will not catch validation errors.\n", .{});
    }

    state.backend = try Backend(cfg).init(allocator, state.loader, null, try Queue.readTransferQueuePreference(&state.environ));
    Holder.state = state;
    return &state.backend;
}

fn Shared(comptime cfg: config.GpuConfig) type {
    return struct {
        // Heap-allocated so the backend never moves: `gpuContext()` hands out a pointer to it.
        const State = struct {
            environ: std.process.Environ.Map,
            loader: Loader,
            backend: Backend(cfg),
        };
        var state: ?*State = null;
        var failed = false;
    };
}

/// The configs the tests use, named once so two tests asking for depth 3 share one device.
pub fn headless(comptime frames: u32) config.GpuConfig {
    return .{
        .rendering = true,
        .presentation = false,
        .backend = .{ .vulkan = .{ .max_frames_in_flight = frames } },
    };
}

/// Drop a frame a failing test left open, so the next test on the shared device does not fail with
/// `error.FrameAlreadyActive` and bury the real failure under a cascade. `errdefer` it right after
/// `beginRendering`; after a successful `submit` there is no open frame and it does nothing.
pub fn abandonFrame(backend: anytype) void {
    backend.render_ctx.cancelFrame();
}
