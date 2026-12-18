//! The sprite-atlas layout format: **Aseprite / TexturePacker JSON**, as Aseprite, TexturePacker,
//! Free Texture Packer, Phaser and PixiJS write it, so an artist's export drops in as it is.
//! `meta.image` names the page, which makes an atlas one asset rather than a layout plus a texture.
//!
//! Field names are the JSON keys verbatim, which is why `spriteSourceSize` and `sourceSize` are
//! camelCase: `std.json` derives both directions from these declarations, so renaming a field would
//! silently rename a key the format owns.
//!
//! Only the subset the engine consumes is declared. `app`, `version`, `format`, `scale`, `layers` and
//! `slices` are parsed over by `ignore_unknown_fields`, as is each tag's `color` and `data`. Animation
//! is read as the format carries it: each frame's `duration`, and `meta.frameTags` — a named run of
//! frames played in a direction, an optional number of times.

const std = @import("std");
const texture = @import("texture.zig");
const pages = @import("pages.zig");

/// What `registry.json` stores for an atlas entry. The regions live in the layout file the entry's
/// `source_path` names, not here. The fields are an image's (`texture.MetaData`): a page is an image,
/// mipped only as deep as its padding allows (`countMipLevels`).
pub const MetaData = struct {
    color_space: texture.ColorSpace = .linear,
    /// Atlas pixels per world unit — the scale every sprite of it is drawn at. See `texture.MetaData`.
    pixels_per_unit: f32 = 100,
    /// How its sprites are sampled. See `texture.MetaData`.
    filter: texture.Filter = .linear,
    /// Whether its page is loaded with mipmaps. See `texture.MetaData`. Only as deep as the page's
    /// padding keeps neighboring sprites from bleeding into each other: the loader stops before a
    /// level where they would.
    mipmaps: bool = true,
    /// How its page and normal map are stored. See `texture.MetaData`.
    compression: texture.Compression = .bc7,
    /// The page's normal map, if it has one: an image of the page's size laid out as it is, each
    /// sprite's surface normal where the page has its color — red the normal's x, green its y, blue
    /// its z, `0..255` for `-1..1`, x right and y up in the sprite as drawn. Named relative to the
    /// layout, as `meta.image` is, and loaded linear whatever `color_space` says: it is data.
    normal_map: ?[]const u8 = null,

    pub const ValidateError = texture.ValidateError || error{ AtlasNormalMapEmpty, AtlasNormalMapNotBeside };

    pub fn validate(self: MetaData) ValidateError!void {
        try texture.validatePixelsPerUnit(self.pixels_per_unit);
        if (self.normal_map) |path| {
            if (path.len == 0) return error.AtlasNormalMapEmpty;
            if (!pages.isBeside(path)) return error.AtlasNormalMapNotBeside;
        }
    }
};

/// A page's region and size, as every packed page has them (`pages.zig`).
pub const Rect = pages.Rect;
pub const Size = pages.Size;

/// One packed sprite.
pub const Frame = struct {
    /// The sprite's name, and the identifier generated for it. Exporters often write a path with an
    /// extension here ("player 0.png"); that is fine, the generated names quote whatever they get.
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
    /// How long the frame shows when a tag plays it, in milliseconds. Aseprite writes it for every
    /// frame; 100, Aseprite's own default, for an exporter that does not.
    duration: u32 = 100,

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

    /// The region this frame occupies in the page: `frame`'s corner with its footprint.
    pub fn pageRect(self: Frame) Rect {
        const footprint = self.pageFootprint();
        return .{ .x = self.frame.x, .y = self.frame.y, .w = footprint.w, .h = footprint.h };
    }
};

/// How a tag plays its frames, in Aseprite's spelling.
pub const Direction = enum {
    /// `from` to `to`.
    forward,
    /// `to` to `from`.
    reverse,
    /// `from` to `to` and back, the ends shown once per turn.
    pingpong,
    /// `to` to `from` and back.
    pingpong_reverse,
};

/// A named run of frames — an animation. Aseprite's `meta.frameTags` entry, by its own field names.
pub const FrameTag = struct {
    name: []const u8,
    /// The first and last frame, inclusive, as indices into `frames`.
    from: u32,
    to: u32,
    direction: Direction = .forward,
    /// How many times it plays before stopping on its last frame — a string, as Aseprite 1.3 writes
    /// it. Absent or "0" plays forever.
    repeat: ?[]const u8 = null,

    /// How many times the tag plays; 0 is forever. `validate` has checked it parses.
    pub fn repeatCount(self: FrameTag) u32 {
        const text = self.repeat orelse return 0;
        return std.fmt.parseInt(u32, text, 10) catch unreachable;
    }

    /// How many frames it holds.
    pub fn frameCount(self: FrameTag) u32 {
        return self.to - self.from + 1;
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
    /// The animations, by name. The format's own spelling, as `spriteSourceSize` is.
    frameTags: []const FrameTag = &.{},
};

const Layout = @This();

frames: []const Frame,
meta: Meta,

/// What a layout that contradicts itself is refused with — `LayoutError`, since `ValidateError` is its
/// metadata's (`MetaData.ValidateError`).
pub const LayoutError = error{
    AtlasImageMissing,
    AtlasPageNotBeside,
    AtlasPageEmpty,
    AtlasFrameEmpty,
    AtlasFrameOutOfBounds,
    AtlasFrameRepeated,
    AtlasFrameDurationZero,
    AtlasTagOutOfRange,
    AtlasTagRepeatInvalid,
    AtlasTagRepeated,
};

/// What `parse` fails with: the JSON, a file that is no layout or a hash export, and `LayoutError`.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ AtlasLayoutInvalid, AtlasFramesNotArray } || LayoutError;

/// Parsed via `std.json.Value` first so that `frames` being an object rather than an array — the
/// `json-hash` export that Aseprite also offers — is `error.AtlasFramesNotArray`, naming the fix,
/// instead of a generic type error. A layout that contradicts itself is refused by name (`Atlas…`
/// errors): a page image unnamed or escaping the layout's directory, a page or frame of no size, a
/// frame outside the page or named twice, a frame of no time, a tag outside the frames or named twice,
/// a repeat that is not a number. Every string is owned by `allocator` and lives exactly as long as
/// it does — pass an arena.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!Layout {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    const object = switch (root) {
        .object => |object| object,
        else => return error.AtlasLayoutInvalid,
    };

    switch (object.get("frames") orelse return error.AtlasLayoutInvalid) {
        .array => {},
        // Aseprite's "hash" export keys frames by filename instead of listing them. Both are valid
        // exports, but only the array form preserves the order the generated indices depend on.
        .object => return error.AtlasFramesNotArray,
        else => return error.AtlasLayoutInvalid,
    }

    const layout = try std.json.parseFromValueLeaky(Layout, allocator, root, .{
        .ignore_unknown_fields = true,
    });
    try layout.validate();
    return layout;
}

/// The rules a layout keeps, as `parse` checks them: see `LayoutError`.
pub fn validate(self: Layout) LayoutError!void {
    if (self.meta.image.len == 0) return error.AtlasImageMissing;
    // Rejected once, at parse, rather than at each join of the page onto the layout's directory.
    if (!pages.isBeside(self.meta.image)) return error.AtlasPageNotBeside;
    if (self.meta.size.w == 0 or self.meta.size.h == 0) return error.AtlasPageEmpty;

    for (self.frames, 0..) |frame, index| {
        const footprint = frame.pageFootprint();
        if (footprint.w == 0 or footprint.h == 0) return error.AtlasFrameEmpty;
        if (frame.frame.x + footprint.w > self.meta.size.w) return error.AtlasFrameOutOfBounds;
        if (frame.frame.y + footprint.h > self.meta.size.h) return error.AtlasFrameOutOfBounds;

        const content = frame.contentRect();
        const untrimmed = frame.untrimmedSize();
        if (content.x + content.w > untrimmed.w) return error.AtlasFrameOutOfBounds;
        if (content.y + content.h > untrimmed.h) return error.AtlasFrameOutOfBounds;

        // Duplicates would collide as generated constants: a compile error far from the cause.
        for (self.frames[0..index]) |earlier| {
            if (std.mem.eql(u8, earlier.filename, frame.filename)) return error.AtlasFrameRepeated;
        }
        // A frame shown for no time would be skipped by every animation, and divides nothing well.
        if (frame.duration == 0) return error.AtlasFrameDurationZero;
    }

    for (self.meta.frameTags, 0..) |tag, index| {
        if (tag.from > tag.to or tag.to >= self.frames.len) return error.AtlasTagOutOfRange;
        if (tag.repeat) |text| _ = std.fmt.parseInt(u32, text, 10) catch return error.AtlasTagRepeatInvalid;
        // A tag's name is what authored data and the generated constants find it by.
        for (self.meta.frameTags[0..index]) |earlier| {
            if (std.mem.eql(u8, earlier.name, tag.name)) return error.AtlasTagRepeated;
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

/// The index of the tag with this name, for authored data naming an animation. A linear scan, as
/// `find` is; the generated `<atlas>_animations` indices are the hot path.
pub fn findTag(self: Layout, name: []const u8) ?u32 {
    for (self.meta.frameTags, 0..) |tag, index| {
        if (std.mem.eql(u8, tag.name, name)) return @intCast(index);
    }
    return null;
}

/// How many mip levels the page may have before its sprites bleed into each other — `pages`' rule
/// over the smallest gap between two frames, each frame's half of the gap being its own extruded
/// edge. A page whose frames touch gets level 0 alone; one frame, a full chain.
///
/// It assumes each frame's padding is its own extrusion, split evenly, as packers write it: the page's
/// layout says where frames are, not what the gutter holds.
pub fn countMipLevels(self: Layout, full: u32) u32 {
    var gap: ?u32 = null;
    for (self.frames, 0..) |a, i| for (self.frames[i + 1 ..]) |b| {
        const between = pages.measureGap(a.pageRect(), b.pageRect());
        gap = if (gap) |smallest| @min(smallest, between) else between;
    };
    return pages.countMipLevels(gap, full);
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

test "frame tags and durations are read as Aseprite writes them" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const layout = try parse(arena.allocator(), test_layout_json);
    try std.testing.expectEqual(@as(usize, 1), layout.meta.frameTags.len);
    const idle = layout.meta.frameTags[layout.findTag("idle").?];
    try std.testing.expectEqual(@as(u32, 0), idle.from);
    try std.testing.expectEqual(@as(u32, 1), idle.to);
    try std.testing.expectEqual(Direction.forward, idle.direction);
    try std.testing.expectEqual(@as(u32, 0), idle.repeatCount());
    try std.testing.expectEqual(@as(u32, 100), layout.frames[1].duration);
    try std.testing.expectEqual(@as(?u32, null), layout.findTag("run"));

    // Aseprite 1.3's own shape: a ping-pong played three times, its repeat a string, a color ignored.
    const pingpong =
        \\{ "frames": [ { "filename": "a", "frame": { "x": 0, "y": 0, "w": 4, "h": 4 }, "duration": 80 },
        \\              { "filename": "b", "frame": { "x": 4, "y": 0, "w": 4, "h": 4 } } ],
        \\  "meta": { "image": "p.png", "size": { "w": 8, "h": 4 },
        \\            "frameTags": [ { "name": "spin", "from": 0, "to": 1, "direction": "pingpong_reverse", "color": "#000000ff", "repeat": "3" } ] } }
    ;
    const spinning = try parse(arena.allocator(), pingpong);
    const spin = spinning.meta.frameTags[0];
    try std.testing.expectEqual(Direction.pingpong_reverse, spin.direction);
    try std.testing.expectEqual(@as(u32, 3), spin.repeatCount());
    try std.testing.expectEqual(@as(u32, 2), spin.frameCount());
    try std.testing.expectEqual(@as(u32, 80), spinning.frames[0].duration);
    // Absent, Aseprite's default.
    try std.testing.expectEqual(@as(u32, 100), spinning.frames[1].duration);
}

test "a tag outside the frames, a tag named twice, a bad repeat and a frame of no time are refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const frames =
        \\"frames": [ { "filename": "a", "frame": { "x": 0, "y": 0, "w": 4, "h": 4 } },
        \\            { "filename": "b", "frame": { "x": 4, "y": 0, "w": 4, "h": 4 } } ],
    ;
    try std.testing.expectError(error.AtlasTagOutOfRange, parse(allocator, "{" ++ frames ++
        \\ "meta": { "image": "p.png", "size": { "w": 8, "h": 4 }, "frameTags": [ { "name": "t", "from": 1, "to": 2 } ] } }
    ));
    try std.testing.expectError(error.AtlasTagOutOfRange, parse(allocator, "{" ++ frames ++
        \\ "meta": { "image": "p.png", "size": { "w": 8, "h": 4 }, "frameTags": [ { "name": "t", "from": 1, "to": 0 } ] } }
    ));
    try std.testing.expectError(error.AtlasTagRepeated, parse(allocator, "{" ++ frames ++
        \\ "meta": { "image": "p.png", "size": { "w": 8, "h": 4 }, "frameTags": [ { "name": "t", "from": 0, "to": 0 }, { "name": "t", "from": 1, "to": 1 } ] } }
    ));
    try std.testing.expectError(error.AtlasTagRepeatInvalid, parse(allocator, "{" ++ frames ++
        \\ "meta": { "image": "p.png", "size": { "w": 8, "h": 4 }, "frameTags": [ { "name": "t", "from": 0, "to": 1, "repeat": "twice" } ] } }
    ));
    try std.testing.expectError(error.AtlasFrameDurationZero, parse(allocator,
        \\{ "frames": [ { "filename": "a", "frame": { "x": 0, "y": 0, "w": 4, "h": 4 }, "duration": 0 } ],
        \\  "meta": { "image": "p.png", "size": { "w": 4, "h": 4 } } }
    ));
}

test "a rotated frame's footprint is its frame transposed" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const layout = try parse(arena.allocator(), test_layout_json);

    // `frame.w/h` are the *unrotated* dimensions, so the pixels occupy h x w in the page: a footprint
    // not transposed fails here. The asymmetric rotated frame in
    // `src/core/assets/frame_shapes_test_atlas.json` is shaped to make the same swap visible.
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
    try std.testing.expectError(error.AtlasFramesNotArray, parse(arena.allocator(), hashed));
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
        error.AtlasPageNotBeside,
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
        error.AtlasPageNotBeside,
        Layout.parse(arena.allocator(), absolute),
    );
}

test "a normal map is named beside its layout, or not at all" {
    try (MetaData{}).validate();
    try (MetaData{ .normal_map = "page_n.png" }).validate();
    try std.testing.expectError(error.AtlasNormalMapNotBeside, (MetaData{ .normal_map = "../page_n.png" }).validate());
    try std.testing.expectError(error.AtlasNormalMapNotBeside, (MetaData{ .normal_map = "/page_n.png" }).validate());
    try std.testing.expectError(error.AtlasNormalMapEmpty, (MetaData{ .normal_map = "" }).validate());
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
    try std.testing.expectError(error.AtlasFrameRepeated, parse(arena.allocator(), duplicate));

    const no_image =
        \\{ "frames": [], "meta": { "image": "", "size": { "w": 1, "h": 1 } } }
    ;
    try std.testing.expectError(error.AtlasImageMissing, parse(arena.allocator(), no_image));

    const empty_page =
        \\{ "frames": [], "meta": { "image": "p.png", "size": { "w": 0, "h": 64 } } }
    ;
    try std.testing.expectError(error.AtlasPageEmpty, parse(arena.allocator(), empty_page));

    const empty_frame =
        \\{ "frames": [ { "filename": "a", "frame": { "x": 0, "y": 0, "w": 4, "h": 0 } } ],
        \\  "meta": { "image": "p.png", "size": { "w": 64, "h": 64 } } }
    ;
    try std.testing.expectError(error.AtlasFrameEmpty, parse(arena.allocator(), empty_frame));

    // Not a layout at all: no object, or one with no frames.
    try std.testing.expectError(error.AtlasLayoutInvalid, parse(arena.allocator(), "[]"));
    try std.testing.expectError(error.AtlasLayoutInvalid, parse(arena.allocator(),
        \\{ "meta": { "image": "p.png", "size": { "w": 64, "h": 64 } } }
    ));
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
    // One frame has no neighbor to bleed into.
    const alone = try pageWith(a,
        \\{"filename":"a","frame":{"x":0,"y":0,"w":16,"h":16}}
    );
    try std.testing.expectEqual(@as(u32, 7), alone.countMipLevels(7));
}
