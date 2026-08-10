const std = @import("std");
const utils = @import("utils");

pub const Kind = enum {
    texture,
    shader,

    pub fn parse(text: []const u8) !Kind {
        if (std.mem.eql(u8, text, "texture")) return .texture;
        if (std.mem.eql(u8, text, "shader")) return .shader;
        return error.InvalidAssetKind;
    }
};

pub const TextureHandle = utils.Uuid(.texture_asset);
pub const ShaderHandle = utils.Uuid(.shader_asset);

pub const Handle = union(Kind) {
    texture: TextureHandle,
    shader: ShaderHandle,

    pub fn parse(asset_kind: Kind, text: []const u8) !Handle {
        return switch (asset_kind) {
            .texture => .{ .texture = try TextureHandle.parse(text) },
            .shader => .{ .shader = try ShaderHandle.parse(text) },
        };
    }

    pub fn kind(self: Handle) Kind {
        return std.meta.activeTag(self);
    }

    pub fn toString(self: Handle, buffer: *[36]u8) []const u8 {
        return switch (self) {
            inline else => |handle| handle.toString(buffer),
        };
    }
};

pub const Info = struct {
    handle: Handle,
    source_path: []const u8,
    artifact_path: []const u8,

    pub fn fromHandle(asset_handle: Handle, source_path: []const u8, artifact_path: []const u8) Info {
        return .{
            .handle = asset_handle,
            .source_path = source_path,
            .artifact_path = artifact_path,
        };
    }

    pub fn kind(self: Info) Kind {
        return self.handle.kind();
    }
};
