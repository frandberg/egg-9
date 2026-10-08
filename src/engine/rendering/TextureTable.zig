//! A persistent bindless texture table: one sampler at binding 0, a runtime-sized texture array at
//! binding 1, and the layout, pool and set that carry them.
//!
//! **One instance per renderer, not one per engine.** CLAUDE.md records why the table is not on
//! `Graphics.Context`: descriptor layouts and pools are Vulkan concepts that do not survive
//! translation to Metal argument buffers or D3D12 heaps, and a shared table would mean a shared
//! index space. Nothing here changes that — each owner still gets its own layout, pool, set and
//! index space. What is shared is the *construction and teardown*, which were byte-identical in
//! `BatchRenderer` and `FullscreenPass` down to the sampler's address modes and the order of the
//! five `destroy` calls.
//!
//! The capacity is the other reason this is one type. It has to agree in two places — the binding's
//! `count` and the pool's `textures` — and both consumers declared it twice, with nothing checking
//! that the two matched.
//!
//! Handing out slots is *not* here. `BatchRenderer` assigns them from a hash map of texture handles;
//! `FullscreenPass` gets them from `Context.writeOffscreenTarget`, which reserves a run per frame
//! slot. Those have nothing in common but the table they index into.

const core = @import("core");

const Graphics = core.Graphics;

const TextureTable = @This();

/// The descriptor layout, for building a pipeline layout against.
layout: Graphics.ShaderData.LayoutHandle,
/// The one set, bound for the owner's whole life.
set: Graphics.ShaderData.SetHandle,
/// How many elements binding 1 holds.
capacity: u32,

pool: Graphics.ShaderData.SetPoolHandle,
sampler: Graphics.Sampler.Handle,

/// Build the table and write its sampler.
///
/// `capacity` is checked against the device: a bindless binding is bounded by the
/// *update-after-bind* sampled-image limit, not the ordinary one, and asking for more than that
/// would otherwise fail inside layout creation where the number no longer appears.
pub fn init(graphics: Graphics.Context, capacity: u32) !TextureTable {
    if (capacity == 0) return error.EmptyTextureTable;
    if (capacity > graphics.limits().max_bindless_textures) return error.TextureTableTooLarge;

    const bindings = shaderDataBindings(capacity);
    const layout = try graphics.createShaderDataLayout(.{ .bindings = &bindings });
    errdefer graphics.destroyShaderDataLayout(layout);

    // `clamp_to_edge`, not the `.repeat` default. For sprites: repeat wraps each edge into the
    // opposite one under linear filtering, so a sprite's left edge blends with its right — on a
    // texture with an alpha ramp that shows up as the transparent edge never quite disappearing. For
    // a 1:1 blit: the same wrap would fold the far edge into the boundary row and column. Both
    // consumers want exactly this; a sampler that needed to differ would arrive as a parameter.
    const sampler = try graphics.createSampler(.{
        .address_u = .clamp_to_edge,
        .address_v = .clamp_to_edge,
    });
    errdefer graphics.destroySampler(sampler);

    // One set, for the owner's whole life: nothing here is rebuilt per frame. The sampler is written
    // just below and each texture element once, the first time something names it.
    const pool = try graphics.createShaderDataSetPool(.{
        .capacity = .{ .sets = 1, .samplers = 1, .textures = capacity },
        .bindless = true,
    });
    errdefer graphics.destroyShaderDataSetPool(pool);

    // No errdefer: the set belongs to the pool above.
    const set = try graphics.allocateShaderDataSet(pool, layout);

    try graphics.writeShaderData(set, &.{.{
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

pub fn deinit(self: TextureTable, graphics: Graphics.Context) void {
    // The pool first: it owns the set, so freeing it is what releases the set's bindless placements.
    graphics.destroyShaderDataSetPool(self.pool);
    graphics.destroySampler(self.sampler);
    graphics.destroyShaderDataLayout(self.layout);
}

/// The element a texture occupies, written into binding 1.
pub fn writeTexture(self: TextureTable, graphics: Graphics.Context, element: u32, texture: Graphics.Texture.Handle) !void {
    try graphics.writeShaderData(self.set, &.{.{
        .binding = 1,
        .value = .{ .texture = .{ .texture = texture } },
        .array_element = element,
    }});
}

fn shaderDataBindings(capacity: u32) [2]Graphics.ShaderData.Binding {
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
