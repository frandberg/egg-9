//! The runtime asset loader: manifest in, GPU resources out.
//!
//! Owned by the `Runtime`, reached by applications through `RuntimeContext.assets()` — see
//! `src/core/assets/Assets.zig` for the interface and `src/runtime/assets.zig` for the adapter.
//! The runtime owns it because *where assets live on disk* is a packaging concern, decided by the
//! install layout rather than by the application.
//!
//! Loading is on demand and cached: the first `texture`/`shaderCode` call for a handle does the
//! work, later ones hit the map.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");

const Graphics = core.Graphics;
const ImageLoader = @import("ImageLoader.zig");

const Manager = @This();

/// Whatever a loaded asset became. Sized to the largest payload, which is fine at two variants.
const Loaded = union(asset.Kind) {
    texture: Graphics.Texture.Handle,
    /// Kept resident so a pipeline can be rebuilt without re-reading the file.
    shader: []const u32,
};

allocator: std.mem.Allocator,
io: std.Io,
graphics: Graphics.Context,
/// Everything `manifest` borrows lives in this arena, including the JSON-parsed strings.
arena: std.heap.ArenaAllocator,
manifest: asset.Manifest,
/// `asset.Manifest.find` is a linear scan — fine for the build graph, not for per-lookup at
/// runtime. This indexes the same entries by uuid.
by_uuid: std.AutoHashMapUnmanaged(u128, *const asset.Manifest.Entry) = .empty,
artifact_root: []const u8,
loaded: std.AutoHashMapUnmanaged(asset.Handle, Loaded) = .empty,

const max_manifest_bytes: std.Io.Limit = .limited(16 * 1024 * 1024);
const max_shader_bytes: usize = 16 * 1024 * 1024;

/// `artifact_root` is the directory holding `manifest.json` and the artifacts it names. Both it and
/// the manifest's contents are copied, so the caller's strings need not outlive this call.
pub fn init(
    allocator: std.mem.Allocator,
    io: std.Io,
    graphics: Graphics.Context,
    artifact_root: []const u8,
) !Manager {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    errdefer arena.deinit();

    const owned_root = try arena.allocator().dupe(u8, artifact_root);
    const manifest_path = try std.fs.path.join(arena.allocator(), &.{ owned_root, "manifest.json" });

    const bytes = std.Io.Dir.cwd().readFileAlloc(io, manifest_path, arena.allocator(), max_manifest_bytes) catch |err| {
        std.log.err("asset manifest '{s}': {t}", .{ manifest_path, err });
        return error.AssetManifestUnreadable;
    };

    const manifest = asset.Manifest.parse(arena.allocator(), bytes) catch |err| {
        std.log.err("asset manifest '{s}' is malformed: {t}", .{ manifest_path, err });
        return error.AssetManifestInvalid;
    };

    var manager: Manager = .{
        .allocator = allocator,
        .io = io,
        .graphics = graphics,
        .arena = arena,
        .manifest = manifest,
        .artifact_root = owned_root,
    };

    try manager.by_uuid.ensureTotalCapacity(allocator, @intCast(manager.manifest.entries.items.len));
    for (manager.manifest.entries.items) |*entry| {
        manager.by_uuid.putAssumeCapacity(entry.uuid.value, entry);
    }

    return manager;
}

pub fn deinit(self: *Manager) void {
    var it = self.loaded.iterator();
    while (it.next()) |kv| {
        switch (kv.value_ptr.*) {
            .texture => |handle| self.graphics.destroyTexture(handle),
            .shader => |code| self.allocator.free(code),
        }
    }
    self.loaded.deinit(self.allocator);
    self.by_uuid.deinit(self.allocator);
    self.arena.deinit();
    self.* = undefined;
}

pub fn texture(self: *Manager, handle: asset.TextureHandle) !Graphics.Texture.Handle {
    const asset_handle: asset.Handle = .{ .texture = handle };
    if (self.loaded.get(asset_handle)) |already| return already.texture;

    const entry = try self.entryFor(asset_handle);
    const metadata = switch (entry.metadata) {
        .texture => |texture_metadata| texture_metadata,
        else => return error.AssetKindMismatch,
    };

    const path = try self.resolve(entry.artifact_path);
    defer self.allocator.free(path);

    var image = try ImageLoader.loadRgba8(self.allocator, self.io, path);
    defer image.deinit(self.allocator);

    const gpu_texture = try self.graphics.createTexture(.{
        .size = image.size(),
        .format = switch (metadata.color_space) {
            .srgb => .r8g8b8a8_srgb,
            .linear => .r8g8b8a8_unorm,
        },
    });
    errdefer self.graphics.destroyTexture(gpu_texture);

    try self.upload(gpu_texture, image);
    try self.loaded.put(self.allocator, asset_handle, .{ .texture = gpu_texture });
    return gpu_texture;
}

/// Copies row by row using the pitch the backend actually handed back. A flat `@memcpy` only works
/// while the staging pitch happens to be tight.
fn upload(self: *Manager, gpu_texture: Graphics.Texture.Handle, image: ImageLoader.DecodedImage) !void {
    const size = image.size();
    const write = try self.graphics.beginTextureWrite(gpu_texture, .{ .size = size });
    errdefer self.graphics.cancelTextureWrite(write);

    const source = image.rgbaBytes();
    const source_pitch: usize = @as(usize, size.width) * 4;
    for (0..size.height) |row| {
        const destination = write.bytes[row * write.bytes_per_row ..][0..source_pitch];
        @memcpy(destination, source[row * source_pitch ..][0..source_pitch]);
    }

    try self.graphics.endTextureWrite(write);
}

pub fn shaderCode(self: *Manager, handle: asset.ShaderHandle) !Graphics.Pipeline.ShaderCode {
    const asset_handle: asset.Handle = .{ .shader = handle };
    const entry = try self.entryFor(asset_handle);
    const metadata = switch (entry.metadata) {
        .shader => |shader_metadata| shader_metadata,
        else => return error.AssetKindMismatch,
    };

    if (self.loaded.get(asset_handle)) |already| {
        return .{ .code = already.shader, .entry_point = metadata.entry_point };
    }

    const path = try self.resolve(entry.artifact_path);
    defer self.allocator.free(path);

    const code = try self.readSpirv(path);
    errdefer self.allocator.free(code);

    try self.loaded.put(self.allocator, asset_handle, .{ .shader = code });
    return .{ .code = code, .entry_point = metadata.entry_point };
}

/// SPIR-V is consumed as `[]const u32`, and `readFileAlloc` gives back unaligned `[]u8` — so
/// allocate the words and read into their bytes rather than casting afterwards.
fn readSpirv(self: *Manager, path: []const u8) ![]const u32 {
    const file = try std.Io.Dir.cwd().openFile(self.io, path, .{});
    defer file.close(self.io);

    const size = try file.length(self.io);
    if (size == 0 or size % @sizeOf(u32) != 0 or size > max_shader_bytes) return error.InvalidShaderArtifact;

    const code = try self.allocator.alloc(u32, size / @sizeOf(u32));
    errdefer self.allocator.free(code);

    var buffer: [4096]u8 = undefined;
    var reader = file.readerStreaming(self.io, &buffer);
    try reader.interface.readSliceAll(std.mem.sliceAsBytes(code));

    return code;
}

pub fn unload(self: *Manager, handle: asset.Handle) void {
    const kv = self.loaded.fetchRemove(handle) orelse return;
    switch (kv.value) {
        .texture => |gpu_texture| self.graphics.destroyTexture(gpu_texture),
        .shader => |code| self.allocator.free(code),
    }
}

fn entryFor(self: *const Manager, handle: asset.Handle) !*const asset.Manifest.Entry {
    return self.by_uuid.get(handle.uuid().value) orelse error.AssetNotFound;
}

fn resolve(self: *const Manager, artifact_path: []const u8) ![]u8 {
    if (std.fs.path.isAbsolute(artifact_path)) return self.allocator.dupe(u8, artifact_path);
    return std.fs.path.join(self.allocator, &.{ self.artifact_root, artifact_path });
}
