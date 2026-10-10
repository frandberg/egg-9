//! Buffer rules that only a real backend enforces.

const std = @import("std");
const harness = @import("harness.zig");

test "a dynamic buffer rejects a write that does not name a frame" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const buffer = try gpu.createDynamicBuffer(.vertex, 64);
    defer gpu.destroyBuffer(buffer);

    // Through `Context`, which has no frame: writing slot 0 here would race the frame reading it.
    try std.testing.expectError(error.DynamicBufferNeedsFrameScopedWrite, gpu.beginBufferWrite(buffer, 0, 16));
}
