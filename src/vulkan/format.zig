const std = @import("std");
const vk = @import("vulkan");
const engine = @import("engine");

const log = std.log.scoped(.vulkan_format);
pub const Format = engine.Graphics.Format;

pub fn toVulkan(format: Format) vk.Format {
    return switch (format) {
        .r8g8b8a8_unorm => .r8g8b8a8_unorm,
        .b8g8r8a8_unorm => .b8g8r8a8_unorm,
        .r8g8b8a8_srgb => .r8g8b8a8_srgb,
        .b8g8r8a8_srgb => .b8g8r8a8_srgb,
        .d16_unorm => .d16_unorm,
        .d24_unorm_s8_uint => .d24_unorm_s8_uint,
        .d32_sfloat => .d32_sfloat,
        .d32_sfloat_s8_uint => .d32_sfloat_s8_uint,
        .s8_uint => .s8_uint,
    };
}

pub fn fromVulkan(format: vk.Format) !Format {
    return switch (format) {
        .r8g8b8a8_unorm => .r8g8b8a8_unorm,
        .b8g8r8a8_unorm => .b8g8r8a8_unorm,
        .r8g8b8a8_srgb => .r8g8b8a8_srgb,
        .b8g8r8a8_srgb => .b8g8r8a8_srgb,
        .d16_unorm => .d16_unorm,
        .d24_unorm_s8_uint => .d24_unorm_s8_uint,
        .d32_sfloat => .d32_sfloat,
        .d32_sfloat_s8_uint => .d32_sfloat_s8_uint,
        .s8_uint => .s8_uint,
        else => blk: {
            log.err("Unsupported vulkan format: {}", .{format});
            break :blk error.UnsupportedFormat;
        },
    };
}
