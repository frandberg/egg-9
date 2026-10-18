//! The sprite-atlas layout format: **Aseprite / TexturePacker JSON**, adopted rather than invented.
//!
//! Aseprite, TexturePacker, Free Texture Packer, Phaser and PixiJS all speak this shape, so an
//! artist's export drops in with no translation layer — and `meta.image` naming the page is what
//! makes an atlas a single asset rather than a layout plus a separate texture entry.
//!
//! Field names are the JSON keys verbatim, which is why `spriteSourceSize` and `sourceSize` are
//! camelCase in Zig code. That is the format's spelling, not a style lapse: `std.json` derives both
//! directions from these declarations, exactly as `Registry.zig` and `Manifest.zig` do, so renaming
//! a field would silently rename a key we do not own.
//!
//! Only the subset the engine consumes is declared. `app`, `version`, `format`, `scale`, `layers`,
//! `slices` and `meta.frameTags` are parsed over by `ignore_unknown_fields` — `frameTags` and the
//! per-frame `duration` are animation metadata this format already carries, waiting for whatever
//! consumes them later.

const std = @import("std");
const texture = @import("texture.zig");

/// What `registry.json` stores for an atlas entry. The regions live in the layout file the entry's
/// `source_path` names, not here — a central registry is the wrong home for bulk per-asset data,
/// and no engine puts it there. The fields are an image's (`texture.MetaData`): a page is an image,
/// mipped only as deep as its padding allows (`countMipLevels`).
pub const MetaData = struct {
    color_space: texture.ColorSpace = .linear,
    /// Atlas pixels per world unit — the scale every sprite of it is drawn at. See `texture.MetaData`.
    pixels_per_unit: f32 = 100,
    /// How its sprites are sampled. See `texture.MetaData`.
    filter: texture.Filter = .linear,
    /// Whether its page is loaded with mipmaps. See `texture.MetaData`. Only as deep as the page's
    /// padding keeps neighbouring sprites from bleeding into each other: the loader stops before a
    /// level where they would.
    mipmaps: bool = true,

    pub fn validate(self: MetaData) !void {
        try texture.validatePixelsPerUnit(self.pixels_per_unit);
    }
};

pub const Rect = struct { x: u32, y: u32, w: u32, h: u32 };
pub const Size = struct { w: u32, h: u32 };

/// One packed sprite.
pub const Frame = struct {
    /// The sprite's name, and the identifier generated for it. Exporters often write a path with an
    /// extension here ("player 0.png"); that is fine, `writeIdentifier` quotes whatever it gets.
    filename: []const u8,
    /// Where the sprite sits in the page.
    ///
    /// `w`/`h` are the **unrotated** dimensions, so a rotated frame occupies `h × w` pixels in the
    /// page. See `rotated`.
    frame: Rect,
    /// The sprite is stored turned 90° clockwise to pack tighter.
    ///
    /// **The format does not record the direction** — clockwise versus counter-clockwise is an
    /// exporter setting with no corresponding JSON field — so clockwise is a convention this engine
    /// picks, not one it reads. Aseprite never sets this; it comes from TexturePacker.
    rotated: bool = false,
    /// Transparent borders were stripped. `spriteSourceSize` and `sourceSize` say what was removed.
    trimmed: bool = false,
    /// Where the surviving content sits inside the original sprite. Absent means untrimmed, which
    /// is why this is optional rather than defaulted — the default depends on `frame`.
    ///
    /// **`y` counts down from the sprite's top**, while world +y is up. Converting this into a
    /// transform needs a flip.
    spriteSourceSize: ?Rect = null,
    /// The sprite's size before trimming — the bounds it should still occupy on screen.
    sourceSize: ?Size = null,

    /// The content rect within the untrimmed sprite, defaulting to the whole of it.
    pub fn contentRect(self: Frame) Rect {
        return self.spriteSourceSize orelse .{ .x = 0, .y = 0, .w = self.frame.w, .h = self.frame.h };
    }

    /// The untrimmed size, defaulting to the packed size.
    pub fn untrimmedSize(self: Frame) Size {
        return self.sourceSize orelse .{ .w = self.frame.w, .h = self.frame.h };
    }

    /// How many pixels this frame actually occupies in the page, which is `frame` transposed when
    /// the exporter rotated it.
    pub fn pageFootprint(self: Frame) Size {
        return if (self.rotated)
            .{ .w = self.frame.h, .h = self.frame.w }
        else
            .{ .w = self.frame.w, .h = self.frame.h };
    }
};

pub const Meta = struct {
    /// The page image, resolved relative to the directory holding this file — the rule Spine
    /// documents and every consumer of this family follows.
    image: []const u8,
    /// The page's pixel dimensions. Declared here rather than read from the image, so regions
    /// resolve without decoding anything; `validate` cannot catch a file that disagrees with its
    /// PNG, only one that is internally inconsistent.
    size: Size,
};

const Layout = @This();

frames: []const Frame,
meta: Meta,

/// Every string is owned by `allocator` and lives exactly as long as it does — pass an arena.
///
/// Parsed via `std.json.Value` first so that `frames` being an object rather than an array — the
/// `json-hash` export that Aseprite also offers — produces a message naming the fix instead of a
/// generic type error. `Manifest.zig` parses the same way, for the same kind of reason.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !Layout {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    const object = switch (root) {
        .object => |object| object,
        else => return error.InvalidAtlasLayout,
    };

    switch (object.get("frames") orelse return error.InvalidAtlasLayout) {
        .array => {},
        // Aseprite's "hash" export keys frames by filename instead of listing them. Both are valid
        // exports, but only the array form preserves the order the generated indices depend on.
        .object => return error.AtlasFramesMustBeArray,
        else => return error.InvalidAtlasLayout,
    }

    const layout = try std.json.parseFromValueLeaky(Layout, allocator, root, .{
        .ignore_unknown_fields = true,
    });
    try layout.validate();
    return layout;
}

fn validate(self: Layout) !void {
    if (self.meta.image.len == 0) return error.AtlasMissingImage;
    // `meta.image` is joined onto the layout's own directory by `artifactPath.atlasPagePath`, and
    // the result is used as a real path by the build (it copies the page beside the layout) and by
    // the runtime loader. A `..` component or an absolute path would reach outside the artifact
    // root, so the escape is rejected here — at parse, beside the emptiness check — rather than at
    // each join.
    if (std.fs.path.isAbsolute(self.meta.image)) return error.AtlasPageEscapesLayout;
    {
        var parts = std.mem.splitAny(u8, self.meta.image, "/\\");
        while (parts.next()) |part| {
            if (std.mem.eql(u8, part, "..")) return error.AtlasPageEscapesLayout;
        }
    }
    if (self.meta.size.w == 0 or self.meta.size.h == 0) return error.AtlasEmptyPage;

    for (self.frames, 0..) |frame, index| {
        const footprint = frame.pageFootprint();
        if (footprint.w == 0 or footprint.h == 0) return error.AtlasEmptyFrame;
        if (frame.frame.x + footprint.w > self.meta.size.w) return error.AtlasFrameOutOfBounds;
        if (frame.frame.y + footprint.h > self.meta.size.h) return error.AtlasFrameOutOfBounds;

        const content = frame.contentRect();
        const untrimmed = frame.untrimmedSize();
        if (content.x + content.w > untrimmed.w) return error.AtlasFrameOutOfBounds;
        if (content.y + content.h > untrimmed.h) return error.AtlasFrameOutOfBounds;

        // Duplicates would collide as generated constants, where the second silently shadows
        // nothing and just produces a compile error far from the cause.
        for (self.frames[0..index]) |earlier| {
            if (std.mem.eql(u8, earlier.filename, frame.filename)) return error.AtlasDuplicateFrame;
        }
    }
}

/// The index of the frame with this name, for callers choosing sprites from data rather than by a
/// generated constant. A linear scan — atlases are small, and the generated indices exist precisely
/// so the hot path never comes here.
pub fn find(self: Layout, name: []const u8) ?u32 {
    for (self.frames, 0..) |frame, index| {
        if (std.mem.eql(u8, frame.filename, name)) return @intCast(index);
    }
    return null;
}

/// How many mip levels the page may have before its sprites bleed into each other: the deepest
/// level whose texel — 2^l pixels of the page — still fits in half the smallest gap between two
/// frames, each frame's half being its own extruded edge. Sampling a frame's edge at that level, with
/// the filter's neighbour texel, then reads only that frame's pixels. A page whose frames touch gets
/// level 0 alone; one frame, a full chain. Never more than `full`.
///
/// It assumes each frame's padding is its own extrusion, split evenly, as packers write it: the page's
/// layout says where frames are, not what the gutter holds.
pub fn countMipLevels(self: Layout, full: u32) u32 {
    var gap: ?u32 = null;
    for (self.frames, 0..) |a, i| for (self.frames[i + 1 ..]) |b| {
        const between = separation(a, b);
        gap = if (gap) |smallest| @min(smallest, between) else between;
    };
    const smallest = gap orelse return full;
    const half = smallest / 2;
    if (half == 0) return 1;
    return @min(full, std.math.log2_int(u32, half) + 1);
}

/// The gap between two frames' footprints in the page: along whichever axis separates them, 0 when
/// they touch or overlap.
fn separation(a: Frame, b: Frame) u32 {
    const fa = a.pageFootprint();
    const fb = b.pageFootprint();
    const dx = gapBetween(a.frame.x, fa.w, b.frame.x, fb.w);
    const dy = gapBetween(a.frame.y, fa.h, b.frame.y, fb.h);
    return @max(dx, dy);
}

fn gapBetween(a_start: u32, a_len: u32, b_start: u32, b_len: u32) u32 {
    if (b_start >= a_start + a_len) return b_start - (a_start + a_len);
    if (a_start >= b_start + b_len) return a_start - (b_start + b_len);
    return 0;
}

/// An abridged but otherwise genuine Aseprite export: array frames, a trimmed frame, and the `meta`
/// fields the engine ignores.
const test_layout_json =
    \\{
    \\  "frames": [
    \\    {
    \\      "filename": "red",
    \\      "frame": { "x": 0, "y": 0, "w": 30, "h": 30 },
    \\      "rotated": false,
    \\      "trimmed": false,
    \\      "spriteSourceSize": { "x": 0, "y": 0, "w": 30, "h": 30 },
    \\      "sourceSize": { "w": 30, "h": 30 },
    \\      "duration": 100
    \\    },
    \\    {
    \\      "filename": "green",
    \\      "frame": { "x": 34, "y": 0, "w": 10, "h": 20 },
    \\      "rotated": true,
    \\      "trimmed": true,
    \\      "spriteSourceSize": { "x": 4, "y": 6, "w": 10, "h": 20 },
    \\      "sourceSize": { "w": 30, "h": 30 },
    \\      "duration": 100
    \\    }
    \\  ],
    \\  "meta": {
    \\    "app": "http://www.aseprite.org/",
    \\    "version": "1.3.1",
    \\    "image": "test_atlas.png",
    \\    "format": "RGBA8888",
    \\    "size": { "w": 64, "h": 64 },
    \\    "scale": "1",
    \\    "frameTags": [ { "name": "idle", "from": 0, "to": 1, "direction": "forward" } ],
    \\    "layers": [],
    \\    "slices": []
    \\  }
    \\}
;

test "a real aseprite export parses, ignoring what the runtime does not read" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const layout = try parse(arena.allocator(), test_layout_json);

    try std.testing.expectEqualStrings("test_atlas.png", layout.meta.image);
    try std.testing.expectEqual(@as(u32, 64), layout.meta.size.w);
    try std.testing.expectEqual(@as(usize, 2), layout.frames.len);
    try std.testing.expectEqualStrings("red", layout.frames[0].filename);
}

test "a rotated frame's footprint is its frame transposed" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const layout = try parse(arena.allocator(), test_layout_json);

    // The convention this engine picks: `frame.w/h` are the *unrotated* dimensions, so the pixels
    // occupy h x w in the page. Swapping these is the failure the asymmetric rotated frame in
    // `src/core/assets/frame_shapes_test_atlas.json` is shaped to make visible.
    try std.testing.expectEqual(Size{ .w = 30, .h = 30 }, layout.frames[0].pageFootprint());
    try std.testing.expectEqual(Size{ .w = 20, .h = 10 }, layout.frames[1].pageFootprint());
}

test "trim falls back to the packed rect when the exporter omitted it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const minimal =
        \\{ "frames": [ { "filename": "a", "frame": { "x": 0, "y": 0, "w": 8, "h": 4 } } ],
        \\  "meta": { "image": "p.png", "size": { "w": 8, "h": 4 } } }
    ;
    const layout = try parse(arena.allocator(), minimal);

    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 8, .h = 4 }, layout.frames[0].contentRect());
    try std.testing.expectEqual(Size{ .w = 8, .h = 4 }, layout.frames[0].untrimmedSize());
    try std.testing.expect(!layout.frames[0].trimmed);
}

test "the hash export is rejected by name rather than as a type error" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const hashed =
        \\{ "frames": { "a": { "frame": { "x": 0, "y": 0, "w": 1, "h": 1 } } },
        \\  "meta": { "image": "p.png", "size": { "w": 1, "h": 1 } } }
    ;
    try std.testing.expectError(error.AtlasFramesMustBeArray, parse(arena.allocator(), hashed));
}

test "a page image that escapes the layout's directory is rejected" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const escaping =
        \\{"frames": [{"filename": "a", "frame": {"x": 0, "y": 0, "w": 1, "h": 1},
        \\  "rotated": false, "trimmed": false,
        \\  "spriteSourceSize": {"x": 0, "y": 0, "w": 1, "h": 1},
        \\  "sourceSize": {"w": 1, "h": 1}}],
        \\ "meta": {"image": "../../escape.png", "size": {"w": 1, "h": 1}}}
    ;
    try std.testing.expectError(
        error.AtlasPageEscapesLayout,
        Layout.parse(arena.allocator(), escaping),
    );

    const absolute =
        \\{"frames": [{"filename": "a", "frame": {"x": 0, "y": 0, "w": 1, "h": 1},
        \\  "rotated": false, "trimmed": false,
        \\  "spriteSourceSize": {"x": 0, "y": 0, "w": 1, "h": 1},
        \\  "sourceSize": {"w": 1, "h": 1}}],
        \\ "meta": {"image": "/etc/passwd", "size": {"w": 1, "h": 1}}}
    ;
    try std.testing.expectError(
        error.AtlasPageEscapesLayout,
        Layout.parse(arena.allocator(), absolute),
    );
}

test "layouts that are internally inconsistent are rejected" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const out_of_bounds =
        \\{ "frames": [ { "filename": "a", "frame": { "x": 60, "y": 0, "w": 8, "h": 4 } } ],
        \\  "meta": { "image": "p.png", "size": { "w": 64, "h": 64 } } }
    ;
    try std.testing.expectError(error.AtlasFrameOutOfBounds, parse(arena.allocator(), out_of_bounds));

    // The rotated footprint is what must fit, not the frame as written: 8 wide fits at x=60 in a
    // 64-wide page, but rotated it is 4 wide and 8 tall, which fits — while this one does not.
    const rotated_out_of_bounds =
        \\{ "frames": [ { "filename": "a", "frame": { "x": 0, "y": 58, "w": 8, "h": 4 }, "rotated": true } ],
        \\  "meta": { "image": "p.png", "size": { "w": 64, "h": 64 } } }
    ;
    try std.testing.expectError(error.AtlasFrameOutOfBounds, parse(arena.allocator(), rotated_out_of_bounds));

    const duplicate =
        \\{ "frames": [ { "filename": "a", "frame": { "x": 0, "y": 0, "w": 1, "h": 1 } },
        \\              { "filename": "a", "frame": { "x": 2, "y": 0, "w": 1, "h": 1 } } ],
        \\  "meta": { "image": "p.png", "size": { "w": 64, "h": 64 } } }
    ;
    try std.testing.expectError(error.AtlasDuplicateFrame, parse(arena.allocator(), duplicate));

    const no_image =
        \\{ "frames": [], "meta": { "image": "", "size": { "w": 1, "h": 1 } } }
    ;
    try std.testing.expectError(error.AtlasMissingImage, parse(arena.allocator(), no_image));
}

test "find locates a frame by name for data-driven callers" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const layout = try parse(arena.allocator(), test_layout_json);

    try std.testing.expectEqual(@as(?u32, 0), layout.find("red"));
    try std.testing.expectEqual(@as(?u32, 1), layout.find("green"));
    try std.testing.expectEqual(@as(?u32, null), layout.find("absent"));
}

test "an atlas page is mipped only as deep as half the smallest gap between frames" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const pageWith = struct {
        fn layout(allocator: std.mem.Allocator, comptime frames: []const u8) !Layout {
            return Layout.parse(allocator, "{\"frames\":[" ++ frames ++ "],\"meta\":{\"image\":\"p.png\",\"size\":{\"w\":64,\"h\":64}}}");
        }
    }.layout;
    const a = arena.allocator();
    // 16 px cells on a 20 px grid, a 4 px gap: two levels.
    const gridded = try pageWith(a,
        \\{"filename":"a","frame":{"x":2,"y":2,"w":16,"h":16}},{"filename":"b","frame":{"x":22,"y":2,"w":16,"h":16}}
    );
    try std.testing.expectEqual(@as(u32, 2), gridded.countMipLevels(7));
    // Touching frames: level 0 alone.
    const touching = try pageWith(a,
        \\{"filename":"a","frame":{"x":0,"y":0,"w":16,"h":16}},{"filename":"b","frame":{"x":16,"y":0,"w":16,"h":16}}
    );
    try std.testing.expectEqual(@as(u32, 1), touching.countMipLevels(7));
    // A 16 px gap: four levels, the smaller of that and a full chain.
    const generous = try pageWith(a,
        \\{"filename":"a","frame":{"x":0,"y":0,"w":16,"h":16}},{"filename":"b","frame":{"x":32,"y":0,"w":16,"h":16}}
    );
    try std.testing.expectEqual(@as(u32, 4), generous.countMipLevels(7));
    try std.testing.expectEqual(@as(u32, 3), generous.countMipLevels(3));
    // One frame has no neighbour to bleed into.
    const alone = try pageWith(a,
        \\{"filename":"a","frame":{"x":0,"y":0,"w":16,"h":16}}
    );
    try std.testing.expectEqual(@as(u32, 7), alone.countMipLevels(7));
}
