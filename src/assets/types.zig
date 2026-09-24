const std = @import("std");

const uuid = @import("uuid.zig");
const texture = @import("texture.zig");
const shader = @import("shader.zig");
const atlas = @import("atlas.zig");

pub const Kind = enum {
    texture,
    shader,
    /// A sprite sheet: one page image plus named regions, in Aseprite/TexturePacker JSON. One asset
    /// rather than a texture plus a layout referencing it — see `atlas.zig`.
    atlas,

    pub fn parse(text: []const u8) !Kind {
        return std.meta.stringToEnum(Kind, text) orelse error.InvalidAssetKind;
    }

    pub fn toString(self: Kind) []const u8 {
        return switch (self) {
            inline else => |kind| @tagName(kind),
        };
    }
};

/// An asset's identity with no kind baked in — what `registry.json` stores, and what a `Handle`
/// is built from once the kind is known. The kind lives in `MetaData`'s active tag, so carrying it
/// in the uuid type as well would be a second source of truth that could disagree.
pub const Uuid = uuid.Uuid(.asset);

/// Kind-typed handles. These exist for *use* sites — a texture handle can't be passed where a
/// shader handle is expected — not for the file format, which always speaks plain `Uuid`.
pub const TextureHandle = uuid.Uuid(.texture_asset);
pub const ShaderHandle = uuid.Uuid(.shader_asset);
pub const AtlasHandle = uuid.Uuid(.atlas_asset);

/// Serializes as `{"<kind>": {...}}` — `std.json` derives both directions for a tagged union, so
/// the kind is the key rather than a sibling field and can never disagree with its payload.
pub const MetaData = union(Kind) {
    texture: texture.MetaData,
    shader: shader.MetaData,
    atlas: atlas.MetaData,
};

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
