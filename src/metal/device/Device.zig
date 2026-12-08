//! The Metal device the backend draws on: the system's default, checked to be one the backend can
//! drive, and what it can do (`limits`).

const std = @import("std");
const darwin = @import("darwin");
const core = @import("core");

const metal = darwin.metal;
const foundation = darwin.foundation;
const objc = darwin.objc;
const Gpu = core.Gpu;

const Device = @This();

device: *metal.Device,
/// The counter set a pass's time is sampled from, when the device can sample it where a pass's stages
/// begin and end — every Apple GPU's one place to sample (`Gpu.PassTimes`). `null` times no pass.
timestamps: ?*metal.CounterSet,
/// A moment on both clocks, taken at `init`: what a later pair measures the GPU's ticks against.
clock_origin: Clocks,

/// A moment on the CPU's clock, in nanoseconds, and on the GPU's, in its own ticks.
pub const Clocks = struct { cpu: u64, gpu: u64 };

/// What `init` fails with. Each is the platform's, so none has a test: `MetalDeviceMissing` on a
/// machine with no Metal device (a virtual machine without GPU passthrough); `MetalDeviceUnsupported`
/// on a device without Metal 3 or tier-2 argument buffers — every Apple-silicon Mac has both, so an
/// Intel Mac's GPU; `OperatingSystemUnsupported` on a macOS older than 15, whose Metal has no
/// residency sets.
pub const InitError = error{ MetalDeviceMissing, MetalDeviceUnsupported, OperatingSystemUnsupported };

pub fn init() InitError!Device {
    const os = foundation.ProcessInfo.processInfo();
    if (!os.isOperatingSystemAtLeastVersion(.{ .major_version = 15, .minor_version = 0, .patch_version = 0 })) return error.OperatingSystemUnsupported;
    const device = metal.createSystemDefaultDevice() orelse return error.MetalDeviceMissing;
    errdefer device.release();
    // Metal 3 for resource ids and GPU addresses in argument buffers; tier 2 for the global tables'
    // arrays of textures and samplers (`src/metal/CLAUDE.md`).
    if (!device.supportsFamily(.metal3) or device.argumentBuffersSupport() != .tier2) return error.MetalDeviceUnsupported;
    var self: Device = .{ .device = device, .timestamps = findTimestamps(device), .clock_origin = undefined };
    self.clock_origin = self.sampleClocks();
    return self;
}

/// A +1 reference, or `null`.
fn findTimestamps(device: *metal.Device) ?*metal.CounterSet {
    if (!device.supportsCounterSampling(.stage_boundary)) return null;
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);
    const sets = device.counterSets() orelse return null;
    for (0..sets.count()) |index| {
        const set: *metal.CounterSet = @ptrCast(sets.objectAtIndex(index));
        if (set.name().isEqualToString(metal.common_counter_set_timestamp.*)) return objc.retainObject(set);
    }
    return null;
}

/// Now, on both clocks.
pub fn sampleClocks(self: *const Device) Clocks {
    var clocks: Clocks = undefined;
    self.device.sampleTimestamps(&clocks.cpu, &clocks.gpu);
    return clocks;
}

/// `ticks` of the GPU's clock in nanoseconds, measured between `clock_origin` and `now`: the two
/// clocks' ratio over that span. One to one until the GPU's clock has moved.
pub fn ticksToNanoseconds(self: *const Device, ticks: u64, now: Clocks) u64 {
    const gpu_span = now.gpu -| self.clock_origin.gpu;
    if (gpu_span == 0) return ticks;
    const cpu_span: f64 = @floatFromInt(now.cpu -| self.clock_origin.cpu);
    return @intFromFloat(@as(f64, @floatFromInt(ticks)) * cpu_span / @as(f64, @floatFromInt(gpu_span)));
}

pub fn deinit(self: *Device) void {
    if (self.timestamps) |set| set.release();
    self.device.release();
}

/// What the device can do. Metal reports few of these; the rest are its feature tables' values for
/// every Metal 3 device.
pub fn limits(self: *const Device) Gpu.Limits {
    const max_buffer: u64 = self.device.maxBufferLength();
    return .{
        .max_texture_2d_size = 16384,
        .max_texture_array_layers = 2048,
        .max_sampler_anisotropy = 16,
        // What `setVertexBytes` and `setFragmentBytes` take, which push them.
        .max_shader_constants_size = 4096,
        // A tier-2 argument buffer's textures.
        .max_bindless_textures = 500_000,
        .max_bindless_samplers = @intCast(self.device.maxArgumentBufferSamplerCount()),
        // A constant buffer's offset on a Mac GPU family; a device buffer's, its largest element.
        .min_uniform_buffer_offset_alignment = 256,
        .min_storage_buffer_offset_alignment = 16,
        .max_uniform_buffer_range = max_buffer,
        .max_storage_buffer_range = max_buffer,
        .pass_times = self.timestamps != null,
        .counters = true,
        .compute = true,
        // Every Metal 3 device's.
        .mesh_shaders = true,
    };
}
