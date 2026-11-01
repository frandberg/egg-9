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

test "a write of nothing, or past the buffer's end, is refused" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const buffer = try gpu.createStaticBuffer(.vertex, 64);
    defer gpu.destroyBuffer(buffer);

    try std.testing.expectError(error.EmptyUpload, gpu.beginBufferWrite(buffer, 0, 0));
    try std.testing.expectError(error.UploadOutOfBounds, gpu.beginBufferWrite(buffer, 48, 32));
    try std.testing.expectError(error.UploadOutOfBounds, gpu.beginBufferWrite(buffer, 65, 1));
}

test "a frame writes only a buffer it can map, and ends only a write it began" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const static = try gpu.createStaticBuffer(.vertex, 64);
    defer gpu.destroyBuffer(static);

    // A staged write, begun outside the frame: the frame's own writes are mapped ones.
    const staged = try gpu.beginBufferWrite(static, 0, 16);
    defer gpu.cancelBufferWrite(staged);

    const frame = try backend.beginRendering();
    defer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    // A static buffer is device-local: there is no mapping for the frame to write into.
    try std.testing.expectError(error.BufferNotHostVisible, cmd.beginBufferWrite(static, 0, 16));
    try std.testing.expectError(error.InvalidWriteKind, cmd.endBufferWrite(staged));
}
