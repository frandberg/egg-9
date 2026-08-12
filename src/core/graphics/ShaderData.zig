const utils = @import("utils");
const Buffer = @import("Buffer.zig");
const Texture = @import("Texture.zig");
const Sampler = @import("Sampler.zig");

pub const LayoutHandle = utils.DistinctInt(.shader_data_layout, u32);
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
};

pub const LayoutDesc = struct {
    bindings: []const Binding,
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
    value: Value,
};
