const std = @import("std");
const vk = @import("vulkan");
const engine = @import("engine");

const log = std.log.scoped(.vulkan_format);
pub const Format = engine.Graphics.format;

comptime {
    @setEvalBranchQuota(100_000);
    validateFormatEnum(Format.Color);
    validateFormatEnum(Format.Depth);
    validateFormatEnum(Format.Stencil);
    validateFormatEnum(Format.DepthStencil);
    validateVertexFormatEnum();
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

pub fn toVulkanVertex(format: Format.Vertex) vk.Format {
    return switch (format) {
        .unorm8 => .r8_unorm,
        .unorm8x2 => .r8g8_unorm,
        .unorm8x3 => .r8g8b8_unorm,
        .unorm8x4 => .r8g8b8a8_unorm,
        .snorm8 => .r8_snorm,
        .snorm8x2 => .r8g8_snorm,
        .snorm8x3 => .r8g8b8_snorm,
        .snorm8x4 => .r8g8b8a8_snorm,
        .uscaled8 => .r8_uscaled,
        .uscaled8x2 => .r8g8_uscaled,
        .uscaled8x3 => .r8g8b8_uscaled,
        .uscaled8x4 => .r8g8b8a8_uscaled,
        .sscaled8 => .r8_sscaled,
        .sscaled8x2 => .r8g8_sscaled,
        .sscaled8x3 => .r8g8b8_sscaled,
        .sscaled8x4 => .r8g8b8a8_sscaled,
        .uint8 => .r8_uint,
        .uint8x2 => .r8g8_uint,
        .uint8x3 => .r8g8b8_uint,
        .uint8x4 => .r8g8b8a8_uint,
        .sint8 => .r8_sint,
        .sint8x2 => .r8g8_sint,
        .sint8x3 => .r8g8b8_sint,
        .sint8x4 => .r8g8b8a8_sint,

        .unorm16 => .r16_unorm,
        .unorm16x2 => .r16g16_unorm,
        .unorm16x3 => .r16g16b16_unorm,
        .unorm16x4 => .r16g16b16a16_unorm,
        .snorm16 => .r16_snorm,
        .snorm16x2 => .r16g16_snorm,
        .snorm16x3 => .r16g16b16_snorm,
        .snorm16x4 => .r16g16b16a16_snorm,
        .uscaled16 => .r16_uscaled,
        .uscaled16x2 => .r16g16_uscaled,
        .uscaled16x3 => .r16g16b16_uscaled,
        .uscaled16x4 => .r16g16b16a16_uscaled,
        .sscaled16 => .r16_sscaled,
        .sscaled16x2 => .r16g16_sscaled,
        .sscaled16x3 => .r16g16b16_sscaled,
        .sscaled16x4 => .r16g16b16a16_sscaled,
        .uint16 => .r16_uint,
        .uint16x2 => .r16g16_uint,
        .uint16x3 => .r16g16b16_uint,
        .uint16x4 => .r16g16b16a16_uint,
        .sint16 => .r16_sint,
        .sint16x2 => .r16g16_sint,
        .sint16x3 => .r16g16b16_sint,
        .sint16x4 => .r16g16b16a16_sint,
        .f16 => .r16_sfloat,
        .f16x2 => .r16g16_sfloat,
        .f16x3 => .r16g16b16_sfloat,
        .f16x4 => .r16g16b16a16_sfloat,

        .uint32 => .r32_uint,
        .uint32x2 => .r32g32_uint,
        .uint32x3 => .r32g32b32_uint,
        .uint32x4 => .r32g32b32a32_uint,
        .sint32 => .r32_sint,
        .sint32x2 => .r32g32_sint,
        .sint32x3 => .r32g32b32_sint,
        .sint32x4 => .r32g32b32a32_sint,
        .f32 => .r32_sfloat,
        .f32x2 => .r32g32_sfloat,
        .f32x3 => .r32g32b32_sfloat,
        .f32x4 => .r32g32b32a32_sfloat,

        .uint64 => .r64_uint,
        .uint64x2 => .r64g64_uint,
        .uint64x3 => .r64g64b64_uint,
        .uint64x4 => .r64g64b64a64_uint,
        .sint64 => .r64_sint,
        .sint64x2 => .r64g64_sint,
        .sint64x3 => .r64g64b64_sint,
        .sint64x4 => .r64g64b64a64_sint,
        .f64 => .r64_sfloat,
        .f64x2 => .r64g64_sfloat,
        .f64x3 => .r64g64b64_sfloat,
        .f64x4 => .r64g64b64a64_sfloat,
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

fn validateVertexFormatEnum() void {
    for (std.meta.fields(Format.Vertex)) |field| {
        _ = toVulkanVertex(@field(Format.Vertex, field.name));
    }
}
