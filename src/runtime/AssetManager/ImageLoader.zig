const std = @import("std");
const math = @import("math");
const zigimg = @import("zigimg");

pub const DecodedImage = struct {
    size_value: math.Size2Du,
    pixels_rgba: []u8,

    pub fn deinit(self: *DecodedImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels_rgba);
    }

    pub fn size(self: *const DecodedImage) math.Size2Du {
        return self.size_value;
    }

    pub fn rgbaBytes(self: *const DecodedImage) []const u8 {
        return self.pixels_rgba;
    }
};

pub fn loadRgba8(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !DecodedImage {
    var read_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    var image = try zigimg.Image.fromFilePath(allocator, io, path, read_buffer[0..]);
    defer image.deinit(allocator);

    const size = math.Size2Du{
        .width = @intCast(image.width),
        .height = @intCast(image.height),
    };
    const pixel_count = image.width * image.height;
    const pixels_rgba = try allocator.alloc(u8, pixel_count * 4);
    errdefer allocator.free(pixels_rgba);

    var color_it = image.iterator();
    var pixel_index: usize = 0;
    while (color_it.next()) |color| : (pixel_index += 1) {
        const out = pixels_rgba[pixel_index * 4 ..][0..4];
        out[0] = floatChannelToByte(color.r);
        out[1] = floatChannelToByte(color.g);
        out[2] = floatChannelToByte(color.b);
        out[3] = floatChannelToByte(color.a);
    }

    return .{
        .size_value = size,
        .pixels_rgba = pixels_rgba,
    };
}

fn floatChannelToByte(value: f32) u8 {
    const clamped = @min(@max(value, 0.0), 1.0);
    return @intFromFloat(clamped * 255.0);
}
