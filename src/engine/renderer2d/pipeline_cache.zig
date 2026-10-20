//! Pipelines made the first time a key asks for one, and kept: what a pass drawing onto targets of
//! several formats holds — the sprite pass per set of formats, the post pass per output format.

const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;

pub fn PipelineCache(comptime Key: type) type {
    return struct {
        const Self = @This();

        pipelines: std.AutoArrayHashMapUnmanaged(Key, Gpu.Pipeline.Handle) = .empty,

        pub fn deinit(self: *Self, allocator: std.mem.Allocator, gpu: Gpu.Context) void {
            for (self.pipelines.values()) |pipeline| gpu.destroyPipeline(pipeline);
            self.pipelines.deinit(allocator);
        }

        /// The pipeline for `key`, made by `create(gpu, key, layout)` the first time it is asked for. A
        /// failure leaves nothing behind for the key, so the next ask tries again.
        pub fn findOrCreate(self: *Self, allocator: std.mem.Allocator, gpu: Gpu.Context, key: Key, layout: Gpu.PipelineLayout.Handle, comptime create: anytype) !Gpu.Pipeline.Handle {
            const entry = try self.pipelines.getOrPut(allocator, key);
            if (entry.found_existing) return entry.value_ptr.*;
            errdefer self.pipelines.swapRemoveAt(entry.index);
            entry.value_ptr.* = try create(gpu, key, layout);
            return entry.value_ptr.*;
        }
    };
}
