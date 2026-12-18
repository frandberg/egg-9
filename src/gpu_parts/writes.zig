//! The writes a backend has begun and not yet ended or canceled, behind the handles a `WriteDesc`
//! carries, and the region rule every write keeps.

const std = @import("std");
const core = @import("core");
const utils = @import("utils");

const Gpu = core.Gpu;

/// What a write's handle refuses: one never issued, one spent, or one of another kind.
pub const HandleError = error{ HandleInvalid, HandleStale, WriteKindInvalid };

/// A write begun: in place into a buffer's mapped bytes, or into `Staging` a transfer copies from —
/// into a buffer, or into a texture as `TextureWrite` lays it out.
pub fn Write(comptime Staging: type, comptime TextureWrite: type) type {
    return union(enum) {
        mapped_buffer: Gpu.Buffer.Handle,
        staged_buffer: struct {
            buffer_handle: Gpu.Buffer.Handle,
            offset: u64,
            staging: Staging,
        },
        staged_texture: struct {
            texture_handle: Gpu.Texture.Handle,
            write: TextureWrite,
        },

        const Self = @This();

        /// The writes open, under the handle type `core` names for a write.
        pub const Store = utils.SlotMap(.gpu_write, Self);

        /// Whether a write into `handle` is open in `store`: a buffer is destroyed only once none is.
        pub fn isBufferWritten(store: *const Store, handle: Gpu.Buffer.Handle) bool {
            var it = store.constIterator();
            while (it.next()) |entry| switch (entry.value.*) {
                .mapped_buffer => |mapped| if (mapped.eql(handle)) return true,
                .staged_buffer => |write| if (write.buffer_handle.eql(handle)) return true,
                .staged_texture => {},
            };
            return false;
        }

        /// Whether a write into `handle` is open in `store`: a texture is written once, and destroyed
        /// only once no write is open.
        pub fn isTextureWritten(store: *const Store, handle: Gpu.Texture.Handle) bool {
            var it = store.constIterator();
            while (it.next()) |entry| switch (entry.value.*) {
                .mapped_buffer, .staged_buffer => {},
                .staged_texture => |write| if (write.texture_handle.eql(handle)) return true,
            };
            return false;
        }
    };
}

/// Where a write of `size` bytes at `offset` starts in a buffer of `buffer_size`: refused when it
/// writes nothing (`error.UploadEmpty`) or reaches past the buffer (`error.UploadOutOfBounds`).
pub fn checkRange(offset: u64, size: usize, buffer_size: usize) error{ UploadEmpty, UploadOutOfBounds }!usize {
    if (size == 0) return error.UploadEmpty;
    if (offset > buffer_size or size > buffer_size - offset) return error.UploadOutOfBounds;
    return @intCast(offset);
}

test "a write's range is refused empty or past the buffer, and allowed to its last byte" {
    try std.testing.expectError(error.UploadEmpty, checkRange(0, 0, 16));
    try std.testing.expectError(error.UploadOutOfBounds, checkRange(12, 8, 16));
    try std.testing.expectError(error.UploadOutOfBounds, checkRange(17, 1, 16));
    // An offset past `usize` is past any buffer, never truncated into one.
    try std.testing.expectError(error.UploadOutOfBounds, checkRange(std.math.maxInt(u64), 1, 16));
    try std.testing.expectEqual(@as(usize, 8), try checkRange(8, 8, 16));
}

test "an open write names the buffer or texture it writes, and no other" {
    const TestWrite = Write(u8, u8);
    var store: TestWrite.Store = .init(std.testing.allocator);
    defer store.deinit();
    const buffer = Gpu.Buffer.Handle.next();
    const staged = Gpu.Buffer.Handle.next();
    const texture = Gpu.Texture.Handle.next();
    _ = try store.create(.{ .mapped_buffer = buffer });
    _ = try store.create(.{ .staged_buffer = .{ .buffer_handle = staged, .offset = 0, .staging = 0 } });
    const texture_write = try store.create(.{ .staged_texture = .{ .texture_handle = texture, .write = 0 } });
    try std.testing.expect(TestWrite.isBufferWritten(&store, buffer));
    try std.testing.expect(TestWrite.isBufferWritten(&store, staged));
    try std.testing.expect(!TestWrite.isBufferWritten(&store, Gpu.Buffer.Handle.next()));
    try std.testing.expect(TestWrite.isTextureWritten(&store, texture));
    _ = try store.take(texture_write);
    try std.testing.expect(!TestWrite.isTextureWritten(&store, texture));
}
