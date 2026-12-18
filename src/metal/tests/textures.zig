//! Texture uploads against a real device: a mip chain written in one write, one copy per level, the
//! staging offsets a copy requires, and BC7's rows of blocks.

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
        try std.testing.expectEqual(level.size.height, level.rows);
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

    // A copy's offset must be a whole number of texels; a staging buffer's contents start aligned far
    // beyond that, so the address shows the offset's alignment.
    for (write.levels.constSlice()) |level| try std.testing.expectEqual(@as(usize, 0), @intFromPtr(level.bytes.ptr) % 4);
    for (write.levels.constSlice()) |level| @memset(level.bytes, 0xff);
    try gpu.endTextureWrite(write);
    try upload(gpu);
}

test "a one-byte chain is staged tight, each level one byte a texel" {
    // A font's distance page: `r8_unorm`, one byte a texel, so the 7×3 level is 21 bytes — a copy needs
    // only whole texels, so each level follows the last with nothing between.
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
        if (index > 0) {
            const before = write.levels.constSlice()[index - 1].bytes;
            try std.testing.expectEqual(@intFromPtr(before.ptr) + before.len, @intFromPtr(level.bytes.ptr));
        }
        @memset(level.bytes, @intCast(index * 60));
    }
    try gpu.endTextureWrite(write);
    try upload(gpu);
}

test "a chain longer than the texture's, or of no levels, is refused by name" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const size: @import("math").Size2Du = .{ .width = 8, .height = 8 };

    try std.testing.expectError(error.MipLevelsInvalid, gpu.createTexture(.{ .size = size, .format = .r8g8b8a8_unorm, .mip_levels = 5 }));

    const texture = try gpu.createTexture(.{ .size = size, .format = .r8g8b8a8_unorm, .mip_levels = 2 });
    defer gpu.destroyTexture(texture);
    try std.testing.expectError(error.MipLevelsInvalid, gpu.beginTextureWrite(texture, .{ .chain = .{ .levels = 3 } }));
    try std.testing.expectError(error.MipLevelsInvalid, gpu.beginTextureWrite(texture, .{ .chain = .{ .levels = 0 } }));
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

    // After the first, a second copy on the transfer queue could not be ordered against the frames
    // sampling it.
    try std.testing.expectError(error.TextureAlreadyWritten, gpu.beginTextureWrite(texture, .{ .region = .{ .size = size } }));
}

test "a texture or upload of no pixels, past the texture, or with rows shorter than a row, is refused" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const size: @import("math").Size2Du = .{ .width = 4, .height = 4 };

    try std.testing.expectError(error.TextureSizeInvalid, gpu.createTexture(.{ .size = .{ .width = 0, .height = 4 }, .format = .r8g8b8a8_unorm }));

    const texture = try gpu.createTexture(.{ .size = size, .format = .r8g8b8a8_unorm });
    defer gpu.destroyTexture(texture);
    try std.testing.expectError(error.TextureUploadSizeInvalid, gpu.beginTextureWrite(texture, .{ .region = .{ .size = .{ .width = 4, .height = 0 } } }));
    try std.testing.expectError(error.UploadOutOfBounds, gpu.beginTextureWrite(texture, .{ .region = .{ .size = .{ .width = 5, .height = 4 } } }));
    // Four texels of four bytes: a row is 16 bytes, and a pitch must hold one and be whole texels.
    try std.testing.expectError(error.TextureRowPitchInvalid, gpu.beginTextureWrite(texture, .{ .region = .{ .size = size, .bytes_per_row = 12 } }));
    try std.testing.expectError(error.TextureRowPitchInvalid, gpu.beginTextureWrite(texture, .{ .region = .{ .size = size, .bytes_per_row = 18 } }));
}

test "a BC7 chain is written in rows of blocks, a level's edge rounded up to whole blocks" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    // Every Apple-silicon Mac samples BC, so a device that does not is no device this backend starts on.
    try std.testing.expect(backend.device.device.supportsBcTextureCompression());

    // 6×5, three levels: 2×2 blocks, then 3×2 and 1×1 in one block each.
    const size: @import("math").Size2Du = .{ .width = 6, .height = 5 };
    const texture = try gpu.createTexture(.{ .size = size, .format = .bc7_srgb_block, .mip_levels = 3 });
    defer gpu.destroyTexture(texture);
    const write = try gpu.beginTextureWrite(texture, .{ .chain = .{ .levels = 3 } });
    errdefer gpu.cancelTextureWrite(write);
    const rows = [_]u32{ 2, 1, 1 };
    const pitches = [_]usize{ 32, 16, 16 };
    for (write.levels.constSlice(), rows, pitches, 0..) |level, want_rows, want_pitch, index| {
        try std.testing.expectEqual(Gpu.Texture.computeLevelSize(size, @intCast(index)), level.size);
        try std.testing.expectEqual(want_rows, level.rows);
        try std.testing.expectEqual(want_pitch, level.bytes_per_row);
        try std.testing.expectEqual(level.bytes_per_row * level.rows, level.bytes.len);
        @memset(level.bytes, 0);
    }
    try gpu.endTextureWrite(write);
    try upload(gpu);
}

test "a BC region of part of a block is refused by name" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    // Every color format Metal makes has blocks the uploads know, so one they do not
    // (`error.TextureUploadFormatUnsupported`) is `gpu_parts.texture_upload`'s to provoke.
    const bc7 = try gpu.createTexture(.{ .size = .{ .width = 8, .height = 8 }, .format = .bc7_unorm_block });
    defer gpu.destroyTexture(bc7);
    try std.testing.expectError(error.TextureUploadSizeInvalid, gpu.beginTextureWrite(bc7, .{ .region = .{ .size = .{ .width = 6, .height = 8 } } }));
}
