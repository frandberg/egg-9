const utils = @import("utils");
const Buffer = @import("Buffer.zig");
const Texture = @import("Texture.zig");
const Sampler = @import("Sampler.zig");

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
};

pub const BufferRange = struct {
    buffer: Buffer.Handle,
    offset: u64 = 0,
    size: u64,
};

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
