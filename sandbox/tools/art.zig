//! Generates the sandbox's placeholder pixel art: `zig build sandbox-art`.
//!
//! Writes, under the directory given as the only argument (`sandbox/assets`):
//!
//! - `atlases/platformer.png` and `atlases/platformer.json` — every sprite, 16 px cells, in the
//!   Aseprite array export `src/assets/format/atlas.zig` reads;
//! - `textures/bg_sky.png`, `textures/bg_hills_far.png`, `textures/bg_hills_near.png` — background
//!   layers for `BackgroundPass`, each tiling horizontally.
//!
//! **Drawn from code, so it is reproducible and reviewable.** Every pixel comes from a function below
//! and the "noise" is a hash of the coordinates, so a re-run writes identical bytes and a change to
//! the art is a diff of this file. It is placeholder art for exercising the renderer — readable at
//! a glance, not pretty — and a real artist's export with the same frame names drops in without
//! touching anything else.
//!
//! Opt-in, like `asset-reg`: it writes committed sources, so it is never part of the default build.
//! It never touches a scene or the registry.

const std = @import("std");
const zigimg = @import("zigimg");

const Rgba = [4]u8;

const clear: Rgba = .{ 0, 0, 0, 0 };
const outline: Rgba = .{ 43, 29, 46, 255 };
const white: Rgba = .{ 255, 255, 255, 255 };

/// Atlas cells are 16 px, laid out on a 20 px grid: each cell's edge pixels are repeated 2 px
/// outwards into the gap. Nearest filtering at a fractional camera position can sample one texel
/// past a quad's edge, and without the extrusion that texel is the neighbouring sprite — a seam
/// between ground tiles. With it, the texel is the sprite's own edge again.
const cell = 16;
const pitch = 20;
const extrude = 2;
const columns = 8;

const Sprite = struct {
    name: []const u8,
    width: u32 = cell,
    height: u32 = cell,
    draw: *const fn (*Canvas, u32, u32) void,
};

const sprites = [_]Sprite{
    .{ .name = "player_idle", .draw = playerIdle },
    .{ .name = "player_run", .draw = playerRun },
    .{ .name = "player_jump", .draw = playerJump },
    .{ .name = "ground_top", .draw = groundTop },
    .{ .name = "ground_fill", .draw = groundFill },
    .{ .name = "platform", .draw = platform },
    .{ .name = "crate", .draw = crate },
    .{ .name = "coin", .draw = coin },
    .{ .name = "saw", .draw = saw },
    .{ .name = "bush", .draw = bush },
    .{ .name = "flower", .draw = flower },
    .{ .name = "grass_front", .draw = grassFront },
    .{ .name = "glow", .draw = glow },
    // One white texel, stretched by whoever draws it: contact markers, debug bars.
    .{ .name = "pixel", .width = 1, .height = 1, .draw = solidWhite },
};

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    var args = try init.minimal.args.iterateAllocator(allocator);
    defer args.deinit();
    _ = args.skip();
    const out_dir = args.next() orelse {
        std.debug.print("usage: art <assets directory>\n", .{});
        return error.MissingOutputDirectory;
    };

    try writeAtlas(allocator, io, out_dir);

    var sky = try Canvas.init(allocator, 16, 128);
    defer sky.deinit(allocator);
    drawSky(&sky);
    try writePng(allocator, io, out_dir, "textures/bg_sky.png", sky);

    var far = try Canvas.init(allocator, 128, 48);
    defer far.deinit(allocator);
    drawHills(&far, .{ 120, 150, 196, 255 }, .{ 150, 178, 214, 255 }, 0x51, &.{ .{ 1, 7.0, 0.0 }, .{ 3, 3.0, 1.3 }, .{ 5, 1.5, 0.4 } }, 22);
    try writePng(allocator, io, out_dir, "textures/bg_hills_far.png", far);

    var near = try Canvas.init(allocator, 128, 48);
    defer near.deinit(allocator);
    drawHills(&near, .{ 70, 140, 88, 255 }, .{ 104, 170, 96, 255 }, 0x9e, &.{ .{ 2, 6.0, 2.1 }, .{ 3, 3.0, 0.2 }, .{ 7, 1.2, 1.0 } }, 18);
    try writePng(allocator, io, out_dir, "textures/bg_hills_near.png", near);
}

fn writeAtlas(allocator: std.mem.Allocator, io: std.Io, out_dir: []const u8) !void {
    const rows = (sprites.len + columns - 1) / columns;
    var atlas = try Canvas.init(allocator, columns * pitch, @intCast(rows * pitch));
    defer atlas.deinit(allocator);

    var json: std.Io.Writer.Allocating = .init(allocator);
    defer json.deinit();
    const w = &json.writer;
    try w.writeAll("{\n  \"frames\": [\n");

    for (sprites, 0..) |sprite, index| {
        const x: u32 = @intCast((index % columns) * pitch + extrude);
        const y: u32 = @intCast((index / columns) * pitch + extrude);
        var canvas = try Canvas.init(allocator, sprite.width, sprite.height);
        defer canvas.deinit(allocator);
        sprite.draw(&canvas, sprite.width, sprite.height);
        atlas.blitExtruded(canvas, x, y);

        try w.print(
            \\    {{
            \\      "filename": "{s}",
            \\      "frame": {{ "x": {d}, "y": {d}, "w": {d}, "h": {d} }},
            \\      "rotated": false,
            \\      "trimmed": false,
            \\      "spriteSourceSize": {{ "x": 0, "y": 0, "w": {d}, "h": {d} }},
            \\      "sourceSize": {{ "w": {d}, "h": {d} }},
            \\      "duration": 100
            \\    }}{s}
            \\
        , .{ sprite.name, x, y, sprite.width, sprite.height, sprite.width, sprite.height, sprite.width, sprite.height, if (index + 1 < sprites.len) "," else "" });
    }
    try w.print(
        \\  ],
        \\  "meta": {{
        \\    "app": "sandbox/tools/art.zig",
        \\    "version": "1",
        \\    "image": "platformer.png",
        \\    "format": "RGBA8888",
        \\    "size": {{ "w": {d}, "h": {d} }},
        \\    "scale": "1"
        \\  }}
        \\}}
        \\
    , .{ atlas.width, atlas.height });

    try writePng(allocator, io, out_dir, "atlases/platformer.png", atlas);
    const json_path = try std.fs.path.join(allocator, &.{ out_dir, "atlases/platformer.json" });
    defer allocator.free(json_path);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = json_path, .data = json.written() });
}

fn writePng(allocator: std.mem.Allocator, io: std.Io, out_dir: []const u8, sub_path: []const u8, canvas: Canvas) !void {
    const path = try std.fs.path.join(allocator, &.{ out_dir, sub_path });
    defer allocator.free(path);
    var image = try zigimg.Image.fromRawPixels(allocator, canvas.width, canvas.height, canvas.pixels, .rgba32);
    defer image.deinit(allocator);
    var write_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    try image.writeToFilePath(allocator, io, path, &write_buffer, .{ .png = .{} });
}

const Canvas = struct {
    width: u32,
    height: u32,
    pixels: []u8,

    fn init(allocator: std.mem.Allocator, width: u32, height: u32) !Canvas {
        const pixels = try allocator.alloc(u8, width * height * 4);
        @memset(pixels, 0);
        return .{ .width = width, .height = height, .pixels = pixels };
    }

    fn deinit(self: Canvas, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }

    fn set(self: *Canvas, x: i32, y: i32, colour: Rgba) void {
        if (x < 0 or y < 0 or x >= self.width or y >= self.height) return;
        const i = (@as(usize, @intCast(y)) * self.width + @as(usize, @intCast(x))) * 4;
        self.pixels[i..][0..4].* = colour;
    }

    fn get(self: Canvas, x: u32, y: u32) Rgba {
        const i = (y * self.width + x) * 4;
        return self.pixels[i..][0..4].*;
    }

    fn rect(self: *Canvas, x: i32, y: i32, w: i32, h: i32, colour: Rgba) void {
        var row = y;
        while (row < y + h) : (row += 1) {
            var col = x;
            while (col < x + w) : (col += 1) self.set(col, row, colour);
        }
    }

    /// A filled disc of `radius` about the centre of pixel (cx, cy) offset by half a pixel when
    /// `even` — so a 16 px sprite can have a disc centred exactly between its middle pixels.
    fn disc(self: *Canvas, cx: f32, cy: f32, radius: f32, colour: Rgba) void {
        for (0..self.height) |y| for (0..self.width) |x| {
            const dx = @as(f32, @floatFromInt(x)) + 0.5 - cx;
            const dy = @as(f32, @floatFromInt(y)) + 0.5 - cy;
            if (dx * dx + dy * dy <= radius * radius) self.set(@intCast(x), @intCast(y), colour);
        };
    }

    /// Darken every transparent pixel that touches an opaque one: a one-pixel outline round
    /// whatever has been drawn so far.
    fn outlineShape(self: *Canvas) void {
        var marks: [cell * cell]bool = @splat(false);
        for (0..self.height) |y| for (0..self.width) |x| {
            if (self.get(@intCast(x), @intCast(y))[3] != 0) continue;
            const neighbours = [_][2]i32{ .{ -1, 0 }, .{ 1, 0 }, .{ 0, -1 }, .{ 0, 1 } };
            for (neighbours) |n| {
                const nx = @as(i32, @intCast(x)) + n[0];
                const ny = @as(i32, @intCast(y)) + n[1];
                if (nx < 0 or ny < 0 or nx >= self.width or ny >= self.height) continue;
                if (self.get(@intCast(nx), @intCast(ny))[3] == 255) marks[y * self.width + x] = true;
            }
        };
        for (0..self.height) |y| for (0..self.width) |x| {
            if (marks[y * self.width + x]) self.set(@intCast(x), @intCast(y), outline);
        };
    }

    /// Copy `source` to (x, y) and repeat its edge pixels `extrude` px outwards.
    fn blitExtruded(self: *Canvas, source: Canvas, x: u32, y: u32) void {
        const e: i32 = extrude;
        var sy: i32 = -e;
        while (sy < @as(i32, @intCast(source.height)) + e) : (sy += 1) {
            var sx: i32 = -e;
            while (sx < @as(i32, @intCast(source.width)) + e) : (sx += 1) {
                const cx: u32 = @intCast(std.math.clamp(sx, 0, @as(i32, @intCast(source.width)) - 1));
                const cy: u32 = @intCast(std.math.clamp(sy, 0, @as(i32, @intCast(source.height)) - 1));
                self.set(@as(i32, @intCast(x)) + sx, @as(i32, @intCast(y)) + sy, source.get(cx, cy));
            }
        }
    }
};

/// Deterministic per-pixel noise in [0, 1).
fn hash(x: u32, y: u32, seed: u32) f32 {
    var h = x *% 0x27d4eb2d ^ y *% 0x165667b1 ^ seed *% 0x9e3779b9;
    h ^= h >> 15;
    h *%= 0x85ebca6b;
    h ^= h >> 13;
    return @as(f32, @floatFromInt(h & 0xffff)) / 65536.0;
}

fn shade(colour: Rgba, factor: f32) Rgba {
    var out = colour;
    for (0..3) |i| out[i] = @intFromFloat(std.math.clamp(@as(f32, @floatFromInt(colour[i])) * factor, 0, 255));
    return out;
}

// --- The player: a round little creature, three poses -------------------------------------------

const body: Rgba = .{ 232, 116, 59, 255 };
const body_light: Rgba = .{ 250, 168, 96, 255 };
const pupil: Rgba = .{ 30, 22, 40, 255 };

fn creature(c: *Canvas, lean: i32, squash: i32, feet: [2][2]i32, arms_up: bool) void {
    // Body: a disc, squashed vertically by `squash` pixels, leaning by `lean`.
    const cx: f32 = 8 + @as(f32, @floatFromInt(lean));
    const top: f32 = 3 + @as(f32, @floatFromInt(squash));
    for (0..16) |y| for (0..16) |x| {
        const dx = @as(f32, @floatFromInt(x)) + 0.5 - cx;
        const dy = (@as(f32, @floatFromInt(y)) + 0.5 - (top + 5)) * (5.5 / (5.5 - @as(f32, @floatFromInt(squash)) * 0.5));
        if (dx * dx + dy * dy <= 5.5 * 5.5) c.set(@intCast(x), @intCast(y), body);
    };
    // Highlight up and to the left.
    c.rect(@as(i32, @intFromFloat(cx)) - 3, @as(i32, @intFromFloat(top)) + 2, 2, 2, body_light);
    // Eyes, looking the way it leans.
    const eye_y: i32 = @as(i32, @intFromFloat(top)) + 4;
    const ex: i32 = @as(i32, @intFromFloat(cx)) - 2 + @divTrunc(lean, 2);
    c.rect(ex, eye_y, 2, 3, white);
    c.rect(ex + 3, eye_y, 2, 3, white);
    c.set(ex + 1, eye_y + 1, pupil);
    c.set(ex + 4, eye_y + 1, pupil);
    // Feet.
    for (feet) |f| c.rect(f[0], f[1], 3, 2, shade(body, 0.7));
    if (arms_up) {
        c.rect(@as(i32, @intFromFloat(cx)) - 7, @as(i32, @intFromFloat(top)) + 1, 2, 3, body);
        c.rect(@as(i32, @intFromFloat(cx)) + 5, @as(i32, @intFromFloat(top)) + 1, 2, 3, body);
    }
    c.outlineShape();
}

fn playerIdle(c: *Canvas, _: u32, _: u32) void {
    creature(c, 0, 0, .{ .{ 4, 13 }, .{ 9, 13 } }, false);
}

fn playerRun(c: *Canvas, _: u32, _: u32) void {
    creature(c, 1, 0, .{ .{ 2, 13 }, .{ 11, 12 } }, false);
}

fn playerJump(c: *Canvas, _: u32, _: u32) void {
    creature(c, 0, -1, .{ .{ 5, 12 }, .{ 9, 12 } }, true);
}

// --- Terrain ------------------------------------------------------------------------------------

const grass: Rgba = .{ 90, 181, 82, 255 };
const grass_light: Rgba = .{ 140, 214, 102, 255 };
const dirt: Rgba = .{ 138, 90, 60, 255 };

fn dirtTexel(x: u32, y: u32, seed: u32) Rgba {
    const n = hash(x, y, seed);
    if (n < 0.08) return shade(dirt, 0.7);
    if (n > 0.94) return shade(dirt, 1.2);
    return dirt;
}

fn groundTop(c: *Canvas, _: u32, _: u32) void {
    for (0..16) |y| for (0..16) |x| {
        const xu: u32 = @intCast(x);
        const yu: u32 = @intCast(y);
        // A grass lip four to five pixels deep, the edge wobbling with x. Periodic over 16 px, so
        // adjacent tiles meet without a step.
        const lip: u32 = 4 + @as(u32, @intFromBool(hash(xu, 0, 7) > 0.6));
        const colour = if (yu == 0) grass_light else if (yu < lip) grass else if (yu == lip) shade(grass, 0.6) else dirtTexel(xu, yu, 3);
        c.set(@intCast(x), @intCast(y), colour);
    };
}

fn groundFill(c: *Canvas, _: u32, _: u32) void {
    for (0..16) |y| for (0..16) |x| c.set(@intCast(x), @intCast(y), dirtTexel(@intCast(x), @intCast(y), 3));
}

const wood: Rgba = .{ 176, 122, 74, 255 };

fn platform(c: *Canvas, _: u32, _: u32) void {
    // A plank six pixels deep at the top of the cell; transparent below, so a row of them reads as a
    // thin ledge rather than a block.
    c.rect(0, 0, 16, 6, wood);
    c.rect(0, 0, 16, 1, shade(wood, 1.25));
    c.rect(0, 5, 16, 1, shade(wood, 0.6));
    c.set(3, 2, shade(wood, 0.7));
    c.set(11, 3, shade(wood, 0.7));
    // Bracket nubs underneath, at both ends so neighbours line up.
    c.rect(1, 6, 2, 2, shade(wood, 0.6));
    c.rect(13, 6, 2, 2, shade(wood, 0.6));
}

fn crate(c: *Canvas, _: u32, _: u32) void {
    c.rect(1, 1, 14, 14, wood);
    // Planks: a frame and an X brace.
    c.rect(1, 1, 14, 2, shade(wood, 0.75));
    c.rect(1, 13, 14, 2, shade(wood, 0.75));
    c.rect(1, 1, 2, 14, shade(wood, 0.75));
    c.rect(13, 1, 2, 14, shade(wood, 0.75));
    for (3..13) |i| {
        const ii: i32 = @intCast(i);
        c.set(ii, ii, shade(wood, 0.6));
        c.set(15 - ii, ii, shade(wood, 0.6));
    }
    c.outlineShape();
}

// --- Pickups, hazards and decoration ------------------------------------------------------------

const gold: Rgba = .{ 247, 201, 52, 255 };

fn coin(c: *Canvas, _: u32, _: u32) void {
    c.disc(8, 8, 5.5, shade(gold, 0.75));
    c.disc(8, 8, 4.5, gold);
    c.rect(7, 5, 2, 6, shade(gold, 0.8));
    c.rect(5, 5, 1, 2, white);
    c.outlineShape();
}

const steel: Rgba = .{ 168, 176, 188, 255 };

fn saw(c: *Canvas, _: u32, _: u32) void {
    // Teeth: eight triangles round the rim, then the disc and the hub. Rotated by the game, which is
    // what makes it obvious when a rotation is wrong.
    for (0..16) |y| for (0..16) |x| {
        const dx = @as(f32, @floatFromInt(x)) + 0.5 - 8;
        const dy = @as(f32, @floatFromInt(y)) + 0.5 - 8;
        const r = @sqrt(dx * dx + dy * dy);
        const angle = std.math.atan2(dy, dx);
        const tooth = @mod(angle * 8 / std.math.tau, 1.0);
        if (r <= 5 + 2.5 * (1 - tooth)) c.set(@intCast(x), @intCast(y), steel);
    };
    c.disc(8, 8, 4.5, shade(steel, 0.8));
    c.disc(8, 8, 1.5, outline);
    c.outlineShape();
}

const leaf: Rgba = .{ 62, 150, 74, 255 };

fn bush(c: *Canvas, _: u32, _: u32) void {
    c.disc(5, 11, 4.5, leaf);
    c.disc(11, 11, 4.5, leaf);
    c.disc(8, 8, 5, leaf);
    c.rect(0, 14, 16, 2, clear);
    c.disc(6, 6, 1.5, shade(leaf, 1.35));
    c.disc(11, 9, 1, shade(leaf, 1.35));
    c.outlineShape();
}

fn flower(c: *Canvas, _: u32, _: u32) void {
    c.rect(7, 8, 2, 8, shade(leaf, 0.9));
    c.rect(9, 11, 2, 2, leaf);
    const petal: Rgba = .{ 232, 92, 140, 255 };
    c.disc(8, 4, 1.8, petal);
    c.disc(5, 6, 1.8, petal);
    c.disc(11, 6, 1.8, petal);
    c.disc(8, 8, 1.6, petal);
    c.disc(8, 6, 1.4, gold);
    c.outlineShape();
}

fn grassFront(c: *Canvas, _: u32, _: u32) void {
    // Blades along the bottom edge, different heights, transparent above: drawn in front of the
    // player so its feet disappear into it — the back-to-front check.
    for (0..16) |x| {
        const xu: u32 = @intCast(x);
        const height: u32 = 3 + @as(u32, @intFromFloat(hash(xu, 1, 11) * 6));
        for (0..height) |h| {
            const y: i32 = 15 - @as(i32, @intCast(h));
            const colour = if (h + 1 == height) grass_light else if (xu % 3 == 0) shade(grass, 0.8) else grass;
            c.set(@intCast(x), y, colour);
        }
    }
}

fn glow(c: *Canvas, _: u32, _: u32) void {
    // A soft halo: white falling off to transparent. Every alpha from 0 to 255 appears, which is what
    // makes blending (and blending order) visible where it overlaps the background and the coin.
    for (0..16) |y| for (0..16) |x| {
        const dx = @as(f32, @floatFromInt(x)) + 0.5 - 8;
        const dy = @as(f32, @floatFromInt(y)) + 0.5 - 8;
        const t = std.math.clamp(1 - @sqrt(dx * dx + dy * dy) / 8, 0, 1);
        c.set(@intCast(x), @intCast(y), .{ 255, 244, 200, @intFromFloat(t * t * 255) });
    };
}

fn solidWhite(c: *Canvas, _: u32, _: u32) void {
    c.set(0, 0, white);
}

// --- Backgrounds --------------------------------------------------------------------------------

fn drawSky(c: *Canvas) void {
    // Top to horizon: deep blue to pale, in hard bands with a dithered edge between each — pixel art
    // rather than a smooth gradient, which nearest filtering would show as uneven steps anyway.
    const top: Rgba = .{ 74, 128, 214, 255 };
    const bottom: Rgba = .{ 196, 226, 246, 255 };
    const bands = 8;
    for (0..c.height) |y| for (0..c.width) |x| {
        const t = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(c.height));
        const band_f = t * bands;
        var band: f32 = @floor(band_f);
        // Checkerboard dither in the last quarter of each band.
        if (band_f - band > 0.75 and (x + y) % 2 == 0) band += 1;
        const k = std.math.clamp(band / (bands - 1), 0, 1);
        var colour: Rgba = undefined;
        for (0..3) |i| colour[i] = @intFromFloat(@as(f32, @floatFromInt(top[i])) * (1 - k) + @as(f32, @floatFromInt(bottom[i])) * k);
        colour[3] = 255;
        c.set(@intCast(x), @intCast(y), colour);
    };
}

/// A row of hills, periodic across the image's width so the layer tiles: the ridge height is a sum
/// of sines with a whole number of cycles each. Transparent above the ridge.
fn drawHills(c: *Canvas, base: Rgba, ridge: Rgba, seed: u32, waves: []const [3]f32, mean: f32) void {
    for (0..c.width) |x| {
        const u = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(c.width)) * std.math.tau;
        var height = mean;
        for (waves) |w| height += w[1] * @sin(u * w[0] + w[2]);
        const crest: u32 = @intFromFloat(@max(0, @as(f32, @floatFromInt(c.height)) - height));
        for (crest..c.height) |y| {
            const depth = y - crest;
            const colour = if (depth < 2) ridge else if (hash(@intCast(x), @intCast(y), seed) < 0.05) shade(base, 0.9) else base;
            c.set(@intCast(x), @intCast(y), colour);
        }
    }
}
