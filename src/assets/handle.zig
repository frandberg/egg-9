//! Asset identity: uuids and the kind-typed handles built from them.
//!
//! Separate from `format/` because `Uuid` comes from `utils` — a named import, which `format/` may
//! not have. That is the whole reason this file exists apart from `format/kind.zig`.

const std = @import("std");
const utils = @import("utils");

const format = @import("format/format.zig");

const Kind = format.Kind;

/// An asset's identity with no kind baked in — what `registry.json` stores, and what a `Handle`
/// is built from once the kind is known. The kind lives in `MetaData`'s active tag, so carrying it
/// in the uuid type as well would be a second source of truth that could disagree.
pub const Uuid = utils.Uuid(.asset);

/// Kind-typed handles. These exist for *use* sites — a texture handle can't be passed where a
/// shader handle is expected — not for the file format, which always speaks plain `Uuid`.
pub const TextureHandle = utils.Uuid(.texture_asset);
pub const ShaderHandle = utils.Uuid(.shader_asset);
pub const AtlasHandle = utils.Uuid(.atlas_asset);

pub const Handle = union(Kind) {
    texture: TextureHandle,
    shader: ShaderHandle,
    atlas: AtlasHandle,

    pub fn parse(asset_kind: Kind, text: []const u8) !Handle {
        return switch (asset_kind) {
            .texture => .{ .texture = try TextureHandle.parse(text) },
            .shader => .{ .shader = try ShaderHandle.parse(text) },
            .atlas => .{ .atlas = try AtlasHandle.parse(text) },
        };
    }

    pub fn fromUuid(asset_kind: Kind, asset_uuid: Uuid) Handle {
        return switch (asset_kind) {
            .texture => .{ .texture = .{ .value = asset_uuid.value } },
            .shader => .{ .shader = .{ .value = asset_uuid.value } },
            .atlas => .{ .atlas = .{ .value = asset_uuid.value } },
        };
    }

    pub fn uuid(self: Handle) Uuid {
        return switch (self) {
            inline else => |handle| .{ .value = handle.value },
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
