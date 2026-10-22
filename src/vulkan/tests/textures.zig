//! Texture uploads against a real device: a mip chain written in one write, one copy region per
//! level, and the staging offsets a copy region requires. Validation errors fail these tests for free
//! (root `CLAUDE.md`, Testing), so a legal upload is also one the validation layer accepted.

const std = @import("std");
const harness = @import("harness.zig");
const Gpu = @import("core").Gpu;

fn upload(gpu: Gpu.Context) !void {
    const ticket = gpu.pendingUploadTicket();
    try gpu.waitForUploads(ticket);
}

test "a mip chain is written in one write, each level its own size" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const size: @import("math").Size2Du = .{ .width = 16, .height = 4 };
    const levels = Gpu.Texture.countLevels(size);
    try std.testing.expectEqual(@as(u32, 5), levels);

    const texture = try gpu.createTexture(.{ .size = size, .format = .r8g8b8a8_srgb, .mip_levels = levels });
    defer gpu.destroyTexture(texture);
    const write = try gpu.beginTextureWrite(texture, .{ .chain = .{ .levels = levels } });
    errdefer gpu.cancelTextureWrite(write);

    try std.testing.expectEqual(@as(usize, levels), write.levels.len);
    for (write.levels.constSlice(), 0..) |level, index| {
        try std.testing.expectEqual(Gpu.Texture.computeLevelSize(size, @intCast(index)), level.size);
        try std.testing.expectEqual(@as(usize, level.size.width) * 4, level.bytes_per_row);
        try std.testing.expectEqual(level.bytes_per_row * level.size.height, level.bytes.len);
        @memset(level.bytes, @intCast(index * 40));
    }
    try gpu.endTextureWrite(write);
    try upload(gpu);
}

test "a texture's rows start aligned in staging, whatever a buffer write before it took" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    // Three bytes leave the staging page's next free byte at an odd offset.
    const buffer = try gpu.createStaticBuffer(.vertex, 3);
    defer gpu.destroyBuffer(buffer);
    try gpu.uploadBufferSlice(u8, buffer, 0, &.{ 1, 2, 3 });

    const size: @import("math").Size2Du = .{ .width = 2, .height = 2 };
    const texture = try gpu.createTexture(.{ .size = size, .format = .r8g8b8a8_unorm, .mip_levels = 2 });
    defer gpu.destroyTexture(texture);
    const write = try gpu.beginTextureWrite(texture, .{ .chain = .{ .levels = 2 } });
    errdefer gpu.cancelTextureWrite(write);

    // A copy region's offset must be a multiple of the texel size, and of 4 on a transfer-only queue.
    // A page's mapping starts aligned far beyond that, so the address shows the offset's alignment.
    for (write.levels.constSlice()) |level| try std.testing.expectEqual(@as(usize, 0), @intFromPtr(level.bytes.ptr) % 4);
    for (write.levels.constSlice()) |level| @memset(level.bytes, 0xff);
    try gpu.endTextureWrite(write);
    try upload(gpu);
}

test "a one-byte chain is staged aligned and tight, each level one byte a texel" {
    // A font's distance page: `r8_unorm`, one byte a texel, so the 7×3 level is 21 bytes and every
    // level after the first starts at an offset no four-byte rule would land on by accident.
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const size: @import("math").Size2Du = .{ .width = 7, .height = 3 };
    const levels = Gpu.Texture.countLevels(size);

    const texture = try gpu.createTexture(.{ .size = size, .format = .r8_unorm, .mip_levels = levels });
    defer gpu.destroyTexture(texture);
    const write = try gpu.beginTextureWrite(texture, .{ .chain = .{ .levels = levels } });
    errdefer gpu.cancelTextureWrite(write);

    for (write.levels.constSlice(), 0..) |level, index| {
        try std.testing.expectEqual(Gpu.Texture.computeLevelSize(size, @intCast(index)), level.size);
        try std.testing.expectEqual(@as(usize, level.size.width), level.bytes_per_row);
        try std.testing.expectEqual(@as(usize, 0), @intFromPtr(level.bytes.ptr) % 4);
        @memset(level.bytes, @intCast(index * 60));
    }
    try gpu.endTextureWrite(write);
    try upload(gpu);
}

test "a chain longer than the texture's, or of no levels, is refused by name" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const size: @import("math").Size2Du = .{ .width = 8, .height = 8 };

    try std.testing.expectError(error.InvalidMipLevels, gpu.createTexture(.{ .size = size, .format = .r8g8b8a8_unorm, .mip_levels = 5 }));

    const texture = try gpu.createTexture(.{ .size = size, .format = .r8g8b8a8_unorm, .mip_levels = 2 });
    defer gpu.destroyTexture(texture);
    try std.testing.expectError(error.InvalidMipLevels, gpu.beginTextureWrite(texture, .{ .chain = .{ .levels = 3 } }));
    try std.testing.expectError(error.InvalidMipLevels, gpu.beginTextureWrite(texture, .{ .chain = .{ .levels = 0 } }));
}

test "a texture is written once, and a second write is refused by name" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const size: @import("math").Size2Du = .{ .width = 2, .height = 2 };

    const texture = try gpu.createTexture(.{ .size = size, .format = .r8g8b8a8_unorm });
    defer gpu.destroyTexture(texture);

    // Two writes begun together would both copy into it.
    const write = try gpu.beginTextureWrite(texture, .{ .region = .{ .size = size } });
    errdefer gpu.cancelTextureWrite(write);
    try std.testing.expectError(error.TextureAlreadyWritten, gpu.beginTextureWrite(texture, .{ .region = .{ .size = size } }));
    @memset(write.levels.constSlice()[0].bytes, 0x80);
    try gpu.endTextureWrite(write);
    try upload(gpu);

    // After the first, a second would transition a texture frames may be sampling, on a queue that
    // cannot name their stages.
    try std.testing.expectError(error.TextureAlreadyWritten, gpu.beginTextureWrite(texture, .{ .region = .{ .size = size } }));
}
