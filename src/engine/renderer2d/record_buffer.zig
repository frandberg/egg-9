//! A buffer of records a pass rewrites every frame and a shader reads by address — the sprite pass's
//! quads, the light pass's lights — that grows when a frame needs more.

const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;

/// Records of type `Record` in a dynamic `.storage` buffer: one allocation per frame slot, so a frame
/// writes its own while earlier ones are still read, and addressable, which is how a shader reaches
/// it (`CommandBuffer.gpuAddress`).
pub fn RecordBuffer(comptime Record: type) type {
    return struct {
        const Self = @This();

        handle: Gpu.Buffer.Handle,
        /// How many records it holds.
        capacity: u32,

        pub fn init(gpu: Gpu.Context, capacity: u32) Gpu.Context.Error!Self {
            return .{ .handle = try create(gpu, capacity), .capacity = capacity };
        }

        pub fn deinit(self: Self, gpu: Gpu.Context) void {
            gpu.destroyBuffer(self.handle);
        }

        /// Room for at least `needed` records: nothing if it has it, else doubled until it does, so a
        /// count creeping upward does not stall every frame. Never shrinks. The new buffer is built
        /// before the old one is destroyed, so a failure leaves the previous capacity. Where doubling
        /// would overflow a `u32` it takes `needed` exactly, and an absurd size fails in the allocation.
        // Destroying the old buffer is safe only because `destroyBuffer` waits for the device: frames
        // may still be reading its slots. Nothing holds the old addresses; a pass asks each frame.
        pub fn reserve(self: *Self, gpu: Gpu.Context, needed: u32) Gpu.Context.Error!void {
            if (needed <= self.capacity) return;
            const next = growCapacity(self.capacity, needed);
            const buffer = try create(gpu, next);
            gpu.destroyBuffer(self.handle);
            self.handle = buffer;
            self.capacity = next;
        }

        fn create(gpu: Gpu.Context, capacity: u32) !Gpu.Buffer.Handle {
            return gpu.createDynamicBuffer(.storage, @as(usize, capacity) * @sizeOf(Record));
        }
    };
}

/// `capacity` doubled until it holds `needed` — from 1 when it is 0, which doubling never leaves —
/// or `needed` itself where doubling would overflow.
fn growCapacity(capacity: u32, needed: u32) u32 {
    var next = @max(capacity, 1);
    while (next < needed) next = std.math.mul(u32, next, 2) catch needed;
    return next;
}

test "a capacity grows by doubling, from nothing too, and to exactly what is needed past a u32" {
    try std.testing.expectEqual(@as(u32, 64), growCapacity(16, 33));
    try std.testing.expectEqual(@as(u32, 16), growCapacity(16, 16));
    // Catches a growth that starts from 0, which doubles to 0 for ever.
    try std.testing.expectEqual(@as(u32, 8), growCapacity(0, 5));
    // Catches a doubling that overflows rather than taking what is needed.
    const past_half = std.math.maxInt(u32) / 2 + 2;
    try std.testing.expectEqual(past_half, growCapacity(std.math.maxInt(u32) / 2 + 1, past_half));
}
