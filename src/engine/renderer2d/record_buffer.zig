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

        pub fn init(gpu: Gpu.Context, capacity: u32) !Self {
            return .{ .handle = try create(gpu, capacity), .capacity = capacity };
        }

        pub fn deinit(self: Self, gpu: Gpu.Context) void {
            gpu.destroyBuffer(self.handle);
        }

        /// Room for at least `needed` records: nothing if it has it, else doubled until it does.
        ///
        /// Doubling rather than exact, so a frame that creeps upward does not stall on every frame. The
        /// new buffer is built before the old one is destroyed, so a failure leaves the pass able to
        /// draw at its previous capacity. Falls back to `needed` exactly if doubling would overflow a
        /// `u32`, rather than wrapping — robustness, not a live bug: a wrap would loop forever or hand
        /// back less than `capacity` claims, and an absurd size fails in the allocation where an
        /// allocation failure belongs.
        ///
        /// Destroying the old buffer is safe only because `destroyBuffer` waits for the device: frames
        /// may still be reading its slots. Nothing holds the old addresses, because a pass asks for the
        /// address each frame.
        pub fn reserve(self: *Self, gpu: Gpu.Context, needed: u32) !void {
            if (needed <= self.capacity) return;
            var next = self.capacity;
            while (next < needed) next = std.math.mul(u32, next, 2) catch needed;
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
