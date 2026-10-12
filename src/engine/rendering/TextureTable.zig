//! A persistent bindless texture table: one sampler at binding 0, a runtime-sized texture array at
//! binding 1, and the layout, pool and set that carry them.
//!
//! **One instance per renderer, not one per engine.** CLAUDE.md records why the table is not on
//! `Gpu.Context`: descriptor layouts and pools are Vulkan concepts that do not survive
//! translation to Metal argument buffers or D3D12 heaps, and a shared table would mean a shared
//! index space. Nothing here changes that — each owner still gets its own layout, pool, set and
//! index space. What is shared is the *construction and teardown*, which were byte-identical in
//! `BatchRenderer` and `FullscreenPass` down to the order of the five `destroy` calls. The sampler
//! is the one thing owners choose, and `init` takes it. The sampler is the one thing owners choose, and `init` takes it.
//!
//! The capacity is the other reason this is one type. It has to agree in two places — the binding's
//! `count` and the pool's `textures` — and both consumers declared it twice, with nothing checking
//! that the two matched.
//!
//! Handing out slots is the owner's choice of scheme. `Slots` is the one for plain textures — a slot
//! per texture handle, assigned on first use — shared by `BatchRenderer` and `BackgroundPass`.
//! `FullscreenPass` uses none of it: its sources are offscreen targets, one image per frame slot,
//! and `Context.writeOffscreenTarget` reserves a run of elements per target instead.

const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;

const TextureTable = @This();

/// The descriptor layout, for building a pipeline layout against.
layout: Gpu.ShaderData.LayoutHandle,
/// The one set, bound for the owner's whole life.
set: Gpu.ShaderData.SetHandle,
/// How many elements binding 1 holds.
capacity: u32,

pool: Gpu.ShaderData.SetPoolHandle,
sampler: Gpu.Sampler.Handle,

/// Build the table and write its sampler.
///
/// `capacity` is checked against the device: a bindless binding is bounded by the
/// *update-after-bind* sampled-image limit, not the ordinary one, and asking for more than that
/// would otherwise fail inside layout creation where the number no longer appears.
///
/// `sampler` is the owner's, because owners differ: sprites and blits want `clamp_to_edge` (repeat
/// wraps each edge into the opposite one under linear filtering, so a sprite's left edge blends with
/// its right, and a 1:1 blit folds the far edge into the boundary row), a tiling background wants
/// `repeat`, and pixel art wants `nearest` where everything else wants `linear`. It was hardcoded
/// while every owner agreed; `BackgroundPass` was the first that did not.
pub fn init(gpu: Gpu.Context, capacity: u32, sampler_desc: Gpu.Sampler.Desc) !TextureTable {
    if (capacity == 0) return error.EmptyTextureTable;
    if (capacity > gpu.limits().max_bindless_textures) return error.TextureTableTooLarge;

    const bindings = shaderDataBindings(capacity);
    const layout = try gpu.createShaderDataLayout(.{ .bindings = &bindings });
    errdefer gpu.destroyShaderDataLayout(layout);

    const sampler = try gpu.createSampler(sampler_desc);
    errdefer gpu.destroySampler(sampler);

    // One set, for the owner's whole life: nothing here is rebuilt per frame. The sampler is written
    // just below and each texture element once, the first time something names it.
    const pool = try gpu.createShaderDataSetPool(.{
        .capacity = .{ .sets = 1, .samplers = 1, .textures = capacity },
        .bindless = true,
    });
    errdefer gpu.destroyShaderDataSetPool(pool);

    // No errdefer: the set belongs to the pool above.
    const set = try gpu.allocateShaderDataSet(pool, layout);

    try gpu.writeShaderData(set, &.{.{
        .binding = 0,
        .value = .{ .sampler = sampler },
    }});

    return .{
        .layout = layout,
        .set = set,
        .capacity = capacity,
        .pool = pool,
        .sampler = sampler,
    };
}

pub fn deinit(self: TextureTable, gpu: Gpu.Context) void {
    // The pool first: it owns the set, so freeing it is what releases the set's bindless placements.
    gpu.destroyShaderDataSetPool(self.pool);
    gpu.destroySampler(self.sampler);
    gpu.destroyShaderDataLayout(self.layout);
}

/// The element a texture occupies, written into binding 1.
pub fn writeTexture(self: TextureTable, gpu: Gpu.Context, element: u32, texture: Gpu.Texture.Handle) !void {
    try gpu.writeShaderData(self.set, &.{.{
        .binding = 1,
        .value = .{ .texture = .{ .texture = texture } },
        .array_element = element,
    }});
}

fn shaderDataBindings(capacity: u32) [2]Gpu.ShaderData.Binding {
    return .{
        .{
            .index = 0,
            .kind = .sampler,
            .visibility = .{ .fragment = true },
            .count = 1,
        },
        // `bindless` is what makes leaving most of this unwritten legal, and lets an element be
        // filled while the set is bound — see `ShaderData.Binding`. The sampler above stays
        // ordinary; mixing the two in one layout is exactly why the flag is per-binding.
        .{
            .index = 1,
            .kind = .texture,
            .visibility = .{ .fragment = true },
            .count = capacity,
            .bindless = true,
        },
    };
}

/// A table element per texture handle, assigned and written the first time the texture is named.
///
/// The common path is a hash hit and no device call at all; only a texture this owner has never
/// drawn costs a descriptor write. That write goes into a set that may already be bound and
/// referenced by pending command buffers, which is legal only because the binding is `bindless`
/// (update-after-bind plus update-unused-while-pending) and because an element is only ever written
/// while *unused*: elements are handed out monotonically and never reassigned, so no live entry is
/// ever overwritten.
///
/// Elements are not reclaimed when a texture is unloaded. Nothing samples an element it was not
/// handed, so a stale entry is harmless, but an owner that churns through more than `capacity`
/// distinct textures exhausts the table — that is eviction, and it belongs with streaming.
pub const Slots = struct {
    indices: std.AutoHashMapUnmanaged(Gpu.Texture.Handle, u32) = .empty,
    next: u32 = 0,

    pub fn deinit(self: *Slots, allocator: std.mem.Allocator) void {
        self.indices.deinit(allocator);
    }

    /// `texture`'s element in `table`, assigning and writing one if it has none yet.
    pub fn index(self: *Slots, allocator: std.mem.Allocator, gpu: Gpu.Context, table: TextureTable, texture: Gpu.Texture.Handle) !u32 {
        const entry = try self.indices.getOrPut(allocator, texture);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.indices.remove(texture);

        if (self.next >= table.capacity) return error.TextureTableFull;

        const element = self.next;
        try table.writeTexture(gpu, element, texture);

        self.next += 1;
        entry.value_ptr.* = element;
        return element;
    }
};
