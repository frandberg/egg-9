const std = @import("std");
const core = @import("core");
const install_options = @import("install_options");
const asset = @import("asset");

/// Erases the concrete `AssetManager` behind `core.Assets`, exactly as `presentation.zig` does for
/// `core.Presentation`. The `Runtime` itself is the erased context, so the adapter can reach the
/// manager wherever the runtime chooses to keep it.
pub fn create(comptime Runtime: type, comptime config: core.Config, runtime: *Runtime) core.Assets(config) {
    return .{
        .ctx = runtime,
        .vtab = &Adapter(Runtime, config).vtab,
    };
}

fn Adapter(comptime Runtime: type, comptime config: core.Config) type {
    return struct {
        const vtab = core.Assets(config).VTab{
            // Without a GPU there are no texture entries to fill — the manager's own are
            // compile errors there, so their addresses cannot be taken either.
            .loadTexture = if (config.hasGpu()) &loadTexture else {},
            .texture = if (config.hasGpu()) &texture else {},
            .waitUntilResident = if (config.hasGpu()) &waitUntilResident else {},
            .loadAtlas = if (config.hasGpu()) &loadAtlas else {},
            .atlas = if (config.hasGpu()) &atlas else {},
            .loadShader = &loadShader,
            .shaderCode = &shaderCode,
            .loadScene = &loadScene,
            .sceneBytes = &sceneBytes,
            .loadTilemap = &loadTilemap,
            .tilemap = &tilemap,
            .unload = &unload,
        };

        fn loadTexture(ctx: *anyopaque, handle: asset.TextureHandle) anyerror!void {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.loadTexture(handle);
        }

        fn texture(ctx: *anyopaque, handle: asset.TextureHandle) ?core.Gpu.Texture.Handle {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.texture(handle);
        }

        fn waitUntilResident(ctx: *anyopaque, handle: asset.Handle) anyerror!void {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.waitUntilResident(handle);
        }

        fn loadAtlas(ctx: *anyopaque, handle: asset.AtlasHandle) anyerror!void {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.loadAtlas(handle);
        }

        fn atlas(ctx: *anyopaque, handle: asset.AtlasHandle) ?core.Atlas {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.atlas(handle);
        }

        fn loadShader(ctx: *anyopaque, handle: asset.ShaderHandle) anyerror!void {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.loadShader(handle);
        }

        fn shaderCode(ctx: *anyopaque, handle: asset.ShaderHandle) ?core.Gpu.Pipeline.ShaderCode {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.shaderCode(handle);
        }

        fn loadScene(ctx: *anyopaque, handle: asset.SceneHandle) anyerror!void {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.loadScene(handle);
        }

        fn sceneBytes(ctx: *anyopaque, handle: asset.SceneHandle) ?[]const u8 {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.sceneBytes(handle);
        }

        fn loadTilemap(ctx: *anyopaque, handle: asset.TilemapHandle) anyerror!void {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.loadTilemap(handle);
        }

        fn tilemap(ctx: *anyopaque, handle: asset.TilemapHandle) ?*const asset.tilemap {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.tilemap(handle);
        }

        fn unload(ctx: *anyopaque, handle: asset.Handle) void {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            runtime.asset_manager.unload(handle);
        }
    };
}

/// Where this installation keeps its asset artifacts.
///
/// `install.zig` decides the layout and hands over the exe-relative subpath, so the two cannot
/// disagree; resolving it against the executable's own directory is what keeps an install working
/// after it has been copied somewhere else.
pub fn rootPath(allocator: std.mem.Allocator, io: std.Io) ![]u8 {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const dir_len = try std.process.executableDirPath(io, &buffer);
    return std.fs.path.resolve(allocator, &.{ buffer[0..dir_len], install_options.assets_subpath });
}
