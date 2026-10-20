const std = @import("std");
const math = @import("math");
const zigimg = @import("zigimg");

/// A decoded image, tight rows, top row first: four bytes a texel (`loadRgba8`) or one (`loadR8`).
pub const DecodedImage = struct {
    size_value: math.Size2Du,
    pixels: []u8,
    texel_bytes: u8,

    pub fn deinit(self: *DecodedImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }

    pub fn size(self: *const DecodedImage) math.Size2Du {
        return self.size_value;
    }

    pub fn bytes(self: *const DecodedImage) []const u8 {
        return self.pixels;
    }
};

pub fn loadRgba8(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !DecodedImage {
    return load(allocator, io, path, 4);
}

/// One channel — the red, which a grayscale image's every channel is: a font's distance-field page.
pub fn loadR8(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !DecodedImage {
    return load(allocator, io, path, 1);
}

fn load(allocator: std.mem.Allocator, io: std.Io, path: []const u8, comptime texel_bytes: u8) !DecodedImage {
    var read_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    var image = try zigimg.Image.fromFilePath(allocator, io, path, read_buffer[0..]);
    defer image.deinit(allocator);

    const size = math.Size2Du{
        .width = @intCast(image.width),
        .height = @intCast(image.height),
    };
    const pixel_count = image.width * image.height;
    const pixels = try allocator.alloc(u8, pixel_count * texel_bytes);
    errdefer allocator.free(pixels);

    var color_it = image.iterator();
    var pixel_index: usize = 0;
    while (color_it.next()) |color| : (pixel_index += 1) {
        const out = pixels[pixel_index * texel_bytes ..][0..texel_bytes];
        const channels = [4]f32{ color.r, color.g, color.b, color.a };
        for (out, channels[0..texel_bytes]) |*byte, channel| byte.* = floatChannelToByte(channel);
    }

    return .{
        .size_value = size,
        .pixels = pixels,
        .texel_bytes = texel_bytes,
    };
}

fn floatChannelToByte(value: f32) u8 {
    const clamped = @min(@max(value, 0.0), 1.0);
    return @intFromFloat(clamped * 255.0);
}
