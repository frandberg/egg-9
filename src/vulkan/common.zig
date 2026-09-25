const std = @import("std");

/// How many swapchain images the engine can hold. Independent of frame pacing: the real count is
/// chosen by the driver from the surface's capabilities, so unlike `max_frames_in_flight` this one
/// genuinely is a ceiling with live-count bookkeeping behind it.
pub const max_swapchain_images = 8;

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
