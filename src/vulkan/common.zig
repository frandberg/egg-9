const std = @import("std");

/// How many frame slots the engine can support. This is array *capacity*, not policy — only
/// `max_frames_in_flight` of each per-frame array is ever created, so an unused slot costs one
/// struct and nothing on the GPU.
///
/// Every per-frame resource therefore reserves this many slots whether or not they are used:
///
///     waste = resource_count × (max_supported_frames_in_flight − slot_count) × slot_struct_size
///
/// That stays negligible only because per-frame resources are **pool-like** — few instances, and a
/// slot is handle-sized. A `PerFrameCommandPool` wastes ~200 B at a depth of 3 and you need one per
/// recording *thread*, not one per draw; a `TransientSetPool` wastes ~160 B and there is one per
/// renderer subsystem. Tens of instances, so ~10 KB in a threaded game.
///
/// Two things break that bound, and both are design decisions rather than edits here:
///   - a per-frame resource that is per-*object* (a per-frame uniform buffer per entity would be
///     thousands of instances instead of tens), or
///   - a per-slot struct that stops being handle-sized (a capacity blob, a descriptor array,
///     anything that grows with content).
///
/// Per-frame render targets are fine on both counts: a slot is a 32-byte `Image` struct, and only
/// `slot_count` images are actually created.
///
/// **Dynamic buffers are the exception**, and deliberately so. `Buffer.Slots` creates one whole
/// allocation per slot, so their GPU memory multiplies by `slot_count` — `BatchRenderer`'s vertex
/// buffer is 160 KB per slot, 480 KB at the default depth of 3. That is the cost of not having
/// frame N overwrite bytes frames N-1 and N-2 are still reading, and there is no cheaper fix: the
/// CPU writes them directly through a persistent mapping, so there is no copy to order against.
/// It does mean dynamic buffers are the one per-frame resource whose count *and* size both matter
/// — sizing one for the worst-case batch pays that price three times over.
///
/// Raising this ceiling scales the waste directly, so it is a deliberate cap — and depths above 4
/// are already pathological for input latency.
pub const max_supported_frames_in_flight = 8;

/// How many swapchain images the engine can hold. Independent of frame pacing: the real count is
/// chosen by the driver from the surface's capabilities.
pub const max_swapchain_images = 8;

pub const default_max_frames_in_flight = 3;

pub const env_max_frames_in_flight = "EGG9_MAX_FRAMES_IN_FLIGHT";

/// Read the configured frame pacing depth, falling back to `default_max_frames_in_flight`.
///
/// An environment variable rather than a graphics-config field because the point is sweeping values
/// from a script, and the graphics config is comptime — a field there would still mean a rebuild per
/// value. The result is stored in `core.Handles` immediately, so this is a config source, not global
/// state. Read from the same `Environ.Map` the runtime already threads through for `VULKAN_SDK`.
pub fn readMaxFramesInFlight(environ: *std.process.Environ.Map) !u32 {
    const raw = environ.get(env_max_frames_in_flight) orelse return default_max_frames_in_flight;

    const value = std.fmt.parseInt(u32, std.mem.trim(u8, raw, " \t"), 10) catch {
        return error.InvalidMaxFramesInFlight;
    };
    if (value < 1 or value > max_supported_frames_in_flight) return error.InvalidMaxFramesInFlight;

    return value;
}

pub const TransferQueuePreference = enum { dedicated, graphics };

pub const env_transfer_queue = "EGG9_TRANSFER_QUEUE";

/// Which queue family uploads are submitted on.
///
/// `dedicated` (the default) prefers a family that transfers but does not render — separate DMA
/// hardware, so copies overlap rendering instead of making the graphics queue stop and wait.
/// Capability is not what this decides: every graphics and compute family supports transfer too.
///
/// `graphics` forces uploads onto the graphics family. That is what happens anyway where no
/// dedicated family exists, so forcing it *on hardware that has one* is how the shared-family path
/// gets exercised somewhere other than a machine with no choice.
pub fn readTransferQueuePreference(environ: *std.process.Environ.Map) !TransferQueuePreference {
    const raw = environ.get(env_transfer_queue) orelse return .dedicated;
    const trimmed = std.mem.trim(u8, raw, " \t");

    return std.meta.stringToEnum(TransferQueuePreference, trimmed) orelse
        error.InvalidTransferQueuePreference;
}
