const utils = @import("utils");
const Buffer = @import("Buffer.zig");
const Texture = @import("Texture.zig");
const Sampler = @import("Sampler.zig");
const OffscreenTarget = @import("OffscreenTarget.zig");

pub const LayoutHandle = utils.DistinctInt(.shader_data_layout, u32);
pub const SetPoolHandle = utils.DistinctInt(.shader_data_set_pool, u32);
pub const SetHandle = utils.DistinctInt(.shader_data_set, u32);

pub const Visibility = packed struct {
    vertex: bool = false,
    fragment: bool = false,
};

pub const BindingKind = enum {
    uniform_buffer,
    storage_buffer,
    texture,
    sampler,
    texture_sampler,
};

pub const Binding = struct {
    index: u32,
    kind: BindingKind,
    visibility: Visibility,
    count: u32 = 1,
    /// This binding is a large array that is **sparsely populated and written independently of when
    /// it is bound** — the shape a bindless texture table needs. It permits leaving entries unwritten,
    /// writing an entry while the set is bound, and writing one while a command buffer using the set
    /// is still pending.
    ///
    /// **Not a capability switch, and there is no non-bindless path.** Descriptor indexing is
    /// required at device selection (`core.zig`'s `Features`), so a device lacking it is never
    /// chosen. This is per-*binding* because one layout mixes kinds: `BatchRenderer`'s set has a
    /// single sampler at binding 0 and a 4096-entry texture array at binding 1, and only the array
    /// wants these semantics. Setting it on the sampler would buy nothing and would relax validation
    /// that is worth keeping — "never written" becomes legal, which is exactly what you want flagged
    /// on a sampler you forgot to write.
    ///
    /// A pool this is allocated from must set `SetPoolDesc.bindless` to match, or allocation fails.
    bindless: bool = false,
};

pub const LayoutDesc = struct {
    bindings: []const Binding,
};

pub const SetPoolUsage = enum {
    persistent,
    transient,
};

pub const SetPoolCapacity = struct {
    sets: u32,
    uniform_buffers: u32 = 0,
    storage_buffers: u32 = 0,
    textures: u32 = 0,
    samplers: u32 = 0,
    texture_samplers: u32 = 0,

    pub fn contains(self: SetPoolCapacity, cost: SetPoolCapacity) bool {
        return self.sets >= cost.sets and
            self.uniform_buffers >= cost.uniform_buffers and
            self.storage_buffers >= cost.storage_buffers and
            self.textures >= cost.textures and
            self.samplers >= cost.samplers and
            self.texture_samplers >= cost.texture_samplers;
    }

    pub fn add(self: *SetPoolCapacity, cost: SetPoolCapacity) void {
        self.sets += cost.sets;
        self.uniform_buffers += cost.uniform_buffers;
        self.storage_buffers += cost.storage_buffers;
        self.textures += cost.textures;
        self.samplers += cost.samplers;
        self.texture_samplers += cost.texture_samplers;
    }

    pub fn sub(self: *SetPoolCapacity, cost: SetPoolCapacity) void {
        self.sets -= cost.sets;
        self.uniform_buffers -= cost.uniform_buffers;
        self.storage_buffers -= cost.storage_buffers;
        self.textures -= cost.textures;
        self.samplers -= cost.samplers;
        self.texture_samplers -= cost.texture_samplers;
    }
};

pub const SetPoolDesc = struct {
    usage: SetPoolUsage,
    capacity: SetPoolCapacity,
    /// Sets allocated here may use layouts with a `bindless` binding. Must agree with the layout:
    /// Vulkan wants the update-after-bind flag on **both** the pool and the layout, and allocation
    /// fails validation if only one carries it.
    ///
    /// Off by default because it is not free to set needlessly — a transient pool whose sets are
    /// rewritten every frame (`FullscreenPass`) gains nothing from update-after-bind allocation
    /// behaviour.
    bindless: bool = false,
};

pub const BufferRange = struct {
    buffer: Buffer.Handle,
    offset: u64 = 0,
    size: u64,
};

/// What a sampled-image binding reads.
///
/// An offscreen target resolves to *this frame's* image, so a write naming one only makes sense in a
/// transient set — a persistent set would pin one frame's image forever. `Context.writeShaderData`
/// rejects it for that reason; use `CommandBuffer.writeShaderData`, which knows the frame.
pub const TextureSource = union(enum) {
    texture: Texture.Handle,
    offscreen: OffscreenTarget.Handle,

    pub fn eql(lhs: TextureSource, rhs: TextureSource) bool {
        return switch (lhs) {
            .texture => |handle| rhs == .texture and handle.eql(rhs.texture),
            .offscreen => |handle| rhs == .offscreen and handle.eql(rhs.offscreen),
        };
    }

    pub fn isOffscreen(self: TextureSource) bool {
        return self == .offscreen;
    }
};

pub const TextureSampler = struct {
    texture: TextureSource,
    sampler: Sampler.Handle,
};

pub const Value = union(BindingKind) {
    uniform_buffer: BufferRange,
    storage_buffer: BufferRange,
    texture: TextureSource,
    sampler: Sampler.Handle,
    texture_sampler: TextureSampler,
};

pub const Write = struct {
    binding: u32,
    array_element: u32 = 0,
    value: Value,

    /// True when this write names an offscreen target, and so needs the frame's slot to resolve.
    pub fn needsFrame(self: Write) bool {
        return switch (self.value) {
            .texture => |source| source.isOffscreen(),
            .texture_sampler => |pair| pair.texture.isOffscreen(),
            .uniform_buffer, .storage_buffer, .sampler => false,
        };
    }
};

pub fn writesNeedFrame(writes: []const Write) bool {
    for (writes) |write| {
        if (write.needsFrame()) return true;
    }
    return false;
}
