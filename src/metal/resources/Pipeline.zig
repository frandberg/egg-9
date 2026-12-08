//! A graphics pipeline: its render pipeline state, made from the shaders' MSL — a vertex function's or a
//! mesh function's, and a fragment function's — and the state Metal sets on the encoder rather than
//! baking in — depth test, culling, winding, depth bias — applied when it is bound.

const std = @import("std");
const darwin = @import("darwin");
const core = @import("core");
const gpu_parts = @import("gpu_parts");
const format = @import("format.zig");
const GlobalTables = @import("GlobalTables.zig");

const metal = darwin.metal;
const foundation = darwin.foundation;
const objc = darwin.objc;
const Gpu = core.Gpu;
const log = std.log.scoped(.metal);

state: *metal.RenderPipelineState,
depth_stencil: *metal.DepthStencilState,
layout: Gpu.PipelineLayout.Handle,
cull_mode: metal.CullMode,
winding: metal.Winding,
depth_bias: Gpu.Pipeline.DepthBias,
/// What its vertex or mesh function binds.
primitives: Stage,
/// The threadgroup size its mesh function runs in, from its SPIR-V, which a mesh draw takes; `null` for
/// a pipeline whose primitives are vertices.
mesh_group_size: ?[3]u32,
fragment: Stage,

const Pipeline = @This();

/// What a stage's function binds, read from the pipeline's reflection: the converter puts the push
/// constants after the tables a function reads, so their index differs between a function that reads
/// the tables and one that does not.
pub const Stage = struct {
    /// The buffer index its shader constants are pushed at, `null` for a function that reads none.
    constants_index: ?u32 = null,
    /// Whether it reads the global tables, at `GlobalTables.textures_index` and `samplers_index`.
    reads_tables: bool = false,
};

/// The buffer index vertex buffers are bound at: past every index the converter assigns.
pub const vertex_buffer_index = 30;

/// What `create` fails with: a description the interface refuses, a format Metal lacks, and the
/// shaders failing to compile or link (`error.Unexpected`, the compiler's message logged).
pub const CreateError = error{ VertexShaderCodeMissing, MeshShaderCodeMissing, MeshShaderInvalid, FragmentShaderCodeMissing, AttachmentFormatMissing, VertexStrideInvalid, FormatNotSupported, OutOfDeviceMemory, Unexpected };

pub fn create(device: *metal.Device, desc: Gpu.Pipeline.GraphicsDesc) CreateError!Pipeline {
    switch (desc.primitives) {
        .vertices => |vertices| {
            if (vertices.shader.msl.len == 0) return error.VertexShaderCodeMissing;
            if (vertices.layout.attributes.len > 0 and vertices.layout.stride == 0) return error.VertexStrideInvalid;
        },
        .mesh => |mesh| if (mesh.msl.len == 0) return error.MeshShaderCodeMissing,
    }
    if (desc.color_formats.len == 0 and desc.depth_format == null) return error.AttachmentFormatMissing;
    // A pipeline writing color needs a fragment shader to write it; one writing depth alone may have one, to discard.
    if (desc.fragment_shader) |fragment| {
        if (fragment.msl.len == 0) return error.FragmentShaderCodeMissing;
    } else if (desc.color_formats.len > 0) return error.FragmentShaderCodeMissing;
    const mesh_group_size: ?[3]u32 = switch (desc.primitives) {
        .vertices => null,
        .mesh => |mesh| gpu_parts.spirv.findLocalSize(mesh.spirv) orelse return error.MeshShaderInvalid,
    };

    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);

    const primitive_function = try compileFunction(device, switch (desc.primitives) {
        .vertices => |vertices| vertices.shader.msl,
        .mesh => |mesh| mesh.msl,
    });
    defer primitive_function.release();
    const fragment_function: ?*metal.Function = if (desc.fragment_shader) |fragment| try compileFunction(device, fragment.msl) else null;
    defer if (fragment_function) |function| function.release();

    var reflection: ?*metal.RenderPipelineReflection = null;
    const state = switch (desc.primitives) {
        .vertices => |vertices| state: {
            const descriptor = metal.RenderPipelineDescriptor.new();
            defer descriptor.release();
            descriptor.setVertexFunction(primitive_function);
            if (fragment_function) |function| descriptor.setFragmentFunction(function);
            try describeAttachments(descriptor, desc);
            if (vertices.layout.attributes.len > 0) {
                const vertex_descriptor = metal.VertexDescriptor.new();
                defer vertex_descriptor.release();
                for (vertices.layout.attributes) |attribute| {
                    const element = vertex_descriptor.attributes().objectAtIndexedSubscript(attribute.location);
                    element.setFormat(toMetalVertexFormat(attribute.data_type));
                    element.setOffset(attribute.offset);
                    element.setBufferIndex(vertex_buffer_index);
                }
                vertex_descriptor.layouts().objectAtIndexedSubscript(vertex_buffer_index).setStride(vertices.layout.stride);
                descriptor.setVertexDescriptor(vertex_descriptor);
            }
            break :state device.newRenderPipelineStateWithDescriptorOptionsReflection(descriptor, .binding_info, &reflection);
        },
        .mesh => state: {
            const descriptor = metal.MeshRenderPipelineDescriptor.new();
            defer descriptor.release();
            descriptor.setMeshFunction(primitive_function);
            if (fragment_function) |function| descriptor.setFragmentFunction(function);
            try describeAttachments(descriptor, desc);
            const group = mesh_group_size.?;
            descriptor.setMaxTotalThreadsPerMeshThreadgroup(group[0] * group[1] * group[2]);
            break :state device.newRenderPipelineStateWithMeshDescriptorOptionsReflection(descriptor, .binding_info, &reflection);
        },
    } catch {
        logLastError("a pipeline did not link");
        return error.Unexpected;
    };
    errdefer state.release();

    const depth_descriptor = metal.DepthStencilDescriptor.new();
    defer depth_descriptor.release();
    // No depth state tests nothing and writes nothing, whatever is attached.
    const depth_state = desc.depth_state orelse Gpu.Pipeline.DepthState{ .test_enable = false, .write_enable = false };
    depth_descriptor.setDepthCompareFunction(if (depth_state.test_enable) toMetalCompare(depth_state.compare_op) else .always);
    depth_descriptor.setDepthWriteEnabled(depth_state.write_enable);
    const depth_stencil = device.newDepthStencilStateWithDescriptor(depth_descriptor) orelse return error.OutOfDeviceMemory;

    return .{
        .state = state,
        .depth_stencil = depth_stencil,
        .layout = desc.layout,
        .cull_mode = switch (desc.cull_mode) {
            .none => .none,
            .front => .front,
            .back => .back,
        },
        // The interface's winding is in the target's pixels, y down, and so is Metal's: the converter's
        // flip of y puts each triangle where Vulkan does, wound the same (`src/metal/CLAUDE.md`).
        .winding = switch (desc.front_face) {
            .counter_clockwise => .counter_clockwise,
            .clockwise => .clockwise,
        },
        .depth_bias = desc.depth_bias orelse .{},
        .primitives = if (reflection) |r| readStage(if (mesh_group_size == null) r.vertexBindings() else r.meshBindings()) else .{},
        .mesh_group_size = mesh_group_size,
        .fragment = if (reflection) |r| readStage(r.fragmentBindings()) else .{},
    };
}

/// The attachments `desc` writes, set on a vertex or a mesh pipeline's descriptor alike: their formats
/// and blending, the samples, alpha to coverage.
fn describeAttachments(descriptor: anytype, desc: Gpu.Pipeline.GraphicsDesc) error{FormatNotSupported}!void {
    const color_attachments = descriptor.colorAttachments();
    for (desc.color_formats, 0..) |color_format, index| {
        const attachment = color_attachments.objectAtIndexedSubscript(index);
        attachment.setPixelFormat(format.toMetalColor(color_format) orelse return error.FormatNotSupported);
        if (desc.blend) |blend| {
            attachment.setBlendingEnabled(true);
            attachment.setSourceRgbBlendFactor(toMetalBlendFactor(blend.src_color));
            attachment.setDestinationRgbBlendFactor(toMetalBlendFactor(blend.dst_color));
            attachment.setRgbBlendOperation(toMetalBlendOperation(blend.color_op));
            attachment.setSourceAlphaBlendFactor(toMetalBlendFactor(blend.src_alpha));
            attachment.setDestinationAlphaBlendFactor(toMetalBlendFactor(blend.dst_alpha));
            attachment.setAlphaBlendOperation(toMetalBlendOperation(blend.alpha_op));
        }
    }
    descriptor.setRasterSampleCount(desc.samples.count());
    descriptor.setAlphaToCoverageEnabled(desc.alpha_to_coverage);
    if (desc.depth_format) |depth_format| {
        descriptor.setDepthAttachmentPixelFormat(format.toMetalDepth(depth_format) orelse return error.FormatNotSupported);
    }
}

pub fn destroy(self: *const Pipeline) void {
    self.depth_stencil.release();
    self.state.release();
}

/// `msl` compiled, its one entry point (`Gpu.Pipeline.msl_entry_point`). A +1 reference.
pub fn compileFunction(device: *metal.Device, msl: [:0]const u8) error{Unexpected}!*metal.Function {
    const options = metal.CompileOptions.new();
    defer options.release();
    options.setLanguageVersion(.version3_0);
    const library = device.newLibraryWithSourceOptions(@as([]const u8, msl), options) catch {
        logLastError("a shader did not compile");
        return error.Unexpected;
    };
    defer library.release();
    return library.newFunctionWithName(@as([]const u8, Gpu.Pipeline.msl_entry_point)) orelse {
        log.warn("a shader has no entry point named {s}", .{Gpu.Pipeline.msl_entry_point});
        return error.Unexpected;
    };
}

pub fn logLastError(what: []const u8) void {
    const message = if (objc.lastError(foundation.Error)) |err| objc.stringSlice(err.localizedDescription()) else "no message";
    log.warn("{s}: {s}", .{ what, message });
}

/// Where a stage's function binds its tables and its constants: a buffer named for a table is the
/// tables; any other buffer short of the vertex buffers is the constants.
pub fn readStage(bindings: *foundation.Array) Stage {
    var stage: Stage = .{};
    for (0..bindings.count()) |position| {
        const binding = objc.cast(metal.Binding, bindings.objectAtIndex(position)) orelse continue;
        if (binding.type() != .buffer) continue;
        const index = binding.index();
        if (index == GlobalTables.textures_index or index == GlobalTables.samplers_index) {
            if (std.mem.startsWith(u8, objc.stringSlice(binding.name()), "spvDescriptorSet")) {
                stage.reads_tables = true;
                continue;
            }
        }
        if (index >= vertex_buffer_index) continue;
        stage.constants_index = @intCast(index);
    }
    return stage;
}

fn toMetalBlendFactor(factor: Gpu.Pipeline.BlendFactor) metal.BlendFactor {
    return switch (factor) {
        .zero => .zero,
        .one => .one,
        .src_color => .source_color,
        .one_minus_src_color => .one_minus_source_color,
        .dst_color => .destination_color,
        .one_minus_dst_color => .one_minus_destination_color,
        .src_alpha => .source_alpha,
        .one_minus_src_alpha => .one_minus_source_alpha,
        .dst_alpha => .destination_alpha,
        .one_minus_dst_alpha => .one_minus_destination_alpha,
        .src_alpha_saturate => .source_alpha_saturated,
    };
}

fn toMetalBlendOperation(operation: Gpu.Pipeline.BlendOp) metal.BlendOperation {
    return switch (operation) {
        .add => .add,
        .subtract => .subtract_,
        .reverse_subtract => .reverse_subtract,
        .min => .min,
        .max => .max,
    };
}

fn toMetalCompare(compare: Gpu.Pipeline.CompareOp) metal.CompareFunction {
    return switch (compare) {
        .never => .never,
        .less => .less,
        .equal => .equal,
        .less_or_equal => .less_equal,
        .greater => .greater,
        .not_equal => .not_equal,
        .greater_or_equal => .greater_equal,
        .always => .always,
    };
}

fn toMetalVertexFormat(data_type: Gpu.Pipeline.VertexDataType) metal.VertexFormat {
    return switch (data_type) {
        .float => .float,
        .float2 => .float2,
        .float3 => .float3,
        .float4 => .float4,
        .int => .int,
        .int2 => .int2,
        .int3 => .int3,
        .int4 => .int4,
        .uint => .u_int,
        .uint2 => .u_int2,
        .uint3 => .u_int3,
        .uint4 => .u_int4,
        .unorm8 => .u_char_normalized,
        .unorm8x2 => .u_char2_normalized,
        .unorm8x3 => .u_char3_normalized,
        .unorm8x4 => .u_char4_normalized,
        .snorm8 => .char_normalized,
        .snorm8x2 => .char2_normalized,
        .snorm8x3 => .char3_normalized,
        .snorm8x4 => .char4_normalized,
        .unorm16 => .u_short_normalized,
        .unorm16x2 => .u_short2_normalized,
        .unorm16x3 => .u_short3_normalized,
        .unorm16x4 => .u_short4_normalized,
        .snorm16 => .short_normalized,
        .snorm16x2 => .short2_normalized,
        .snorm16x3 => .short3_normalized,
        .snorm16x4 => .short4_normalized,
    };
}
