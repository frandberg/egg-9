//! Where an installation's assets live: the root the manager is handed at startup. The asset
//! manager's input, so beside it — it sat loose at the runtime's root as `assets.zig`, once the home of
//! the `core.Assets` adapter, which is the manager's own now (`Manager.assets`).

const std = @import("std");
const install_options = @import("install_options");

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
