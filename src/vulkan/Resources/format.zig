const std = @import("std");
const vk = @import("vulkan");
const engine_core = @import("core");

const log = std.log.scoped(.vulkan_format);
pub const Format = engine_core.Gpu.Format;
const VertexDataType = engine_core.Gpu.Pipeline.VertexDataType;

comptime {
    @setEvalBranchQuota(100_000);
    validateFormatEnum(Format.Color);
    validateFormatEnum(Format.Depth);
    validateFormatEnum(Format.Stencil);
    validateFormatEnum(Format.DepthStencil);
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

pub fn vertexDataTypeToFormat(data_type: VertexDataType) vk.Format {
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
    };
}

pub fn attachmentAspectMask(format: Format) vk.ImageAspectFlags {
    return switch (format) {
        .color => .{ .color = true },
        .depth => .{ .depth = true },
        .stencil => .{ .stencil = true },
        .depth_stencil => .{ .depth = true, .stencil = true },
    };
}

/// An attachment format in either direction. `attachmentFromVulkan` has to try each kind in turn
/// because a `vk.Format` carries no tag; this way round the tag is already there.
pub fn attachmentToVulkan(format: Format) vk.Format {
    return switch (format) {
        inline else => |kind_format| toVulkan(kind_format),
    };
}

pub fn attachmentFromVulkan(format: vk.Format) !Format {
    return attachmentFromVulkanMaybe(format) orelse {
        log.err("Unsupported Vulkan attachment format: {}", .{format});
        return error.UnsupportedFormat;
    };
}

fn attachmentFromVulkanMaybe(format: vk.Format) ?Format {
    if (fromVulkanMaybe(Format.Color, format)) |color| return .{ .color = color };
    if (fromVulkanMaybe(Format.Depth, format)) |depth| return .{ .depth = depth };
    if (fromVulkanMaybe(Format.Stencil, format)) |stencil| return .{ .stencil = stencil };
    if (fromVulkanMaybe(Format.DepthStencil, format)) |depth_stencil| return .{ .depth_stencil = depth_stencil };
    return null;
}

/// Which aspects an image of `format` has — colour, depth, stencil, or depth and stencil — for its
/// views, its barriers and the attachment slots it fills. **The one place a format's aspects are
/// answered**: the render pass kept its own list of which depth formats carry stencil, and images
/// their own wrapper over this file's. A format this backend has no name for is colour.
pub fn aspectMask(format: vk.Format) vk.ImageAspectFlags {
    const known = attachmentFromVulkanMaybe(format) orelse return .{ .color = true };
    return attachmentAspectMask(known);
}

/// Bytes per texel of an uncompressed colour format — what a staged copy sizes its buffer by.
pub fn texelSize(format: Format.Color) !usize {
    return switch (format) {
        .r8_unorm, .r8_snorm, .r8_uscaled, .r8_sscaled, .r8_uint, .r8_sint, .r8_srgb => 1,
        .r8g8_unorm, .r8g8_snorm, .r8g8_uscaled, .r8g8_sscaled, .r8g8_uint, .r8g8_sint, .r8g8_srgb => 2,
        .r8g8b8_unorm,
        .r8g8b8_snorm,
        .r8g8b8_uscaled,
        .r8g8b8_sscaled,
        .r8g8b8_uint,
        .r8g8b8_sint,
        .r8g8b8_srgb,
        .b8g8r8_unorm,
        .b8g8r8_snorm,
        .b8g8r8_uscaled,
        .b8g8r8_sscaled,
        .b8g8r8_uint,
        .b8g8r8_sint,
        .b8g8r8_srgb,
        => 3,
        .r8g8b8a8_unorm,
        .r8g8b8a8_snorm,
        .r8g8b8a8_uscaled,
        .r8g8b8a8_sscaled,
        .r8g8b8a8_uint,
        .r8g8b8a8_sint,
        .r8g8b8a8_srgb,
        .b8g8r8a8_unorm,
        .b8g8r8a8_snorm,
        .b8g8r8a8_uscaled,
        .b8g8r8a8_sscaled,
        .b8g8r8a8_uint,
        .b8g8r8a8_sint,
        .b8g8r8a8_srgb,
        .a8b8g8r8_unorm_pack32,
        .a8b8g8r8_snorm_pack32,
        .a8b8g8r8_uscaled_pack32,
        .a8b8g8r8_sscaled_pack32,
        .a8b8g8r8_uint_pack32,
        .a8b8g8r8_sint_pack32,
        .a8b8g8r8_srgb_pack32,
        => 4,
        .r16_unorm, .r16_snorm, .r16_uscaled, .r16_sscaled, .r16_uint, .r16_sint, .r16_sfloat => 2,
        .r16g16_unorm, .r16g16_snorm, .r16g16_uscaled, .r16g16_sscaled, .r16g16_uint, .r16g16_sint, .r16g16_sfloat => 4,
        .r16g16b16_unorm, .r16g16b16_snorm, .r16g16b16_uscaled, .r16g16b16_sscaled, .r16g16b16_uint, .r16g16b16_sint, .r16g16b16_sfloat => 6,
        .r16g16b16a16_unorm, .r16g16b16a16_snorm, .r16g16b16a16_uscaled, .r16g16b16a16_sscaled, .r16g16b16a16_uint, .r16g16b16a16_sint, .r16g16b16a16_sfloat => 8,
        .r32_uint, .r32_sint, .r32_sfloat => 4,
        .r32g32_uint, .r32g32_sint, .r32g32_sfloat => 8,
        .r32g32b32_uint, .r32g32b32_sint, .r32g32b32_sfloat => 12,
        .r32g32b32a32_uint, .r32g32b32a32_sint, .r32g32b32a32_sfloat => 16,
        else => error.UnsupportedTextureUploadFormat,
    };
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
    for (std.meta.fieldNames(T)) |name| {
        // `@hasField`, not `stringToEnum`: the latter builds a comptime string map over all of
        // `vk.Format` just to answer "does this name exist", which exceeds the eval quota.
        if (!@hasField(vk.Format, name)) {
            @compileError("No matching Vulkan format for " ++ @typeName(T) ++ "." ++ name);
        }
    }
}

test "a format's aspects: stencil alone, depth and stencil both, colour for the rest" {
    const expectEqual = std.testing.expectEqual;
    try expectEqual(vk.ImageAspectFlags{ .stencil = true }, aspectMask(.s8_uint));
    try expectEqual(vk.ImageAspectFlags{ .depth = true, .stencil = true }, aspectMask(.d24_unorm_s8_uint));
    try expectEqual(vk.ImageAspectFlags{ .depth = true }, aspectMask(.d32_sfloat));
    try expectEqual(vk.ImageAspectFlags{ .color = true }, aspectMask(.r8g8b8a8_srgb));
}
