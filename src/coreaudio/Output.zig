//! The platform's audio output: AudioToolbox's default output unit, calling a render function from
//! Core Audio's real-time thread for frames in the format it was made for — f32, interleaved — which
//! the unit converts to the device's, following the system's default device as it changes.
//!
//! **Kept where it is while started**: the unit calls back through its address.

const std = @import("std");
const darwin = @import("darwin");

const audiotoolbox = darwin.audiotoolbox;
const coreaudio = darwin.coreaudio;
const types = darwin.coreaudiotypes;

const log = std.log.scoped(.coreaudio);

const Output = @This();

/// What fills the output: `call(ctx, out)` on Core Audio's real-time thread, `out` whole frames of
/// `Desc.channels` samples each, interleaved, to overwrite every sample of. It must not allocate,
/// lock, log, wait or panic on anything its input decides (`src/coreaudio/CLAUDE.md`).
pub const Render = struct {
    ctx: *anyopaque,
    call: *const fn (ctx: *anyopaque, out: []f32) void,
};

/// The format `render` writes in, and the function itself.
pub const Desc = struct {
    /// Frames per second of what `render` writes; the unit converts it to the device's.
    rate: u32,
    /// Samples a frame, interleaved, at least one: 2 for stereo, left first.
    channels: u32,
    render: Render,
};

pub const InitError = error{
    /// The system has no output device, or no default output unit to reach it by. Only the machine
    /// causes it: one with no output at all.
    OutputDeviceMissing,
    /// The unit refused the format asked for — a rate or a count of channels it cannot take.
    OutputFormatUnsupported,
    /// A call the platform failed, its status logged. Only the platform causes it.
    Unexpected,
};

pub const StartError = error{
    /// A call the platform failed, its status logged. Only the platform causes it: an output that
    /// cannot start, as when its device went away.
    Unexpected,
};

/// The unit, AudioToolbox's. Read by whoever asks it for one of its properties.
unit: audiotoolbox.Unit,
render: Render,
channels: u32,
started: bool = false,

/// The default output unit, set to take `desc`'s format and initialized, not yet started.
pub fn init(desc: Desc) InitError!Output {
    std.debug.assert(desc.channels > 0);
    try requireOutputDevice();

    const description: audiotoolbox.ComponentDescription = .{
        .component_type = audiotoolbox.unit_type_output,
        .component_sub_type = audiotoolbox.unit_sub_type_default_output,
        .component_manufacturer = audiotoolbox.unit_manufacturer_apple,
        .component_flags = 0,
        .component_flags_mask = 0,
    };
    const component = audiotoolbox.componentFindNext(null, &description) orelse return error.OutputDeviceMissing;
    var instance: ?audiotoolbox.ComponentInstance = null;
    try check(audiotoolbox.componentInstanceNew(component, &instance), "AudioComponentInstanceNew");
    const unit = instance orelse return error.Unexpected;
    errdefer _ = audiotoolbox.componentInstanceDispose(unit);

    // A count of channels whose frame's bytes overflow is one no unit takes.
    const bytes_per_frame = std.math.mul(u32, desc.channels, @sizeOf(f32)) catch return error.OutputFormatUnsupported;
    const format: types.StreamBasicDescription = .{
        .m_sample_rate = @floatFromInt(desc.rate),
        .m_format_id = types.format_linear_pcm,
        .m_format_flags = types.format_flags_native_float_packed,
        .m_bytes_per_packet = bytes_per_frame,
        .m_frames_per_packet = 1,
        .m_bytes_per_frame = bytes_per_frame,
        .m_channels_per_frame = desc.channels,
        .m_bits_per_channel = 32,
        .m_reserved = 0,
    };
    // Bus 0's input scope is what the unit is handed; it converts that to the device on its output.
    const status = audiotoolbox.unitSetProperty(unit, audiotoolbox.unit_property_stream_format, audiotoolbox.unit_scope_input, 0, &format, @sizeOf(types.StreamBasicDescription));
    if (status != 0) {
        log.warn("the default output unit refused {d} Hz, {d} channels of f32: status {d}", .{ desc.rate, desc.channels, status });
        return error.OutputFormatUnsupported;
    }
    try check(audiotoolbox.unitInitialize(unit), "AudioUnitInitialize");
    return .{ .unit = unit, .render = desc.render, .channels = desc.channels };
}

/// Stop if started, and let the unit go.
pub fn deinit(self: *Output) void {
    self.stop();
    _ = audiotoolbox.unitUninitialize(self.unit);
    _ = audiotoolbox.componentInstanceDispose(self.unit);
    self.* = undefined;
}

/// Begin calling `render`, from now until `stop`. Nothing if started already.
pub fn start(self: *Output) StartError!void {
    if (self.started) return;
    const callback: audiotoolbox.AuRenderCallbackStruct = .{ .input_proc = &renderCallback, .input_proc_ref_con = self };
    try check(audiotoolbox.unitSetProperty(self.unit, audiotoolbox.unit_property_set_render_callback, audiotoolbox.unit_scope_input, 0, &callback, @sizeOf(audiotoolbox.AuRenderCallbackStruct)), "setting the render callback");
    try check(audiotoolbox.outputUnitStart(self.unit), "AudioOutputUnitStart");
    self.started = true;
}

/// Stop calling `render`: once this returns no call is running, and none is made until `start`.
/// Nothing if not started.
pub fn stop(self: *Output) void {
    if (!self.started) return;
    // Called off the render thread, it returns once the render thread has left the callback.
    const status = audiotoolbox.outputUnitStop(self.unit);
    if (status != 0) log.warn("AudioOutputUnitStop failed: status {d}", .{status});
    self.started = false;
}

fn requireOutputDevice() error{ OutputDeviceMissing, Unexpected }!void {
    const address: coreaudio.ObjectPropertyAddress = .{
        .m_selector = coreaudio.hardware_property_default_output_device,
        .m_scope = coreaudio.object_property_scope_global,
        .m_element = coreaudio.object_property_element_main,
    };
    var device: u32 = coreaudio.object_unknown;
    var size: u32 = @sizeOf(u32);
    try check(coreaudio.objectGetPropertyData(@intCast(coreaudio.object_system_object), &address, 0, null, &size, &device), "asking for the default output device");
    if (device == coreaudio.object_unknown) return error.OutputDeviceMissing;
}

fn check(status: i32, what: []const u8) error{Unexpected}!void {
    if (status == 0) return;
    log.warn("{s} failed: status {d}", .{ what, status });
    return error.Unexpected;
}

/// Core Audio's call for the next frames, on its real-time thread.
fn renderCallback(
    ref: *anyopaque,
    flags: *audiotoolbox.UnitRenderActionFlags,
    timestamp: *const types.TimeStamp,
    bus: u32,
    frames: u32,
    list: ?*types.BufferList,
) callconv(.c) i32 {
    _ = .{ flags, timestamp, bus };
    const self: *const Output = @ptrCast(@alignCast(ref));
    const buffers = list orelse return 0;
    // One buffer: the format is interleaved.
    if (buffers.m_number_buffers == 0) return 0;
    self.fill(&buffers.m_buffers[0], frames);
    return 0;
}

/// `render` given as many whole frames as `buffer` holds of the `frames` asked for, and whatever else
/// it holds silenced. Nothing the unit hands it reaches a panic.
fn fill(self: *const Output, buffer: *types.Buffer, frames: u32) void {
    const data = buffer.m_data orelse return;
    if (@intFromPtr(data) % @alignOf(f32) != 0) return;
    const samples: [*]f32 = @ptrCast(@alignCast(data));
    const capacity = buffer.m_data_byte_size / @sizeOf(f32);
    const asked = @as(usize, frames) * self.channels;
    const whole = @min(capacity, asked) / self.channels * self.channels;
    self.render.call(self.render.ctx, samples[0..whole]);
    @memset(samples[whole..capacity], 0);
}

/// Counts what it is handed and writes a ramp from 1, for the tests of `fill`.
const TestRender = struct {
    lengths: [4]usize = @splat(0),
    calls: usize = 0,

    fn call(ctx: *anyopaque, out: []f32) void {
        const self: *TestRender = @ptrCast(@alignCast(ctx));
        self.lengths[self.calls] = out.len;
        self.calls += 1;
        for (out, 1..) |*sample, i| sample.* = @floatFromInt(i);
    }
};

test "a buffer is rendered the frames asked for, only whole frames of what it holds, the rest silenced" {
    var counter: TestRender = .{};
    const output: Output = .{ .unit = undefined, .render = .{ .ctx = &counter, .call = &TestRender.call }, .channels = 2 };

    var samples: [16]f32 = @splat(-1);
    var buffer: types.Buffer = .{ .m_number_channels = 2, .m_data_byte_size = 16 * @sizeOf(f32), .m_data = &samples };
    // Six frames asked of a buffer of eight: twelve samples rendered, the rest silence.
    output.fill(&buffer, 6);
    try std.testing.expectEqual(12, counter.lengths[0]);
    try std.testing.expectEqual(12, samples[11]);
    try std.testing.expectEqual(0, samples[12]);
    try std.testing.expectEqual(0, samples[15]);

    // Ten asked of a buffer of seven samples and a half: three whole frames rendered, the seventh
    // sample, half a frame, silenced, and the bytes past it left alone.
    samples = @splat(-1);
    buffer.m_data_byte_size = 7 * @sizeOf(f32) + 2;
    output.fill(&buffer, 10);
    try std.testing.expectEqual(6, counter.lengths[1]);
    try std.testing.expectEqual(6, samples[5]);
    try std.testing.expectEqual(0, samples[6]);
    try std.testing.expectEqual(-1, samples[7]);

    // No memory, or memory no f32 can be read from: nothing rendered.
    buffer.m_data = null;
    output.fill(&buffer, 4);
    const bytes: [*]u8 = @ptrCast(&samples);
    buffer.m_data = bytes + 1;
    output.fill(&buffer, 1);
    try std.testing.expectEqual(2, counter.calls);
}
