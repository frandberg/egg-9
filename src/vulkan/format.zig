const std = @import("std");
const vk = @import("vulkan");
const engine = @import("engine");

const log = std.log.scoped(.vulkan_format);
pub const Format = engine.Graphics.format;
const ShaderDataType = engine.Graphics.ShaderDataType;

comptime {
    @setEvalBranchQuota(100_000);
    validateFormatEnum(Format.Color);
    validateFormatEnum(Format.Depth);
    validateFormatEnum(Format.Stencil);
    validateFormatEnum(Format.DepthStencil);
    validateShaderDataTypeFormats();
}

pub fn toVulkanColor(format: Format.Color) vk.Format {
    return toVulkan(format);
}

pub fn fromVulkanColor(format: vk.Format) !Format.Color {
    return try fromVulkan(Format.Color, format);
}

pub fn toVulkanDepth(format: Format.Depth) vk.Format {
    return toVulkan(format);
}

pub fn fromVulkanDepth(format: vk.Format) !Format.Depth {
    return try fromVulkan(Format.Depth, format);
}

pub fn toVulkanStencil(format: Format.Stencil) vk.Format {
    return toVulkan(format);
}

pub fn fromVulkanStencil(format: vk.Format) !Format.Stencil {
    return try fromVulkan(Format.Stencil, format);
}

pub fn toVulkanDepthStencil(format: Format.DepthStencil) vk.Format {
    return toVulkan(format);
}

pub fn fromVulkanDepthStencil(format: vk.Format) !Format.DepthStencil {
    return try fromVulkan(Format.DepthStencil, format);
}

pub fn shaderDataTypeToFormat(data_type: ShaderDataType) !vk.Format {
    return switch (data_type) {
        .float => .r32_sfloat,
        .float2 => .r32g32_sfloat,
        .float3 => .r32g32b32_sfloat,
        .float4 => .r32g32b32a32_sfloat,

        .int => .r32_sint,
        .int2 => .r32g32_sint,
        .int3 => .r32g32b32_sint,
        .int4 => .r32g32b32a32_sint,

        .uint => .r32_uint,
        .uint2 => .r32g32_uint,
        .uint3 => .r32g32b32_uint,
        .uint4 => .r32g32b32a32_uint,

        .unorm8 => .r8_unorm,
        .unorm8x2 => .r8g8_unorm,
        .unorm8x3 => .r8g8b8_unorm,
        .unorm8x4 => .r8g8b8a8_unorm,
        .snorm8 => .r8_snorm,
        .snorm8x2 => .r8g8_snorm,
        .snorm8x3 => .r8g8b8_snorm,
        .snorm8x4 => .r8g8b8a8_snorm,

        .unorm16 => .r16_unorm,
        .unorm16x2 => .r16g16_unorm,
        .unorm16x3 => .r16g16b16_unorm,
        .unorm16x4 => .r16g16b16a16_unorm,
        .snorm16 => .r16_snorm,
        .snorm16x2 => .r16g16_snorm,
        .snorm16x3 => .r16g16b16_snorm,
        .snorm16x4 => .r16g16b16a16_snorm,

        .mat2, .mat3, .mat4 => error.MatrixDataTypeHasNoSingleFormat,
    };
}

pub fn attachmentAspectMask(format: Format.Attachment) vk.ImageAspectFlags {
    return switch (format) {
        .color => .{ .color_bit = true },
        .depth => .{ .depth_bit = true },
        .stencil => .{ .stencil_bit = true },
        .depth_stencil => .{ .depth_bit = true, .stencil_bit = true },
    };
}

pub fn attachmentFromVulkan(format: vk.Format) !Format.Attachment {
    if (fromVulkanMaybe(Format.Color, format)) |color| return .{ .color = color };
    if (fromVulkanMaybe(Format.Depth, format)) |depth| return .{ .depth = depth };
    if (fromVulkanMaybe(Format.Stencil, format)) |stencil| return .{ .stencil = stencil };
    if (fromVulkanMaybe(Format.DepthStencil, format)) |depth_stencil| return .{ .depth_stencil = depth_stencil };

    log.err("Unsupported Vulkan attachment format: {}", .{format});
    return error.UnsupportedFormat;
}

fn toVulkan(format: anytype) vk.Format {
    return std.meta.stringToEnum(vk.Format, @tagName(format)).?;
}

fn fromVulkan(comptime T: type, format: vk.Format) !T {
    return fromVulkanMaybe(T, format) orelse {
        log.err("Vulkan format {} is not supported as {s}", .{ format, @typeName(T) });
        return error.UnsupportedFormat;
    };
}

fn fromVulkanMaybe(comptime T: type, format: vk.Format) ?T {
    return std.meta.stringToEnum(T, @tagName(format));
}

fn validateFormatEnum(comptime T: type) void {
    for (std.meta.fields(T)) |field| {
        if (std.meta.stringToEnum(vk.Format, field.name) == null) {
            @compileError("No matching Vulkan format for " ++ @typeName(T) ++ "." ++ field.name);
        }
    }
}

fn validateShaderDataTypeFormats() void {
    for (std.meta.fields(ShaderDataType)) |field| {
        const data_type = @field(ShaderDataType, field.name);
        if (ShaderDataType.matrixColumnDataType(data_type) == null) {
            _ = shaderDataTypeToFormat(data_type) catch |err| @compileError("No matching Vulkan format for ShaderDataType." ++ field.name ++ ": " ++ @errorName(err));
        }
    }
}
