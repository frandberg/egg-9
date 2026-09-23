const std = @import("std");
const core = @import("core");
const install_options = @import("install_options");
const asset = @import("asset");

/// Erases the concrete `AssetManager` behind `core.Assets`, exactly as `presentation.zig` does for
/// `core.Presentation`. The `Runtime` itself is the erased context, so the adapter can reach the
/// manager wherever the runtime chooses to keep it.
pub fn create(comptime Runtime: type, comptime config: core.Config, runtime: *Runtime) core.Assets {
    if (!config.assets) {
        @compileError("Assets are not enabled in the configuration.");
    }
    return .{
        .ctx = runtime,
        .vtab = &Adapter(Runtime).vtab,
    };
}

fn Adapter(comptime Runtime: type) type {
    return struct {
        const vtab = core.Assets.VTab{
            .texture = &texture,
            .shaderCode = &shaderCode,
            .unload = &unload,
        };

        fn texture(ctx: *anyopaque, handle: asset.TextureHandle) anyerror!core.Graphics.Texture.Handle {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.texture(handle);
        }

        fn shaderCode(ctx: *anyopaque, handle: asset.ShaderHandle) anyerror!core.Graphics.Pipeline.ShaderCode {
            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            return runtime.asset_manager.shaderCode(handle);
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
