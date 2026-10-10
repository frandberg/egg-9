//! Buffer rules that only a real backend enforces.

const std = @import("std");
const gpu = @import("harness.zig");

test "a dynamic buffer rejects a write that does not name a frame" {
    const backend = try gpu.device(gpu.headless(3));
    const graphics = backend.graphicsContext();

    const buffer = try graphics.createDynamicBuffer(.vertex, 64);
    defer graphics.destroyBuffer(buffer);

    // Through `Context`, which has no frame: writing slot 0 here would race the frame reading it.
    try std.testing.expectError(error.DynamicBufferNeedsFrameScopedWrite, graphics.beginBufferWrite(buffer, 0, 16));
}
