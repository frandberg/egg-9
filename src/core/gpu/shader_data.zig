const utils = @import("utils");
const Buffer = @import("buffer.zig");
const Texture = @import("texture.zig");
const Sampler = @import("sampler.zig");
const OffscreenTarget = @import("offscreen_target.zig");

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
    /// Not a capability switch: every device offers it, since a device without descriptor indexing is
    /// never selected. Per *binding* because one layout mixes kinds — a set holding one sampler and a
    /// large texture array wants it on the array only. On the sampler it buys nothing and relaxes
    /// validation worth keeping: "never written" becomes legal, which is what you want flagged on a
    /// sampler you forgot to write.
    ///
    /// A pool this is allocated from must set `SetPoolDesc.bindless` to match, or allocation fails.
    bindless: bool = false,
};

pub const LayoutDesc = struct {
    bindings: []const Binding,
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
    capacity: SetPoolCapacity,
    /// Sets allocated here may use layouts with a `bindless` binding. Must agree with the layout:
    /// the backend needs the flag on both the pool and the layout, and allocation fails validation if
    /// only one carries it.
    ///
    /// Off by default: it changes how the pool allocates, and a pool holding only ordinary bindings
    /// gains nothing from it.
    bindless: bool = false,
};

pub const BufferRange = struct {
    buffer: Buffer.Handle,
    offset: u64 = 0,
    size: u64,
};

/// A sampled-image binding reads a texture, by its handle. An offscreen target cannot be named here — it
/// is one image *per frame slot*, and a descriptor write is not frame-scoped. Shaders reach one through
/// the global texture table instead (`CommandBuffer.offscreenTextureIndex`).
pub const TextureSampler = struct {
    texture: Texture.Handle,
    sampler: Sampler.Handle,
};

pub const Value = union(BindingKind) {
    uniform_buffer: BufferRange,
    storage_buffer: BufferRange,
    texture: Texture.Handle,
    sampler: Sampler.Handle,
    texture_sampler: TextureSampler,
};

pub const Write = struct {
    binding: u32,
    array_element: u32 = 0,
    value: Value,
};
