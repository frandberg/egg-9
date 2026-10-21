//! The GPU a program asks for: which backend (`GpuApi`), what it needs of it (`GpuConfig`), and the
//! backend's own tuning (`VulkanConfig`).

const std = @import("std");
const builtin = @import("builtin");

pub const GpuApi = enum { vulkan };

/// What an app needs of a GPU, and which backend provides it.
///
/// **Capabilities here, tuning in the backend's own struct — a split.** This was `union(GpuApi) {
/// vulkan: VulkanConfig }` with `enable_rendering` and `enable_presentation` inside the Vulkan struct,
/// beside frames in flight and table sizes, so every app named the backend to say that it draws:
/// `.gpu = .{ .vulkan = .{ .enable_rendering = true, … } }`. The flags mean the same on any backend,
/// so they are fields of this; the backend defaults, and an app names it only to tune it.
pub const GpuConfig = struct {
    /// Record frames: a frame loop, command buffers, render passes.
    rendering: bool = false,
    /// Present frames to windows' surfaces. Needs `rendering`, and a window system.
    presentation: bool = false,
    backend: Backend = .{ .vulkan = .{} },

    pub const Backend = union(GpuApi) {
        vulkan: VulkanConfig,
    };

    pub fn enableRendering(self: GpuConfig) bool {
        return self.rendering;
    }

    pub fn enablePresentation(self: GpuConfig) bool {
        return self.presentation;
    }
};

/// The Vulkan backend's tuning — what only Vulkan has an opinion on. What the app *needs* of a GPU,
/// rendering and presentation, is on `GpuConfig`, the same whatever backend is chosen.
pub const VulkanConfig = struct {
    enable_validation_layers: bool = builtin.mode == .debug or builtin.mode == .safe,
    /// The least severe line the backend logs, its own and the driver's (the validation layer and the
    /// loader, through the debug messenger) alike: every one is under the `vulkan` scope. `.warn` by
    /// default, since below it is a running commentary — the loader's layer callstack, line by line, and
    /// each device and swapchain made and destroyed — that drowned a program's own log. `.info` or
    /// `.debug` to see it again.
    log_level: std.log.Level = .warn,
    /// How many frames the CPU may run ahead before waiting on the GPU. Every per-frame resource
    /// creates exactly this many slots, so this is a real resource multiplier and not a capacity
    /// hint: `n` command pools, `n` images per offscreen target, and `n` whole allocations for every
    /// dynamic buffer (see `vulkan/resources/Buffer.zig`). Depths above 4 are also already
    /// pathological for input latency; `Backend` rejects depths outside 1..8 at compile time.
    ///
    /// **Not a `comptime` field**, deliberately. The value is already comptime-*known* because
    /// `Backend` takes its config at comptime, which is what lets it be an array length.
    /// Marking the field `comptime` would pin it to this default and no app could pick 1, 2 or 4 —
    /// the opposite of the point.
    max_frames_in_flight: u32 = 3,
    /// Elements in the device's global texture table: every texture takes one, every sampled
    /// offscreen target one per frame in flight. About 16 bytes of descriptor each, and unwritten
    /// elements cost nothing at draw time, so this is sized generously rather than tuned. Exhausting
    /// it is `error.TextureTableFull` at creation, never a silent cap. Checked against the device's
    /// update-after-bind limit when the backend starts.
    max_textures: u32 = 16384,
    /// Elements in the global sampler table. A renderer needs a handful (linear and nearest, clamped
    /// and repeating); this leaves room for systems that want their own.
    max_samplers: u32 = 64,
};
