const std = @import("std");

const Asset = @import("Asset.zig");

const Registry = @This();

pub const View = struct {
    ptr: *const anyopaque,
    getFn: *const fn (*const anyopaque, Asset.Handle) ?Asset.Info,

    pub fn get(self: View, handle: Asset.Handle) ?Asset.Info {
        return self.getFn(self.ptr, handle);
    }

    pub fn getTexture(self: View, handle: Asset.TextureHandle) ?Asset.Info {
        const info = self.get(.{ .texture = handle }) orelse return null;
        std.debug.assert(info.kind() == .texture);
        return info;
    }

    pub fn getShader(self: View, handle: Asset.ShaderHandle) ?Asset.Info {
        const info = self.get(.{ .shader = handle }) orelse return null;
        std.debug.assert(info.kind() == .shader);
        return info;
    }
};

allocator: std.mem.Allocator,
by_handle: std.AutoHashMapUnmanaged(Asset.Handle, Asset.Info) = .empty,

pub fn init(allocator: std.mem.Allocator) Registry {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *Registry) void {
    var it = self.by_handle.iterator();
    while (it.next()) |entry| {
        self.freeInfo(entry.value_ptr.*);
    }
    self.by_handle.deinit(self.allocator);
}

pub fn view(self: *const Registry) View {
    return .{
        .ptr = self,
        .getFn = getFromView,
    };
}

pub fn put(self: *Registry, info: Asset.Info) !void {
    const owned_info = try self.dupeInfo(info);
    errdefer self.freeInfo(owned_info);

    const previous = try self.by_handle.fetchPut(self.allocator, owned_info.handle, owned_info);
    if (previous) |old| {
        self.freeInfo(old.value);
    }
}

pub fn get(self: *const Registry, handle: Asset.Handle) ?Asset.Info {
    return self.by_handle.get(handle);
}

pub fn getTexture(self: *const Registry, handle: Asset.TextureHandle) ?Asset.Info {
    const info = self.get(.{ .texture = handle }) orelse return null;
    std.debug.assert(info.kind() == .texture);
    return info;
}

pub fn getShader(self: *const Registry, handle: Asset.ShaderHandle) ?Asset.Info {
    const info = self.get(.{ .shader = handle }) orelse return null;
    std.debug.assert(info.kind() == .shader);
    return info;
}

pub fn contains(self: *const Registry, handle: Asset.Handle) bool {
    return self.by_handle.contains(handle);
}

pub fn getBySourcePath(self: *const Registry, source_path: []const u8) ?Asset.Info {
    var it = self.by_handle.iterator();
    while (it.next()) |entry| {
        if (std.mem.eql(u8, entry.value_ptr.source_path, source_path)) return entry.value_ptr.*;
    }
    return null;
}

pub fn loadManifest(self: *Registry, io: std.Io, path: []const u8) !void {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(
        io,
        path,
        self.allocator,
        .limited(1024 * 1024),
    );
    defer self.allocator.free(bytes);

    var line_it = std.mem.splitScalar(u8, bytes, '\n');
    while (line_it.next()) |raw_line| {
        const without_comment = if (std.mem.indexOfScalar(u8, raw_line, '#')) |comment_start|
            raw_line[0..comment_start]
        else
            raw_line;
        const line = std.mem.trim(u8, without_comment, " \t\r");
        if (line.len == 0) continue;

        var token_it = std.mem.tokenizeAny(u8, line, " \t\r");
        const handle_text = token_it.next() orelse return error.InvalidAssetManifest;
        const kind_text = token_it.next() orelse return error.InvalidAssetManifest;
        const source_path = token_it.next() orelse return error.InvalidAssetManifest;
        const artifact_path = token_it.next() orelse return error.InvalidAssetManifest;
        if (token_it.next() != null) return error.InvalidAssetManifest;

        const kind = Asset.Kind.parse(kind_text) catch return error.InvalidAssetManifestKind;
        const handle = Asset.Handle.parse(kind, handle_text) catch return error.InvalidAssetManifestUuid;
        try self.put(Asset.Info.fromHandle(handle, source_path, artifact_path));
    }
}

fn dupeInfo(self: *Registry, info: Asset.Info) !Asset.Info {
    const source_path = try self.allocator.dupe(u8, info.source_path);
    errdefer self.allocator.free(source_path);

    const artifact_path = try self.allocator.dupe(u8, info.artifact_path);
    errdefer self.allocator.free(artifact_path);

    return Asset.Info.fromHandle(info.handle, source_path, artifact_path);
}

fn freeInfo(self: *Registry, info: Asset.Info) void {
    self.allocator.free(info.source_path);
    self.allocator.free(info.artifact_path);
}

fn getFromView(ptr: *const anyopaque, handle: Asset.Handle) ?Asset.Info {
    const registry: *const Registry = @ptrCast(@alignCast(ptr));
    return registry.get(handle);
}

test "registry stores and retrieves copied asset info" {
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();

    const handle = try Asset.ShaderHandle.parse("8b8f60f7-9a6e-4c7d-9122-9f2d43a3d61c");
    try registry.put(.{
        .handle = .{ .shader = handle },
        .source_path = "sandbox/assets/shaders/triangle.vert",
        .artifact_path = "shaders/triangle.vert.spv",
    });

    const info = registry.getShader(handle) orelse return error.AssetNotFound;
    try std.testing.expectEqual(@as(Asset.Handle, .{ .shader = handle }), info.handle);
    try std.testing.expectEqualStrings("sandbox/assets/shaders/triangle.vert", info.source_path);
    try std.testing.expectEqualStrings("shaders/triangle.vert.spv", info.artifact_path);

    const info_by_source = registry.getBySourcePath("sandbox/assets/shaders/triangle.vert") orelse return error.AssetNotFound;
    try std.testing.expectEqual(@as(Asset.Handle, .{ .shader = handle }), info_by_source.handle);
}
