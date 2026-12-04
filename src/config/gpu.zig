//! The GPU a program asks for: which backend (`GpuApi`), what it needs of it (`GpuConfig`), and the
//! backend's own tuning (`VulkanConfig`).

const builtin = @import("builtin");

pub const GpuApi = enum { vulkan };

/// What an app needs of a GPU, and which backend provides it.
///
/// **What every backend means alike here, tuning in the backend's own struct.** `rendering` and
/// `presentation`, the frame depth and the global tables' sizes mean the same on any backend, so an app
/// says what it needs without naming one — `.gpu = .{ .rendering = true }` — and names the backend
/// only to tune it.
pub const GpuConfig = struct {
    /// Record frames: a frame loop, command buffers, render passes.
    rendering: bool = false,
    /// Present frames to windows' surfaces. Needs `rendering`, and a window system.
    presentation: bool = false,
    /// How many frames the CPU may run ahead before waiting on the GPU. Every per-frame resource
    /// creates exactly this many slots, so this is a real resource multiplier and not a capacity
    /// hint: `n` command pools, `n` images per offscreen target, and `n` whole allocations for every
    /// dynamic buffer. Depths above 4 cost input latency; a backend rejects depths outside 1..8 at
    /// compile time.
    ///
    /// Comptime-known, since a backend takes its config at comptime, which is what lets it be an
    /// array length.
    // Not a `comptime` field: that would pin every app to this default.
    max_frames_in_flight: u32 = 3,
    /// Elements in the device's global texture table: every texture takes one, every sampled
    /// offscreen target one per frame in flight. Unwritten elements cost nothing at draw time, so this
    /// is sized generously rather than tuned. Exhausting it is `error.TextureTableFull` at creation,
    /// never a silent cap. Checked against the device's limit when the backend starts.
    max_textures: u32 = 16384,
    /// Elements in the global sampler table. A renderer needs a handful (linear and nearest, clamped
    /// and repeating); this leaves room for systems that want their own.
    max_samplers: u32 = 64,
    backend: Backend = .{ .vulkan = .{} },

    pub const Backend = union(GpuApi) {
        vulkan: VulkanConfig,
    };
};

/// The Vulkan backend's tuning — what only Vulkan has an opinion on. What the app *needs* of a GPU is
/// on `GpuConfig`, the same whatever backend is chosen.
pub const VulkanConfig = struct {
    enable_validation_layers: bool = builtin.mode == .debug or builtin.mode == .safe,
};
