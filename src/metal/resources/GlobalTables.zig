//! The device's global tables: two argument buffers for the device's life, every texture's resource
//! id in one and every sampler's in the other — what a shader's `u_textures[]` and `u_samplers[]`
//! read (`src/core/gpu/bindless.glsl`; the converter makes each set an argument buffer of its own,
//! `build/internal/shaders.zig`). Bound at buffers 0 and 1 of each stage that reads them, by
//! `RenderContext` when a pipeline is bound.

const std = @import("std");
const darwin = @import("darwin");
const gpu_parts = @import("gpu_parts");

const metal = darwin.metal;

const GlobalTables = @This();

textures_buffer: *metal.Buffer,
samplers_buffer: *metal.Buffer,
textures: gpu_parts.TableIndices,
samplers: gpu_parts.TableIndices,

pub const Capacity = struct {
    textures: u32,
    samplers: u32,
};

/// The buffer index each table is bound at, as the converter numbers the sets.
pub const textures_index = 0;
pub const samplers_index = 1;

pub fn init(device: *metal.Device, capacity: Capacity) error{OutOfDeviceMemory}!GlobalTables {
    // Shared: an element is written from the CPU when its resource is made, while frames read others.
    const textures_buffer = device.newBufferWithLengthOptions(@as(usize, capacity.textures) * @sizeOf(metal.ResourceId), .{}) orelse return error.OutOfDeviceMemory;
    errdefer textures_buffer.release();
    const samplers_buffer = device.newBufferWithLengthOptions(@as(usize, capacity.samplers) * @sizeOf(metal.ResourceId), .{}) orelse return error.OutOfDeviceMemory;
    return .{
        .textures_buffer = textures_buffer,
        .samplers_buffer = samplers_buffer,
        .textures = .init(capacity.textures),
        .samplers = .init(capacity.samplers),
    };
}

pub fn deinit(self: *GlobalTables, allocator: std.mem.Allocator) void {
    self.textures.deinit(allocator);
    self.samplers.deinit(allocator);
    self.samplers_buffer.release();
    self.textures_buffer.release();
}

/// Name `textures` at the elements from `first` on.
pub fn writeTextures(self: *const GlobalTables, first: u32, textures: []const *metal.Texture) void {
    const ids: [*]metal.ResourceId = @ptrCast(@alignCast(self.textures_buffer.contents()));
    for (textures, first..) |texture, index| ids[index] = texture.gpuResourceId();
}

/// Name `sampler` at element `index`.
pub fn writeSampler(self: *const GlobalTables, index: u32, sampler: *metal.SamplerState) void {
    const ids: [*]metal.ResourceId = @ptrCast(@alignCast(self.samplers_buffer.contents()));
    ids[index] = sampler.gpuResourceId();
}
