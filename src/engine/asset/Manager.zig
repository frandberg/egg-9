const std = @import("std");
const core = @import("core");

const Graphics = core.Graphics;
const Asset = @import("types.zig");
const ImageLoader = @import("ImageLoader.zig");
const Registry = @import("Registry.zig");

pub const Config = struct {
    graphics: bool = false,

    pub fn validate(comptime config: Config) void {
        if (!config.graphics) {
            @compileError("Asset manager requires at least one supported asset capability.");
        }
    }
};

pub fn Manager(comptime config: Config) type {
    config.validate();

    return struct {
        const Self = @This();

        const LoadedAsset = union(Asset.Kind) {
            texture: Graphics.Texture.Handle,
            shader: void,
        };

        allocator: std.mem.Allocator,
        io: std.Io,
        registry: *const Registry,
        artifact_root_path: []const u8,
        impl: Impl(config),
        loaded: std.AutoHashMapUnmanaged(Asset.Handle, LoadedAsset) = .empty,

        pub fn initWithGraphics(allocator: std.mem.Allocator, io: std.Io, registry: *const Registry, graphics: Graphics.Context, artifact_root_path: []const u8) !Self {
            if (!config.graphics) {
                @compileError("Asset manager was not configured with graphics support.");
            }

            const owned_artifact_root_path = try allocator.dupe(u8, artifact_root_path);

            return .{
                .allocator = allocator,
                .io = io,
                .registry = registry,
                .artifact_root_path = owned_artifact_root_path,
                .impl = .{ .graphics = graphics },
            };
        }

        pub fn deinit(self: *Self) void {
            var it = self.loaded.iterator();
            while (it.next()) |kv| {
                switch (kv.value_ptr.*) {
                    .texture => |graphics_texture| self.impl.graphics.destroyTexture(graphics_texture),
                    .shader => {},
                }
            }
            self.loaded.deinit(self.allocator);
            self.allocator.free(self.artifact_root_path);
        }

        pub fn loadTexture(self: *Self, handle: Asset.TextureHandle) !void {
            if (!config.graphics) {
                @compileError("Texture assets require graphics support.");
            }

            const asset_handle = Asset.Handle{ .texture = handle };
            if (self.loaded.contains(asset_handle)) return;
            const info = self.registry.getTexture(handle) orelse return error.AssetNotFound;

            const artifact_path = try self.resolveArtifactPath(info.artifact_path);
            defer self.allocator.free(artifact_path);

            var decoded_image = try ImageLoader.loadRgba8(self.allocator, self.io, artifact_path);
            defer decoded_image.deinit(self.allocator);

            const graphics_texture = try self.impl.graphics.createTexture(.{
                .size = decoded_image.size(),
                .format = .r8g8b8a8_srgb,
            });
            errdefer self.impl.graphics.destroyTexture(graphics_texture);

            const texture_write = try self.impl.graphics.beginTextureWrite(graphics_texture, .{
                .size = decoded_image.size(),
            });
            errdefer self.impl.graphics.cancelTextureWrite(texture_write);
            @memcpy(texture_write.bytes, decoded_image.rgbaBytes());
            try self.impl.graphics.endTextureWrite(texture_write);

            try self.loaded.put(self.allocator, asset_handle, .{ .texture = graphics_texture });
        }

        pub fn texture(self: *const Self, handle: Asset.TextureHandle) !Graphics.Texture.Handle {
            if (!config.graphics) {
                @compileError("Texture assets require graphics support.");
            }

            const loaded = self.loaded.get(.{ .texture = handle }) orelse return error.AssetNotLoaded;
            return switch (loaded) {
                .texture => |graphics_texture| graphics_texture,
                else => unreachable,
            };
        }

        pub fn unloadTexture(self: *Self, handle: Asset.TextureHandle) void {
            self.unload(.{ .texture = handle });
        }

        pub fn isTextureLoaded(self: *const Self, handle: Asset.TextureHandle) bool {
            return self.isLoaded(.{ .texture = handle });
        }

        pub fn loadShader(self: *Self, handle: Asset.ShaderHandle) !void {
            if (!config.graphics) {
                @compileError("Shader assets require graphics support.");
            }

            const asset_handle = Asset.Handle{ .shader = handle };
            if (self.loaded.contains(asset_handle)) return;
            _ = self.registry.getShader(handle) orelse return error.AssetNotFound;
            try self.loaded.put(self.allocator, asset_handle, .{ .shader = {} });
        }

        pub fn unloadShader(self: *Self, handle: Asset.ShaderHandle) void {
            self.unload(.{ .shader = handle });
        }

        pub fn isShaderLoaded(self: *const Self, handle: Asset.ShaderHandle) bool {
            return self.isLoaded(.{ .shader = handle });
        }

        fn unload(self: *Self, handle: Asset.Handle) void {
            const kv = self.loaded.fetchRemove(handle) orelse return;
            switch (kv.value) {
                .texture => |graphics_texture| self.impl.graphics.destroyTexture(graphics_texture),
                .shader => {},
            }
        }

        fn isLoaded(self: *const Self, handle: Asset.Handle) bool {
            return self.loaded.contains(handle);
        }

        fn resolveArtifactPath(self: *Self, artifact_path: []const u8) ![]u8 {
            if (std.fs.path.isAbsolute(artifact_path)) {
                return try self.allocator.dupe(u8, artifact_path);
            }
            return try std.fs.path.join(self.allocator, &.{ self.artifact_root_path, artifact_path });
        }
    };
}

fn Impl(comptime config: Config) type {
    var field_count: comptime_int = 0;
    if (config.graphics) field_count += 1;

    var field_names_buffer: [field_count][]const u8 = undefined;
    var field_names = std.ArrayList([]const u8).initBuffer(&field_names_buffer);
    var field_types_buffer: [field_count]type = undefined;
    var field_types = std.ArrayList(type).initBuffer(&field_types_buffer);

    const field_attribs = [_]std.builtin.Type.StructField.Attributes{.{}} ** field_count;

    if (config.graphics) {
        field_names.appendBounded("graphics") catch unreachable;
        field_types.appendBounded(Graphics.Context) catch unreachable;
    }

    return @Struct(
        .auto,
        null,
        &field_names_buffer,
        &field_types_buffer,
        &field_attribs,
    );
}

test "manager validates loaded asset kind" {
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();

    const handle = try Asset.ShaderHandle.parse("8b8f60f7-9a6e-4c7d-9122-9f2d43a3d61c");
    try registry.put(.{ .shader = .{
        .handle = handle,
        .source_path = "sandbox/assets/shaders/triangle.vert",
        .artifact_path = "shaders/triangle.vert.spv",
    } });

    const graphics = Graphics.Context{
        .ctx = undefined,
        .vtab = undefined,
    };

    var manager = try Manager(.{ .graphics = true }).initWithGraphics(std.testing.allocator, std.testing.io, &registry, graphics, ".");
    defer manager.deinit();

    try manager.loadShader(handle);
    try std.testing.expect(manager.isShaderLoaded(handle));
}
