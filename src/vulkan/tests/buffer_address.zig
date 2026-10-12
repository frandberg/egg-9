//! Buffer device addresses: which buffers have one, and which address a frame is handed.
//!
//! That the GPU actually *reads* through one is the golden test's job — `BatchRenderer` pulls every
//! quad through an address, so a wrong one is a wrong picture there. Its depth-3 case draws a decoy
//! in earlier slots, which is what catches a frame handed another slot's address. These pin the
//! bookkeeping under it, which has no picture to be wrong in.

const std = @import("std");
const harness = @import("harness.zig");

test "a static storage buffer has one stable address and other bindings have none" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const storage = try gpu.createStaticBuffer(.storage, 256);
    defer gpu.destroyBuffer(storage);
    const address = try gpu.gpuAddress(storage);
    try std.testing.expect(address != 0);
    try std.testing.expectEqual(address, try gpu.gpuAddress(storage));

    const vertex = try gpu.createStaticBuffer(.vertex, 256);
    defer gpu.destroyBuffer(vertex);
    try std.testing.expectError(error.BufferNotAddressable, gpu.gpuAddress(vertex));
}

test "a dynamic storage buffer has no address outside a frame" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const buffer = try gpu.createDynamicBuffer(.storage, 256);
    defer gpu.destroyBuffer(buffer);
    // One address per slot, so `Context` — which has no slot — cannot pick one.
    try std.testing.expectError(error.DynamicBufferNeedsFrameScopedWrite, gpu.gpuAddress(buffer));
}

/// Over two laps of every slot: each frame is handed an address, the addresses repeat with the
/// slot, and there are exactly `frames` distinct ones. A backend that ignored the slot would hand
/// every frame slot 0's address — correct at depth 1, and a write race at 3, which is why both run.
fn expectAddressPerSlot(comptime frames: u32) !void {
    const backend = try harness.device(harness.headless(frames));
    const gpu = backend.gpuContext();

    const buffer = try gpu.createDynamicBuffer(.storage, 256);
    defer gpu.destroyBuffer(buffer);

    var seen: [2 * frames]u64 = undefined;
    for (&seen) |*address| {
        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        address.* = try cmd.gpuAddress(buffer);
        try backend.endRendering();
        try backend.submit();
    }
    try backend.waitIdle();

    // The shared device's frame counter may start on any slot, so compare laps rather than assume
    // the first frame is slot 0.
    for (0..frames) |i| try std.testing.expectEqual(seen[i], seen[i + frames]);
    for (0..frames) |i| for (0..i) |j| try std.testing.expect(seen[i] != seen[j]);
}

test "a dynamic storage buffer hands each frame slot its own address" {
    try expectAddressPerSlot(1);
    try expectAddressPerSlot(3);
}
