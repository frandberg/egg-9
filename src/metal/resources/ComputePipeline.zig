//! A compute pipeline: its compute pipeline state, made from the shader's MSL, the group size its SPIR-V
//! declares — which Metal's dispatch takes and the MSL does not carry — and where its function binds
//! the tables and its constants.

const std = @import("std");
const darwin = @import("darwin");
const core = @import("core");
const gpu_parts = @import("gpu_parts");
const Pipeline = @import("Pipeline.zig");

const metal = darwin.metal;
const objc = darwin.objc;
const Gpu = core.Gpu;

state: *metal.ComputePipelineState,
layout: Gpu.PipelineLayout.Handle,
/// Threads in a group, along x, y and z.
threads: [3]u32,
stage: Pipeline.Stage,

const ComputePipeline = @This();

/// What `create` fails with: a shader with no MSL or SPIR-V declaring no group size, and the shader
/// failing to compile or link (`error.Unexpected`, the compiler's message logged).
pub const CreateError = error{ ComputeShaderCodeMissing, ComputeShaderInvalid, Unexpected };

pub fn create(device: *metal.Device, desc: Gpu.Pipeline.ComputeDesc) CreateError!ComputePipeline {
    if (desc.shader.msl.len == 0) return error.ComputeShaderCodeMissing;
    const threads = gpu_parts.spirv.findLocalSize(desc.shader.spirv) orelse return error.ComputeShaderInvalid;

    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);
    const function = try Pipeline.compileFunction(device, desc.shader.msl);
    defer function.release();
    var reflection: ?*metal.ComputePipelineReflection = null;
    const state = device.newComputePipelineStateWithFunctionOptionsReflection(function, .binding_info, &reflection) catch {
        Pipeline.logLastError("a compute pipeline did not link");
        return error.Unexpected;
    };
    return .{
        .state = state,
        .layout = desc.layout,
        .threads = threads,
        .stage = if (reflection) |r| Pipeline.readStage(r.bindings()) else .{},
    };
}

pub fn destroy(self: *const ComputePipeline) void {
    self.state.release();
}
