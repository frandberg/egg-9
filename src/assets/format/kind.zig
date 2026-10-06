const std = @import("std");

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

/// Serializes as `{"<kind>": {...}}` — `std.json` derives both directions for a tagged union, so
/// the kind is the key rather than a sibling field and can never disagree with its payload.
pub const MetaData = union(Kind) {
    texture: texture.MetaData,
    shader: shader.MetaData,
    atlas: atlas.MetaData,
};
