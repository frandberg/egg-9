//! The 2D renderer's golden-image tests, one root of `zig build test-golden`.
//!
//! One fixed scene, drawn through the engine's real render path — `Renderer2D`: background, then
//! sprites into its scene images, then the blit onto a readable offscreen output — on a headless device, read back
//! with `CommandBuffer.copyOffscreenTargetToBuffer`, and checked two ways:
//!
//! - **Probes**: a handful of pixels whose values are derived by hand in the comments beside them,
//!   independent of any file. These are what make the test able to fail on a fresh checkout: a
//!   reference generated from broken code would agree with that code, the probes would not.
//! - **The reference** (`references/scene.png`): every pixel, to `tolerance`. Catches what no probe
//!   names — a quad one pixel out, a texel bleeding across a boundary, a pass that stopped clearing.
//!
//! `EGG9_UPDATE_GOLDEN=1 zig build test-golden` rewrites the reference; look at it before committing.
//! On a mismatch the render is written beside the reference as `scene.<backend>.actual.png`, which is
//! ignored by git. Every backend is compared with the one reference (`reference.zig`).
//!
//! The scene is laid out so that what it pins is legible in the image itself:
//!
//! ```
//!  +-----------------+-----------------+   64 x 64, one world unit per pixel, origin centered.
//!  | orientation     | atlas sub-rect, |
//!  | R G             | plain and       |
//!  | B W             | rotated         |
//!  +-----------------+-----------------+
//!  | depth order:    | sRGB tint  |    |
//!  | blue far,       |            |    |
//!  | red near        |     green, yellow at equal z
//!  +-----------------+-----------------+
//! ```

const std = @import("std");
const engine = @import("egg-9");
const asset = @import("asset");
const gpu_backend = @import("gpu_backend");
const reference = @import("reference.zig");
const pipeline_fixtures = @import("fixtures");

const math = engine.math;
const Gpu = engine.Gpu;

const size = math.Size2Du{ .width = 64, .height = 64 };
const reference_path = "tests/rendering/references/scene.png";

// `reference.tolerance` (2 per channel) is small next to anything this test exists to catch: a
// missing or doubled sRGB encode moves the tint quad by 70+, a swapped blend order moves the overlap
// by ~50.

test "the scene renders as the reference, through a hardware-sRGB output" {
    try expectScene(1, .r8g8b8a8_srgb);
}

test "the scene renders as the reference, through a shader-encoded output" {
    // A unorm output makes the post pass encode in `post.frag` instead. Surfaces are commonly sRGB,
    // so this may be the only place the branch runs; both must match the *same* image.
    try expectScene(1, .r8g8b8a8_unorm);
}

test "the readback is of the frame that drew the scene, at depth 3" {
    // Earlier slots hold a decoy frame. A copy that read the wrong slot's image returns the decoy.
    try expectScene(3, .r8g8b8a8_srgb);
}

test "each quad is filtered as it asks, nearest and linear in one frame" {
    // A black-and-white 2x1 texture on two 16x16 quads side by side, so each texel covers 8x8
    // pixels: the left quad nearest, the right one linear. Pixel column 7's center is at u = 7.5/16,
    // texel coordinate 0.9375, just short of the boundary; column 8 is just past it, 1.0625. Nearest
    // takes no part of the next texel at either. Linear takes 0.4375 of white at the first (0.9375 -
    // 0.5) and 0.5625 at the second — decoded first, since the texture is sRGB, so 0.4375 linear,
    // encoded 255 * srgb(0.4375) = 176.6, and 0.5625 → 197.6. The texture has one row, and the
    // sampler clamps, so v plays no part.
    //
    // One frame, because which sampler a quad gets is the subject: a pass with one sampler for the
    // frame fails one pair or the other, whichever it picked.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const halves = try Fixtures.texture(gpu, 2, 1, Fixtures.blackWhite);
    defer gpu.destroyTexture(halves);
    try Fixtures.waitForUploads(gpu);

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    // Columns 0..15 and 16..31, every row.
    try renderer.draw(.{ .transform = quad(-8, 0, 0.5, 16), .texture = halves, .filter = .nearest });
    try renderer.draw(.{ .transform = quad(8, 0, 0.5, 16), .texture = halves, .filter = .linear });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 7, .row = 3, .rgba = Fixtures.black, .what = "nearest quad, before the texel boundary" },
        .{ .column = 8, .row = 3, .rgba = Fixtures.white, .what = "nearest quad, after the texel boundary" },
        .{ .column = 23, .row = 3, .rgba = .{ 177, 177, 177, 255 }, .what = "linear quad, before the texel boundary" },
        .{ .column = 24, .row = 3, .rgba = .{ 198, 198, 198, 255 }, .what = "linear quad, after the texel boundary" },
    });
}

test "a BC7 texture is drawn as its blocks say, the last row of blocks past its edge included" {
    // An 8x5 BC7 texture: two blocks across and two down, the second row of blocks holding one row of
    // texels and three past the edge. Each block is mode 6 with both endpoints one color and every
    // index 0 (`solidBc7Block`), so every texel of it is exactly that color: red, green, blue, white,
    // each channel odd so the shared p-bit of 1 writes it whole.
    //
    // Drawn nearest on a 32x15 quad: a texel is 4 pixels wide and 3 tall, block column 0 pixels 0..15
    // and column 1 16..31, texel row 4 — the partial block row — pixel rows 12..14. A copy that lays a
    // level out by texels, or drops the last row of blocks, puts the wrong colors or none there.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const red = [4]u8{ 255, 1, 1, 255 };
    const green = [4]u8{ 1, 255, 1, 255 };
    const blue = [4]u8{ 1, 1, 255, 255 };
    const blocks = [2][2][16]u8{ .{ solidBc7Block(red), solidBc7Block(green) }, .{ solidBc7Block(blue), solidBc7Block(Fixtures.white) } };
    const texture = try gpu.createTexture(.{ .size = .{ .width = 8, .height = 5 }, .format = .bc7_srgb_block });
    defer gpu.destroyTexture(texture);
    const write = try gpu.beginTextureWrite(texture, .{ .chain = .{ .levels = 1 } });
    errdefer gpu.cancelTextureWrite(write);
    const level = write.levels.constSlice()[0];
    try std.testing.expectEqual(@as(u32, 2), level.rows);
    for (blocks, 0..) |row, y| @memcpy(level.bytes[y * level.bytes_per_row ..][0..32], std.mem.asBytes(&row));
    try gpu.endTextureWrite(write);
    try Fixtures.waitForUploads(gpu);

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    try renderer.draw(.{ .transform = .{ .position = .{ .x = 0, .y = 0.5, .z = 0.5 }, .scale = .{ .x = 32, .y = 15 }, .rotation = 0 }, .texture = texture, .filter = .nearest });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 7, .row = 5, .rgba = red, .what = "first block" },
        .{ .column = 24, .row = 5, .rgba = green, .what = "second block across" },
        .{ .column = 7, .row = 13, .rgba = blue, .what = "first block of the row past the edge" },
        .{ .column = 24, .row = 13, .rgba = Fixtures.white, .what = "last block" },
    });
}

/// A BC7 block of one color: mode 6 — the mode's bit, then each channel's two 7-bit endpoints, then
/// the two p-bits, then the indices, least significant bit first — both endpoints `rgba` and every
/// index 0. Endpoint 0 is a channel's top seven bits and the p-bit its last, so each channel must be
/// odd, with the p-bit 1.
fn solidBc7Block(rgba: [4]u8) [16]u8 {
    var bits: u128 = 1 << 6;
    var at: u7 = 7;
    for (rgba) |channel| {
        std.debug.assert(channel % 2 == 1);
        bits |= @as(u128, channel >> 1) << at;
        bits |= @as(u128, channel >> 1) << (at + 7);
        at += 14;
    }
    bits |= @as(u128, 0b11) << 63;
    var block: [16]u8 = undefined;
    std.mem.writeInt(u128, &block, bits, .little);
    return block;
}

test "each background layer is filtered as it asks" {
    // The same 2x1 texture as two background bands, one tile 16x8 each, at x 0 of the world: the
    // nearest layer from world y 0 to 8 (rows 0..7), the linear one from -8 to 0 (rows 8..15). The
    // camera sits at the origin, so pixel column c is at world x c - 15.5, and columns 23 and 24 sit
    // either side of the texel boundary at x 8 — the same 0.9375 and 1.0625 as the quads above, and
    // the same bytes. Each layer pushes its own sampler, so one draw call apart is all that keeps
    // them from sharing one.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const halves = try Fixtures.texture(gpu, 2, 1, Fixtures.blackWhite);
    defer gpu.destroyTexture(halves);
    try Fixtures.waitForUploads(gpu);

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    const tile = math.Vec2f{ .x = 16, .y = 8 };
    try renderer.drawBackground(.{ .texture = halves, .tile_size = tile, .repeat_y = false, .filter = .nearest });
    try renderer.drawBackground(.{ .texture = halves, .tile_size = tile, .offset = .{ .x = 0, .y = -8 }, .repeat_y = false, .filter = .linear });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 23, .row = 3, .rgba = Fixtures.black, .what = "nearest layer, before the texel boundary" },
        .{ .column = 24, .row = 3, .rgba = Fixtures.white, .what = "nearest layer, after the texel boundary" },
        .{ .column = 23, .row = 12, .rgba = .{ 177, 177, 177, 255 }, .what = "linear layer, before the texel boundary" },
        .{ .column = 24, .row = 12, .rgba = .{ 198, 198, 198, 255 }, .what = "linear layer, after the texel boundary" },
    });
}

test "a quad drawn at half size samples its first mip level, and one without levels aliases" {
    // A 16x16 checker of single black and white texels on an 8x8 quad: two texels to a pixel, so the
    // sampler's level is exactly 1. The checker's level 1 is not its true average but a marker gray,
    // sRGB 100 — written by hand here, so a pixel of 100 can only have come from level 1, and a
    // computed average would be no proof of anything. The post pass encodes what was decoded, so 100 comes
    // back as 100. The same checker with no level 1 can only show its own texels: black or white,
    // whichever of two a pixel center's coordinate falls on — the aliasing mipmaps exist to remove.
    // Both quads nearest: a nearest sampler still blends between levels, and stays crisp within one.
    // The quads span columns 4..11 and 20..27, rows 4..11.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const mipped = try Fixtures.checker(gpu, 2);
    defer gpu.destroyTexture(mipped);
    const flat = try Fixtures.checker(gpu, 1);
    defer gpu.destroyTexture(flat);
    try Fixtures.waitForUploads(gpu);

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    try renderer.draw(.{ .transform = quad(-8, 0, 0.5, 8), .texture = mipped, .filter = .nearest });
    try renderer.draw(.{ .transform = quad(8, 0, 0.5, 8), .texture = flat, .filter = .nearest });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 6, .row = 6, .rgba = Fixtures.marker, .what = "mipped quad, level 1" },
        .{ .column = 9, .row = 9, .rgba = Fixtures.marker, .what = "mipped quad, level 1, elsewhere" },
    });
    for ([_][2]usize{ .{ 22, 6 }, .{ 25, 9 } }) |at| try expectBlackOrWhite(&pixels, at[0], at[1]);
}

test "a background layer drawn at half size samples its first mip level" {
    // The same checker as a repeating layer whose 16-texel tile is 8 world units, at one unit to a
    // pixel: level 1 again, everywhere — the marker gray over the whole output. A layer repeating in
    // both directions discards nothing, so this says nothing of a band's edge rows: sampling before the
    // discard is what keeps their level right, and a wrong one is undefined behavior no probe can
    // reliably show (`src/engine/CLAUDE.md`, the background pass).
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const mipped = try Fixtures.checker(gpu, 2);
    defer gpu.destroyTexture(mipped);
    try Fixtures.waitForUploads(gpu);

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    try renderer.drawBackground(.{ .texture = mipped, .tile_size = .{ .x = 8, .y = 8 }, .filter = .nearest });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 3, .row = 3, .rgba = Fixtures.marker, .what = "mipped layer, level 1" },
        .{ .column = 28, .row = 12, .rgba = Fixtures.marker, .what = "mipped layer, level 1, elsewhere" },
    });
}

/// A pixel that is one of the checker's own texels, as unmipped minification leaves it.
fn expectBlackOrWhite(pixels: []const u8, column: usize, row: usize) !void {
    const got = pixels[(row * filter_size.width + column) * 4 ..][0..4];
    if (reference.withinTolerance(got, &Fixtures.black) or reference.withinTolerance(got, &Fixtures.white)) return;
    std.debug.print("unmipped quad at ({}, {}): got {any}, expected black or white\n", .{ column, row, got.* });
    return error.ProbeMismatch;
}

test "a quad with no texture is its tint, exactly" {
    // A solid quad (`texture = null`) samples nothing, so its color is its tint, encoded once: the
    // scene's tint probe's (0.314, 0.153, 0.107), so (152, 109, 92). Beside it a magenta texture, made
    // first so that it is index 0 of the table — the index a solid quad's word carries, unread. A
    // shader that ignored the solid flag would sample it: magenta times the tint, (152, 0, 92).
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const magenta = try Fixtures.texture(gpu, 1, 1, struct {
        fn at(_: usize, _: usize) [4]u8 {
            return Fixtures.magenta;
        }
    }.at);
    defer gpu.destroyTexture(magenta);
    try Fixtures.waitForUploads(gpu);
    // The precondition the test needs: with another texture at index 0 — white, say — a shader
    // ignoring the flag would sample that and pass.
    try std.testing.expectEqual(@as(u32, 0), try gpu.textureIndex(magenta));

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    const tint = engine.math.Color{ .r = 0.314, .g = 0.153, .b = 0.107, .a = 1 };
    // Columns 0..15 and 16..31.
    try renderer.draw(.{ .transform = quad(-8, 0, 0.5, 16), .texture = null, .tint = tint });
    try renderer.draw(.{ .transform = quad(8, 0, 0.5, 16), .texture = magenta });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 4, .row = 8, .rgba = .{ 152, 109, 92, 255 }, .what = "solid quad, its tint" },
        .{ .column = 20, .row = 8, .rgba = Fixtures.magenta, .what = "textured quad beside it" },
    });
}

test "a distance-field quad is its tint inside the edge, nothing outside it, and between on it" {
    // A 16x16 `r8_unorm` field of a disc centered on texel (7.5, 7.5), radius 5: a texel holds
    // 128 + 32·(5 − r), clamped, r its center's distance from the disc's — the baker's encoding, the
    // edge at 128 and four texels of range each side. Drawn 1:1 on columns 0..15, rows 0..15 (the
    // flat-filter helper's camera), so each pixel samples its texel's center exactly:
    // - pixel (7, 7), r = 0.71: 255, far inside, the gradient flat — exactly the tint, the scene's tint
    //   probe's (0.314, 0.153, 0.107) encoded once, (152, 109, 92);
    // - pixel (0, 0), r = 10.6: 0, far outside — exactly the clear color, 0.1, (89, 89, 89);
    // - pixel (12, 7), r = 5: 128, on the edge; its neighbors one pixel across read 96 and 160, so the
    //   edge spans that pixel and the tint covers it about half: linear (0.21, 0.13, 0.10), around
    //   (126, 100, 90) — checked as strictly between, since the exact share depends on how the device
    //   forms its derivatives.
    // Sampled as a color instead, the center is the red channel alone times the tint (152, 0, 0) and
    // the corner opaque black: each probe fails.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const side = 16;
    var bytes: [side * side]u8 = undefined;
    for (0..side) |y| for (0..side) |x| {
        const dx = @as(f32, @floatFromInt(x)) + 0.5 - 7.5;
        const dy = @as(f32, @floatFromInt(y)) + 0.5 - 7.5;
        const value = 128 + 32 * (5 - @sqrt(dx * dx + dy * dy));
        bytes[y * side + x] = @intFromFloat(std.math.clamp(@round(value), 0, 255));
    };
    try std.testing.expectEqual(@as(u8, 128), bytes[7 * side + 12]);
    const field = try gpu.createTexture(.{ .size = .{ .width = side, .height = side }, .format = .r8_unorm });
    defer gpu.destroyTexture(field);
    try gpu.uploadTextureSlice(field, .{ .width = side, .height = side }, &bytes);
    try Fixtures.waitForUploads(gpu);

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    const tint = engine.math.Color{ .r = 0.314, .g = 0.153, .b = 0.107, .a = 1 };
    // 32 of a byte's 255 a texel: the distance runs 0 to 1 over 255/32 texels.
    try renderer.draw(.{ .transform = quad(-8, 0, 0.5, side), .texture = field, .tint = tint, .coverage = .{ .distance_field = .{ .range = 255.0 / 32.0 } } });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 7, .row = 7, .rgba = .{ 152, 109, 92, 255 }, .what = "inside the edge, the tint" },
        .{ .column = 0, .row = 0, .rgba = .{ 89, 89, 89, 255 }, .what = "outside the edge, the clear" },
    });
    const edge = pixels[(7 * filter_size.width + 12) * 4 ..][0..4];
    if (!(edge[0] > 89 + 10 and edge[0] < 152 - 10 and edge[1] > 89 + 3 and edge[1] < 109 - 3)) {
        std.debug.print("on the edge at (12, 7): got {any}, expected between the clear and the tint\n", .{edge.*});
        return error.ProbeMismatch;
    }
}

test "a distance-field quad drawn smaller than its texels covers each pixel by how much of it is inside" {
    // A straight edge at x = 29 texels across a 64x64 field, inside to the right, its distance 32 of a
    // byte's 255 a texel (a range of 255/32, near 8), 128 on the edge, drawn white on a 16x16 quad:
    // four texels to a pixel, columns 0..15, so column c spans texels 4c to 4c + 4. The field has one
    // level, so every sample reads it. Each quarter of a pixel is two texels, which the distance
    // crosses by 0.251. Probes, by hand:
    // - column 7 spans texels 28..32, three quarters of it inside. Its quarters' centers are at 29, on
    //   the edge (the texels either side, 112 and 144, interpolated to 128: 0.502, half the quarter
    //   inside), and at 31, inside (176 and 208: 0.753, past the quarter's span: all of it). Their mean,
    //   0.754, covers it: white over the clear's 0.1 by that is linear 0.779, encoded (228, 228, 228);
    // - column 6, texels 24..28, wholly outside: its quarters at 25 and 27 read 0 and 0.251, a whole
    //   span outside the edge — the clear, (89, 89, 89);
    // - column 8, texels 32..36, wholly inside: white, (255, 255, 255).
    // One sample at column 7's center (0.627), edged over the distance's change toward column 6 (0.5)
    // by `smoothstep`, gives 0.84: (239, 239, 239) — a hard edge, which breaks text up zoomed out.
    // The range ignored, each quarter spread over the field's whole distance, gives 0.63 and
    // (213, 213, 213), and column 6 not the clear.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const side = 64;
    var bytes: [side * side]u8 = undefined;
    for (0..side) |y| for (0..side) |x| {
        const value = 128 + 32 * (@as(f32, @floatFromInt(x)) + 0.5 - 29);
        bytes[y * side + x] = @intFromFloat(std.math.clamp(value, 0, 255));
    };
    try std.testing.expectEqual(@as(u8, 112), bytes[28]);
    try std.testing.expectEqual(@as(u8, 144), bytes[29]);
    const field = try gpu.createTexture(.{ .size = .{ .width = side, .height = side }, .format = .r8_unorm });
    defer gpu.destroyTexture(field);
    try gpu.uploadTextureSlice(field, .{ .width = side, .height = side }, &bytes);
    try Fixtures.waitForUploads(gpu);

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    try renderer.draw(.{ .transform = quad(-8, 0, 0.5, 16), .texture = field, .tint = .white, .coverage = .{ .distance_field = .{ .range = 255.0 / 32.0 } } });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 7, .row = 7, .rgba = .{ 228, 228, 228, 255 }, .what = "three quarters inside, three quarters covered" },
        .{ .column = 6, .row = 7, .rgba = .{ 89, 89, 89, 255 }, .what = "wholly outside, the clear" },
        .{ .column = 8, .row = 7, .rgba = .{ 255, 255, 255, 255 }, .what = "wholly inside, the tint" },
    });
}

test "an ellipse quad covers the ellipse inscribed in it, its edge over a pixel, and leaves its hole" {
    // Two 16x16 solid quads cut to their ellipses, one world unit a pixel: a disc on columns 0..15 and
    // a ring of hole 0.5 on columns 16..31, rows 0..15, each centered on a pixel corner — (8, 8) and
    // (24, 8) — radius 8, so `d` is a pixel center's distance over 8 and moves 1/8 a pixel: the edge
    // spans d 0.9375..1.0625, the ring's inner edge 0.4375..0.5625. Probes, by hand:
    // - (7, 7), d = 0.09: the disc's tint exactly, (152, 109, 92) — and the ring's hole at (23, 7), and
    //   at (26, 7), d = 0.32, the clear exactly, (89, 89, 89);
    // - (14, 7) and (30, 7), d = 0.82: inside both, the tint exactly;
    // - (0, 0), d = 1.33, and (15, 2), d = 1.16: the quad's corners outside the disc, the clear — a quad
    //   drawn square would be the tint there;
    // - (15, 10), d = 0.99, on the edge: covered about two thirds, linear (0.24, 0.13, 0.10), near
    //   (134, 102, 90) — checked as strictly between, the exact share being the device's derivatives'.
    // Then a textured quad, a 1x1 magenta texture drawn from half its source rect, cut to its ellipse:
    // the texel inside and the clear in its corner. The ellipse is the quad's own whatever its source:
    // (19, 3), d = 0.8 up and left of the center, is inside it, where an ellipse cut by the texcoords —
    // centered on the quad's bottom-right corner by this source — would leave it clear.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    const tint = engine.math.Color{ .r = 0.314, .g = 0.153, .b = 0.107, .a = 1 };
    try renderer.draw(.{ .transform = quad(-8, 0, 0.5, 16), .texture = null, .tint = tint, .coverage = .{ .ellipse = .{} } });
    try renderer.draw(.{ .transform = quad(8, 0, 0.5, 16), .texture = null, .tint = tint, .coverage = .{ .ellipse = .{ .hole = 0.5 } } });

    const camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) };
    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, camera, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 7, .row = 7, .rgba = .{ 152, 109, 92, 255 }, .what = "the disc's center, the tint" },
        .{ .column = 14, .row = 7, .rgba = .{ 152, 109, 92, 255 }, .what = "inside the disc's edge, the tint" },
        .{ .column = 0, .row = 0, .rgba = .{ 89, 89, 89, 255 }, .what = "the disc's corner, the clear" },
        .{ .column = 15, .row = 2, .rgba = .{ 89, 89, 89, 255 }, .what = "outside the disc's edge, the clear" },
        .{ .column = 23, .row = 7, .rgba = .{ 89, 89, 89, 255 }, .what = "the ring's center, the clear" },
        .{ .column = 26, .row = 7, .rgba = .{ 89, 89, 89, 255 }, .what = "inside the ring's hole, the clear" },
        .{ .column = 30, .row = 7, .rgba = .{ 152, 109, 92, 255 }, .what = "the ring's band, the tint" },
    });
    const edge = pixels[(10 * filter_size.width + 15) * 4 ..][0..4];
    if (!(edge[0] > 89 + 10 and edge[0] < 152 - 10 and edge[1] > 89 + 3 and edge[1] < 109 - 3)) {
        std.debug.print("on the disc's edge at (15, 10): got {any}, expected between the clear and the tint\n", .{edge.*});
        return error.ProbeMismatch;
    }

    const magenta = try Fixtures.texture(gpu, 1, 1, struct {
        fn at(_: usize, _: usize) [4]u8 {
            return Fixtures.magenta;
        }
    }.at);
    defer gpu.destroyTexture(magenta);
    try Fixtures.waitForUploads(gpu);
    const half = math.Rectf{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0.5, .height = 0.5 } };
    try renderer.draw(.{ .transform = quad(8, 0, 0.5, 16), .texture = magenta, .source = half, .coverage = .{ .ellipse = .{} } });
    try renderSmall(backend, &renderer, group, camera, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 23, .row = 7, .rgba = Fixtures.magenta, .what = "a textured ellipse's center, the texel" },
        .{ .column = 30, .row = 7, .rgba = Fixtures.magenta, .what = "inside a textured ellipse's edge, the texel" },
        .{ .column = 16, .row = 0, .rgba = .{ 89, 89, 89, 255 }, .what = "a textured ellipse's corner, the clear" },
        .{ .column = 19, .row = 3, .rgba = Fixtures.magenta, .what = "a textured ellipse, the quad's own whatever its source" },
    });
}

test "an outlined rectangle is a band inside its edge, each pixel of it drawn once" {
    // A 16x16 rectangle with a 3-wide stroke through `shape.draw`, on columns 0..15 and rows 0..15:
    // its band columns 0..2 and 13..15 and rows 0..2 and 13..15, its hole between. Drawn at half alpha,
    // so a pixel two of its quads both cover would show: the tint (0.314, 0.153, 0.107) at 0.5 over the
    // clear's 0.1 is linear (0.207, 0.127, 0.104), (126, 100, 91); over itself again (140, 104, 91).
    // Probes, by hand: each side and each corner the band, once; inside the stroke's inner edge and
    // outside its outer edge the clear, (89, 89, 89).
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    try engine.renderer2d.shape.draw(&renderer, .{
        .transform = quad(-8, 0, 0.5, 16),
        .color = .{ .r = 0.314, .g = 0.153, .b = 0.107, .a = 0.5 },
        .outline = 3,
    });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    const band = [4]u8{ 126, 100, 91, 255 };
    const clear = [4]u8{ 89, 89, 89, 255 };
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 7, .row = 1, .rgba = band, .what = "the top side" },
        .{ .column = 7, .row = 14, .rgba = band, .what = "the bottom side" },
        .{ .column = 1, .row = 7, .rgba = band, .what = "the left side" },
        .{ .column = 14, .row = 7, .rgba = band, .what = "the right side" },
        .{ .column = 0, .row = 0, .rgba = band, .what = "the top-left corner, once" },
        .{ .column = 2, .row = 13, .rgba = band, .what = "the bottom-left corner's inner pixel, once" },
        .{ .column = 15, .row = 15, .rgba = band, .what = "the bottom-right corner, once" },
        .{ .column = 3, .row = 7, .rgba = clear, .what = "just inside the stroke" },
        .{ .column = 7, .row = 3, .rgba = clear, .what = "just below the top side" },
        .{ .column = 7, .row = 7, .rgba = clear, .what = "the hole's middle" },
        .{ .column = 16, .row = 7, .rgba = clear, .what = "just outside the edge" },
    });
}

test "a screen quad lands on the output's pixels whatever the camera does, encoded once" {
    // A 4x4 solid quad in the screen layer centered on (6, 6) — pixels 4..7 from the bottom-left of a
    // 32x16 output, so columns 4..7 and rows 8..11 counted from the top — and a world quad the camera
    // sees at the output's center. The camera is moved far off and zoomed: a screen quad drawn through
    // it would land nowhere near. Probes, by hand:
    // - inside the screen quad, its tint encoded once — the scene's tint probe's (152, 109, 92) —
    //   through an sRGB output (the hardware encodes) and a unorm one (the shader must);
    // - beside it, the clear, (89, 89, 89), so it did not grow;
    // - the world quad, magenta times white, where the camera puts it.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    var camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 3.0 } }) };
    camera.setTransform(.fromTransform2D(.{ .position = .{ .x = 500, .y = -300, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 }));
    const tint = engine.math.Color{ .r = 0.314, .g = 0.153, .b = 0.107, .a = 1 };

    for ([_]Gpu.Format.Color{ .r8g8b8a8_srgb, .r8g8b8a8_unorm }) |format| {
        var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
        defer renderer.deinit();
        const group = try renderer.createGroup();
        try renderer.drawScreen(.{ .transform = quad(6, 6, 0, 4), .texture = null, .tint = tint });
        try renderer.draw(.{ .transform = quad(500, -300, 0.5, 2), .texture = null, .tint = .{ .r = 1, .g = 0, .b = 1, .a = 1 } });
        var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
        try renderSized(backend, &renderer, group, camera, filter_size, format, &pixels);
        try expectProbeSet(&pixels, filter_size.width, &.{
            .{ .column = 4, .row = 11, .rgba = .{ 152, 109, 92, 255 }, .what = "screen quad, bottom-left pixel" },
            .{ .column = 7, .row = 8, .rgba = .{ 152, 109, 92, 255 }, .what = "screen quad, top-right pixel" },
            .{ .column = 8, .row = 8, .rgba = .{ 89, 89, 89, 255 }, .what = "beside the screen quad" },
            .{ .column = 3, .row = 11, .rgba = .{ 89, 89, 89, 255 }, .what = "left of the screen quad" },
            .{ .column = 16, .row = 8, .rgba = Fixtures.magenta, .what = "the world quad, at the camera's center" },
        });
    }
}

test "a clipped quad draws only inside its clip, and what follows unclipped draws everywhere again" {
    // On the screen layer of a 32x16 sRGB output, in this order:
    // - a white quad over the whole output, clipped to columns 4..11 and rows 2..7 from the top;
    // - another, clipped to a rectangle from (-10, -10) 12 by 13, which the target cuts to columns
    //   0..1 and rows 0..2;
    // - a 2x2 red quad, unclipped, centered on (21, 3) from the bottom-left: columns 20..21 and rows
    //   12..13 from the top — drawn only if the scissor goes back to the whole target;
    // - a white quad over the whole output, clipped to a rectangle wholly off it: nothing.
    // Probes, by hand: white (255) inside each clip, red (255, 0, 0) where the red quad is, and the
    // clear, (89, 89, 89), just outside each clip's edges.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    const camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) };
    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    const whole: math.Transform2D = .{ .position = .{ .x = 16, .y = 8, .z = 0 }, .scale = .{ .x = 32, .y = 16 }, .rotation = 0 };
    try renderer.drawScreen(.{ .transform = whole, .texture = null, .clip = .{ .origin = .{ .x = 4, .y = 2 }, .size = .{ .width = 8, .height = 6 } } });
    try renderer.drawScreen(.{ .transform = whole, .texture = null, .clip = .{ .origin = .{ .x = -10, .y = -10 }, .size = .{ .width = 12, .height = 13 } } });
    try renderer.drawScreen(.{ .transform = quad(21, 3, 0, 2), .texture = null, .tint = .{ .r = 1, .g = 0, .b = 0, .a = 1 } });
    try renderer.drawScreen(.{ .transform = whole, .texture = null, .clip = .{ .origin = .{ .x = 40, .y = 0 }, .size = .{ .width = 8, .height = 8 } } });
    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSized(backend, &renderer, group, camera, filter_size, .r8g8b8a8_srgb, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 4, .row = 2, .rgba = .{ 255, 255, 255, 255 }, .what = "the first clip's top-left pixel" },
        .{ .column = 11, .row = 7, .rgba = .{ 255, 255, 255, 255 }, .what = "the first clip's bottom-right pixel" },
        .{ .column = 3, .row = 2, .rgba = .{ 89, 89, 89, 255 }, .what = "left of the first clip" },
        .{ .column = 12, .row = 7, .rgba = .{ 89, 89, 89, 255 }, .what = "right of the first clip" },
        .{ .column = 4, .row = 8, .rgba = .{ 89, 89, 89, 255 }, .what = "below the first clip" },
        .{ .column = 0, .row = 0, .rgba = .{ 255, 255, 255, 255 }, .what = "the cut clip's top-left pixel" },
        .{ .column = 1, .row = 2, .rgba = .{ 255, 255, 255, 255 }, .what = "the cut clip's bottom-right pixel" },
        .{ .column = 2, .row = 0, .rgba = .{ 89, 89, 89, 255 }, .what = "right of the cut clip" },
        .{ .column = 0, .row = 3, .rgba = .{ 89, 89, 89, 255 }, .what = "below the cut clip" },
        .{ .column = 20, .row = 12, .rgba = .{ 255, 0, 0, 255 }, .what = "the unclipped quad after the clipped ones" },
        .{ .column = 21, .row = 13, .rgba = .{ 255, 0, 0, 255 }, .what = "the unclipped quad, its other corner" },
        .{ .column = 30, .row = 14, .rgba = .{ 89, 89, 89, 255 }, .what = "nothing from the clip off the output" },
    });
}

test "a frame that fails draws nothing it recorded in the next" {
    // A screen quad recorded, then a `render` onto a depth output, which fails at the output's format
    // — after the world's passes ran, before the screen layer's. The next frame records nothing, so
    // where the quad was is the clear, (89, 89, 89); the tint's (152, 109, 92) there is a failed
    // frame's draw surviving into the next.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) };
    var renderer = try engine.renderer2d.Renderer2D.init(std.testing.allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    try renderer.drawScreen(.{ .transform = quad(6, 6, 0, 4), .texture = null, .tint = .{ .r = 0.314, .g = 0.153, .b = 0.107, .a = 1 } });

    const depth_output = try gpu.createOffscreenTarget(.{ .size = filter_size, .format = .{ .depth = .d32_sfloat } });
    defer gpu.destroyOffscreenTarget(depth_output);
    {
        const frame = try backend.beginRendering();
        errdefer gpu_backend.testing.abandonFrame(backend);
        try std.testing.expectError(error.RenderTargetFormatUnsupported, renderer.render(frame, group, camera, .{ .offscreen = depth_output }, 1));
    }
    try backend.endRendering();
    try backend.submit();

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, camera, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 4, .row = 11, .rgba = .{ 89, 89, 89, 255 }, .what = "where the failed frame's screen quad was" },
    });
}

test "the environment's exposure and tonemap shape what reaches the output, and their defaults nothing" {
    // A white quad over the 0.1 clear, through each setting. By hand, then encoded:
    // - Reinhard, x / (1 + x): the quad 0.5 → 188, the clear 0.1 / 1.1 = 0.0909 → 85;
    // - exposure 2, no tonemap: the quad 2, clipped by the output → 255, the clear 0.2 → 124;
    // - ACES (Narkowicz): the quad 2.54 / 3.16 = 0.804 → 232, the clear 0.0281 / 0.2233 = 0.126 → 99.
    // At the defaults the clear is the 89 every other probe reads.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    const Environment = engine.renderer2d.light.Environment;
    const cases = [_]struct { environment: Environment, quad: u8, clear: u8, what: []const u8 }{
        .{ .environment = .{}, .quad = 255, .clear = 89, .what = "defaults" },
        .{ .environment = .{ .tonemap = .reinhard }, .quad = 188, .clear = 85, .what = "reinhard" },
        .{ .environment = .{ .exposure = 2 }, .quad = 255, .clear = 124, .what = "exposure 2" },
        .{ .environment = .{ .tonemap = .aces }, .quad = 232, .clear = 99, .what = "aces" },
    };
    for (cases) |case| {
        var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
        defer renderer.deinit();
        const group = try renderer.createGroup();
        renderer.setEnvironment(group, case.environment);
        try renderer.draw(.{ .transform = quad(-8, 0, 0.5, 16), .texture = null, .tint = .white });
        var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
        try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
        expectProbeSet(&pixels, filter_size.width, &.{
            .{ .column = 4, .row = 8, .rgba = .{ case.quad, case.quad, case.quad, 255 }, .what = "the white quad" },
            .{ .column = 24, .row = 8, .rgba = .{ case.clear, case.clear, case.clear, 255 }, .what = "the clear" },
        }) catch |err| {
            std.debug.print("with the environment's {s}\n", .{case.what});
            return err;
        };
    }
}

test "a lit scene is its color times the ambient plus what each light adds, and unlit it is untouched" {
    // A 0.4 gray quad over the left half, the 0.1 clear on the right; ambient 0.25 and a white light at
    // the quad's center, radius 6, falling linearly. By hand, each from (1 - d / 6) and then encoded:
    // - pixel (7, 7), half a pixel diagonally off the center: 1 - 0.118 = 0.882 added, so
    //   0.4 × 1.132 = 0.453 → 179;
    // - pixel (2, 7), 5.52 out: 0.080 added, 0.4 × 0.330 → 102;
    // - pixel (0, 0), beyond the radius: the ambient alone, 0.4 × 0.25 = 0.1 → 89;
    // - the clear, lit too: 0.025 → 44.
    // With no ambient the light is dropped and the quad is its gray, 0.4 → 170.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    const gray = engine.math.Color{ .r = 0.4, .g = 0.4, .b = 0.4, .a = 1 };
    for ([_]bool{ true, false }) |lit| {
        var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
        defer renderer.deinit();
        const group = try renderer.createGroup();
        if (lit) renderer.setEnvironment(group, .{ .ambient = .{ .r = 0.25, .g = 0.25, .b = 0.25, .a = 1 } });
        try renderer.draw(.{ .transform = quad(-8, 0, 0.5, 16), .texture = null, .tint = gray });
        try renderer.drawLight(.{ .position = .{ .x = -8, .y = 0 }, .radius = 6, .falloff = 1 });
        var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
        try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
        if (lit) {
            try expectProbeSet(&pixels, filter_size.width, &.{
                .{ .column = 7, .row = 7, .rgba = .{ 179, 179, 179, 255 }, .what = "at the light's center" },
                .{ .column = 2, .row = 7, .rgba = .{ 102, 102, 102, 255 }, .what = "near the light's edge" },
                .{ .column = 0, .row = 0, .rgba = .{ 89, 89, 89, 255 }, .what = "beyond the light: the ambient alone" },
                .{ .column = 24, .row = 8, .rgba = .{ 44, 44, 44, 255 }, .what = "the clear, lit by the ambient" },
            });
        } else {
            try expectProbeSet(&pixels, filter_size.width, &.{
                .{ .column = 7, .row = 7, .rgba = .{ 170, 170, 170, 255 }, .what = "unlit, the quad's gray" },
                .{ .column = 24, .row = 8, .rgba = .{ 89, 89, 89, 255 }, .what = "unlit, the clear" },
            });
        }
    }
}

test "an unlit quad keeps its color in the dark, and a lit quad in front of it does not" {
    // A black ambient and no lights: everything lit is black, the clear included. A white quad on
    // columns 0..7 (lit), the tint quad on 8..15 (unlit), and a white quad nearer than it on columns
    // 12..15, rows 6..9 (lit). By hand: the lit quads and the clear (0, 0, 0); the unlit quad exactly
    // its tint encoded once, (152, 109, 92); where the lit quad is in front of it, black again — the
    // mask uncovered.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    renderer.setEnvironment(group, .{ .ambient = .{ .r = 0, .g = 0, .b = 0, .a = 1 } });
    const tint = engine.math.Color{ .r = 0.314, .g = 0.153, .b = 0.107, .a = 1 };
    try renderer.draw(.{ .transform = quad(-12, 0, 0.5, 8), .texture = null, .tint = .white });
    try renderer.draw(.{ .transform = quad(-4, 0, 0.5, 8), .texture = null, .tint = tint, .unlit = true });
    try renderer.draw(.{ .transform = quad(-2, 0, 0.2, 4), .texture = null, .tint = .white });
    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 3, .row = 8, .rgba = .{ 0, 0, 0, 255 }, .what = "a lit quad in the dark" },
        .{ .column = 9, .row = 8, .rgba = .{ 152, 109, 92, 255 }, .what = "the unlit quad, its tint" },
        .{ .column = 13, .row = 8, .rgba = .{ 0, 0, 0, 255 }, .what = "a lit quad in front of the unlit one" },
        .{ .column = 9, .row = 5, .rgba = .{ 152, 109, 92, 255 }, .what = "the unlit quad, above the lit one in front" },
        .{ .column = 24, .row = 8, .rgba = .{ 0, 0, 0, 255 }, .what = "the clear, lit" },
    });
}

test "a normal-mapped quad is lit by how squarely it faces each light, turned and flipped with it" {
    // A white 16x16 quad on the left half whose normal map leans every texel 45° toward −x —
    // (37, 128, 218), so (−0.710, 0.004, 0.704) — in the dark, one white light radius 32, falling
    // linearly, height 4; one world unit a pixel. By hand, from `(1 - d / 32) · max(N·L, 0)` with
    // L = normalize(light − pixel, height), the normal through the buffer's eight bits, then encoded:
    // - light on the left, at (−16, 0): pixel (7, 7) faces it, 0.765 × 0.956 = 0.731 → 222; a quad lit
    //   flat on the right half, pixel (23, 7), the falloff alone, 0.265 → 141;
    // - light at the quad's right edge, (0, 0): pixel (7, 7) faces away, black; a flat quad in front on
    //   columns 0..3, pixel (1, 7), the falloff alone, 0.547 → 195 — the normal buffer covered;
    // - turned 180° and lit from the right, it faces the light: 0.734 × 0.941 → 217; flipped by
    //   `scale.x = −1` alike → 217 (its y, 0.004, is not flipped, a hair apart);
    // - a `source_rotated` quad whose page leans its normal toward +y in the page, (128, 218, 218),
    //   turned back counterclockwise to lean toward −x, lit from the left: 222 again. Read without the
    //   turn it would lean up, and come out 129.
    // Each case is drawn again as the two triangles the quad is cut into, each corner sampling where
    // the quad's does, and lit alike: a triangle turns its normals by the image's axes as its texture
    // coordinates lay them out — the rotated page's up lies along the sprite's left — so the same
    // probes hold. A triangle turning them by its corners alone would come out 129 for the rotated case
    // and black turned or flipped.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    const white = try Fixtures.textureOf(gpu, .r8g8b8a8_srgb, 1, 1, struct {
        fn at(_: usize, _: usize) [4]u8 {
            return .{ 255, 255, 255, 255 };
        }
    }.at);
    defer gpu.destroyTexture(white);
    const leaning_left = try Fixtures.textureOf(gpu, .r8g8b8a8_unorm, 1, 1, struct {
        fn at(_: usize, _: usize) [4]u8 {
            return .{ 37, 128, 218, 255 };
        }
    }.at);
    defer gpu.destroyTexture(leaning_left);
    const leaning_up = try Fixtures.textureOf(gpu, .r8g8b8a8_unorm, 1, 1, struct {
        fn at(_: usize, _: usize) [4]u8 {
            return .{ 128, 218, 218, 255 };
        }
    }.at);
    defer gpu.destroyTexture(leaning_up);
    try Fixtures.waitForUploads(gpu);

    const Case = struct {
        what: []const u8,
        light_x: f32,
        transform: math.Transform2D,
        normal_map: Gpu.Texture.Handle,
        source_rotated: bool = false,
        flat_in_front: bool = false,
        probes: []const Probe,
    };
    const flipped = math.Transform2D{ .position = .{ .x = -8, .y = 0, .z = 0.5 }, .scale = .{ .x = -16, .y = 16 }, .rotation = 0 };
    const turned = math.Transform2D{ .position = .{ .x = -8, .y = 0, .z = 0.5 }, .scale = .{ .x = 16, .y = 16 }, .rotation = std.math.pi };
    const cases = [_]Case{
        .{ .what = "lit from the left", .light_x = -16, .transform = quad(-8, 0, 0.5, 16), .normal_map = leaning_left, .probes = &.{
            .{ .column = 7, .row = 7, .rgba = .{ 222, 222, 222, 255 }, .what = "facing the light" },
            .{ .column = 23, .row = 7, .rgba = .{ 141, 141, 141, 255 }, .what = "a quad lit flat" },
        } },
        .{ .what = "lit from the right", .light_x = 0, .transform = quad(-8, 0, 0.5, 16), .normal_map = leaning_left, .flat_in_front = true, .probes = &.{
            .{ .column = 7, .row = 7, .rgba = .{ 0, 0, 0, 255 }, .what = "facing away" },
            .{ .column = 1, .row = 7, .rgba = .{ 195, 195, 195, 255 }, .what = "a flat quad in front" },
        } },
        .{ .what = "turned", .light_x = 0, .transform = turned, .normal_map = leaning_left, .probes = &.{
            .{ .column = 7, .row = 7, .rgba = .{ 217, 217, 217, 255 }, .what = "turned toward the light" },
        } },
        .{ .what = "flipped", .light_x = 0, .transform = flipped, .normal_map = leaning_left, .probes = &.{
            .{ .column = 7, .row = 7, .rgba = .{ 217, 217, 217, 255 }, .what = "flipped toward the light" },
        } },
        .{ .what = "rotated in its page", .light_x = -16, .transform = quad(-8, 0, 0.5, 16), .normal_map = leaning_up, .source_rotated = true, .probes = &.{
            .{ .column = 7, .row = 7, .rgba = .{ 222, 222, 222, 255 }, .what = "turned back to face the light" },
        } },
    };
    for (cases) |case| for ([_]bool{ false, true }) |as_triangles| {
        var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
        defer renderer.deinit();
        const group = try renderer.createGroup();
        renderer.setEnvironment(group, .{ .ambient = .{ .r = 0, .g = 0, .b = 0, .a = 1 } });
        if (as_triangles) {
            // `batch.vert`'s corners and what each samples, shifted a corner on for a rotated source.
            const texcoords = [4]math.Vec2f{ .{ .x = 0, .y = 1 }, .{ .x = 1, .y = 1 }, .{ .x = 1, .y = 0 }, .{ .x = 0, .y = 0 } };
            const corners = case.transform.corners();
            for ([2][3]usize{ .{ 0, 1, 2 }, .{ 2, 3, 0 } }) |half| {
                var triangle: engine.renderer2d.Renderer2D.Triangle = .{ .corners = undefined, .depth = 0.5, .texture = white, .texcoords = undefined, .normal_map = case.normal_map };
                for (half, &triangle.corners, &triangle.texcoords) |corner, *at, *texcoord| {
                    at.* = corners[corner];
                    texcoord.* = texcoords[if (case.source_rotated) (corner + 3) % 4 else corner];
                }
                try renderer.drawTriangle(triangle);
            }
        } else try renderer.draw(.{ .transform = case.transform, .texture = white, .normal_map = case.normal_map, .source_rotated = case.source_rotated });
        try renderer.draw(.{ .transform = quad(8, 0, 0.5, 16), .texture = null, .tint = .white });
        if (case.flat_in_front) try renderer.draw(.{ .transform = quad(-14, 0, 0.2, 4), .texture = null, .tint = .white });
        try renderer.drawLight(.{ .position = .{ .x = case.light_x, .y = 0 }, .radius = 32, .falloff = 1, .height = 4 });
        var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
        try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
        expectProbeSet(&pixels, filter_size.width, case.probes) catch |err| {
            std.debug.print("{s}{s}\n", .{ case.what, if (as_triangles) ", as triangles" else "" });
            return err;
        };
    };
}

/// The two triangles a quad of `transform` is cut into, its corners sampling the whole texture as a
/// quad's do (`batch.vert`'s `corner_texcoords`), recorded into `renderer`.
fn drawQuadAsTriangles(renderer: *engine.renderer2d.Renderer2D, transform: math.Transform2D, texture: Gpu.Texture.Handle, filter: Gpu.Sampler.Filter) !void {
    const texcoords = [4]math.Vec2f{ .{ .x = 0, .y = 1 }, .{ .x = 1, .y = 1 }, .{ .x = 1, .y = 0 }, .{ .x = 0, .y = 0 } };
    const corners = transform.corners();
    for ([2][3]usize{ .{ 0, 1, 2 }, .{ 2, 3, 0 } }) |half| {
        var triangle: engine.renderer2d.Renderer2D.Triangle = .{ .corners = undefined, .depth = transform.position.z, .texture = texture, .texcoords = undefined, .filter = filter };
        for (half, &triangle.corners, &triangle.texcoords) |corner, *at, *texcoord| {
            at.* = corners[corner];
            texcoord.* = texcoords[corner];
        }
        try renderer.drawTriangle(triangle);
    }
}

test "a texture drawn as two triangles is the quad drawn as a quad, pixel for pixel, nearest and linear" {
    // The left half a quad, the right half the same texture as the two triangles the quad is cut into,
    // each corner sampling where the quad's does: every pixel of one half is the pixel 16 to its right
    // in the other. The quadrant texture 1:1 and nearest pins the orientation — a V flip swaps the rows,
    // a U mirror the columns; the 2x1 black-and-white one stretched eight times and linear pins the
    // interpolation, the probes beside the texel boundary those of the filtering test above (177, 198).
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    const fixtures = try Fixtures.init(gpu);
    defer fixtures.deinit(gpu);
    const halves = try Fixtures.texture(gpu, 2, 1, Fixtures.blackWhite);
    defer gpu.destroyTexture(halves);
    try Fixtures.waitForUploads(gpu);

    const Case = struct { texture: Gpu.Texture.Handle, filter: Gpu.Sampler.Filter, probes: []const Probe };
    const cases = [_]Case{
        .{ .texture = fixtures.quadrants, .filter = .nearest, .probes = &.{
            .{ .column = 18, .row = 2, .rgba = Fixtures.red, .what = "triangles, top left" },
            .{ .column = 29, .row = 2, .rgba = Fixtures.green, .what = "triangles, top right" },
            .{ .column = 18, .row = 13, .rgba = Fixtures.blue, .what = "triangles, bottom left" },
            .{ .column = 29, .row = 13, .rgba = Fixtures.white, .what = "triangles, bottom right" },
        } },
        .{ .texture = halves, .filter = .linear, .probes = &.{
            .{ .column = 23, .row = 3, .rgba = .{ 177, 177, 177, 255 }, .what = "triangles, before the texel boundary" },
            .{ .column = 24, .row = 3, .rgba = .{ 198, 198, 198, 255 }, .what = "triangles, after the texel boundary" },
        } },
    };
    for (cases) |case| {
        var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
        defer renderer.deinit();
        const group = try renderer.createGroup();
        try renderer.draw(.{ .transform = quad(-8, 0, 0.5, 16), .texture = case.texture, .filter = case.filter });
        try drawQuadAsTriangles(&renderer, quad(8, 0, 0.5, 16), case.texture, case.filter);
        var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
        try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
        try expectProbeSet(&pixels, filter_size.width, case.probes);
        for (0..filter_size.height) |row| for (0..filter_size.width / 2) |column| {
            const left = pixels[(row * filter_size.width + column) * 4 ..][0..4];
            const right = pixels[(row * filter_size.width + column + filter_size.width / 2) * 4 ..][0..4];
            if (!reference.withinTolerance(right, left)) {
                std.debug.print("{t}: triangles at ({}, {}) are {any}, the quad's pixel {any}\n", .{ case.filter, column + filter_size.width / 2, row, right.*, left.* });
                return error.ProbeMismatch;
            }
        };
    }
}

test "a mesh bent by moving a vertex samples each texel where the vertex took it" {
    // The quadrant texture as a 3x3 grid of vertices over x and y from −16 to 16, 32x32 pixels, one
    // world unit a pixel, sampled nearest: each cell of the grid is one quadrant, a single color, so a
    // pixel's color is the cell whose bent outline holds it, whatever the cells' diagonals. The center
    // vertex — where the four quadrants meet — moves from (0, 0) to (4, 4). Pixel (c, r) is at world
    // (c − 15.5, 15.5 − r). The blue cell (bottom left) now reaches its top edge from (−16, 0) to (4, 4),
    // y = (x + 16) / 5, and its right edge from (0, −16) to (4, 4), x = (y + 16) / 5; the red, green and
    // white cells share those edges and the grid's lines from the center:
    // - (3.5, 3.5): under y = 3.9 and left of x = 3.9 — blue, where it was green;
    // - (−2.5, 2.5): under y = 2.7 — blue, where it was red; (−3.5, 3.5) above y = 2.5 — still red;
    // - (2.5, −2.5): left of x = 2.7 — blue, where it was white; (3.5, −3.5) right of x = 2.5 — white;
    // - (5.5, 5.5) and (12.5, 12.5): green, past the moved corner.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    const fixtures = try Fixtures.init(gpu);
    defer fixtures.deinit(gpu);

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    var positions: [3][3]math.Vec2f = undefined;
    var texcoords: [3][3]math.Vec2f = undefined;
    for (0..3) |j| for (0..3) |i| {
        positions[j][i] = .{ .x = @as(f32, @floatFromInt(i)) * 16 - 16, .y = @as(f32, @floatFromInt(j)) * 16 - 16 };
        texcoords[j][i] = .{ .x = @as(f32, @floatFromInt(i)) / 2, .y = 1 - @as(f32, @floatFromInt(j)) / 2 };
    };
    positions[1][1] = .{ .x = 4, .y = 4 };
    for (0..2) |j| for (0..2) |i| {
        // Each cell cut along the diagonal from its bottom-left to its top-right.
        const cells = [2][3][2]usize{ .{ .{ i, j }, .{ i + 1, j }, .{ i + 1, j + 1 } }, .{ .{ i + 1, j + 1 }, .{ i, j + 1 }, .{ i, j } } };
        for (cells) |cell| {
            var triangle: engine.renderer2d.Renderer2D.Triangle = .{ .corners = undefined, .depth = 0.5, .texture = fixtures.quadrants, .texcoords = undefined, .filter = .nearest };
            for (cell, &triangle.corners, &triangle.texcoords) |at, *corner, *texcoord| {
                corner.* = positions[at[1]][at[0]];
                texcoord.* = texcoords[at[1]][at[0]];
            }
            try renderer.drawTriangle(triangle);
        }
    };

    const mesh_size = math.Size2Du{ .width = 32, .height = 32 };
    var pixels: [mesh_size.width * mesh_size.height * 4]u8 = undefined;
    try renderSized(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, mesh_size, .r8g8b8a8_srgb, &pixels);
    try expectProbeSet(&pixels, mesh_size.width, &.{
        .{ .column = 19, .row = 12, .rgba = Fixtures.blue, .what = "below the moved corner, once green" },
        .{ .column = 13, .row = 13, .rgba = Fixtures.blue, .what = "under the blue cell's raised edge, once red" },
        .{ .column = 12, .row = 12, .rgba = Fixtures.red, .what = "above it, still red" },
        .{ .column = 18, .row = 18, .rgba = Fixtures.blue, .what = "left of the blue cell's leaning edge, once white" },
        .{ .column = 19, .row = 19, .rgba = Fixtures.white, .what = "right of it, still white" },
        .{ .column = 21, .row = 10, .rgba = Fixtures.green, .what = "past the moved corner" },
        .{ .column = 28, .row = 3, .rgba = Fixtures.green, .what = "the green cell's far corner" },
    });
}

test "a triangle sorts between quads by its depth, and blends between them in that order" {
    // Three half-transparent solid shapes over the 0.1 clear, handed over nearest first: a green quad
    // at depth 0.25 on columns 12..27, a red triangle at 0.5 — corners (−8, −8), (8, −8), (0, 8), its
    // half-width at y = −0.5 4.25 and at y = −6.5 7.25 — and a blue quad at 0.75 on columns 4..19, all
    // rows. Drawn farthest first, blue then red then green, by hand in linear and encoded:
    // - blue alone, (0.05, 0.05, 0.55) → (63, 63, 196);
    // - red over it, (0.525, 0.025, 0.275) → (192, 44, 143);
    // - green over both, (0.2625, 0.5125, 0.1375) → (140, 190, 104); red drawn last it is (190, 140, 104);
    // - green over red alone, (0.275, 0.525, 0.025) → (143, 192, 44).
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    try renderer.draw(.{ .transform = quad(4, 0, 0.25, 16), .texture = null, .tint = .{ .r = 0, .g = 1, .b = 0, .a = 0.5 } });
    try renderer.drawTriangle(.{
        .corners = .{ .{ .x = -8, .y = -8 }, .{ .x = 8, .y = -8 }, .{ .x = 0, .y = 8 } },
        .depth = 0.5,
        .texture = null,
        .texcoords = .{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 0 } },
        .tint = .{ .r = 1, .g = 0, .b = 0, .a = 0.5 },
    });
    try renderer.draw(.{ .transform = quad(-4, 0, 0.75, 16), .texture = null, .tint = .{ .r = 0, .g = 0, .b = 1, .a = 0.5 } });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 5, .row = 8, .rgba = .{ 63, 63, 196, 255 }, .what = "the far quad alone" },
        .{ .column = 9, .row = 14, .rgba = .{ 192, 44, 143, 255 }, .what = "the triangle over the far quad" },
        .{ .column = 16, .row = 8, .rgba = .{ 140, 190, 104, 255 }, .what = "the near quad over the triangle over the far quad" },
        .{ .column = 22, .row = 14, .rgba = .{ 143, 192, 44, 255 }, .what = "the near quad over the triangle" },
    });
}

test "culled triangles leave the drawn ones' records in place, and one covering the view with every corner off it is drawn" {
    // Handed over first, a triangle far right of the view, culled; between quads and triangles drawn,
    // another. Then a red quad at depth 0.5 on columns 0..15 and, behind it at 0.75, a green triangle
    // whose corners are all far outside the view on three sides of it, covering all of it. The quad
    // keeps its red; beside it the triangle is green. A run that counted the culled triangles among the
    // drawn would read the green one's record from the wrong place.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    const none = [3]math.Vec2f{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 0 } };
    const away: engine.renderer2d.Renderer2D.Triangle = .{ .corners = .{ .{ .x = 100, .y = 0 }, .{ .x = 101, .y = 0 }, .{ .x = 100, .y = 1 } }, .depth = 0.25, .texture = null, .texcoords = none, .tint = .white };
    try renderer.drawTriangle(away);
    try renderer.draw(.{ .transform = quad(-8, 0, 0.5, 16), .texture = null, .tint = .{ .r = 1, .g = 0, .b = 0, .a = 1 } });
    try renderer.drawTriangle(away);
    try renderer.drawTriangle(.{ .corners = .{ .{ .x = -100, .y = -100 }, .{ .x = 100, .y = -100 }, .{ .x = 0, .y = 100 } }, .depth = 0.75, .texture = null, .texcoords = none, .tint = .{ .r = 0, .g = 1, .b = 0, .a = 1 } });

    var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
    try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
    try expectProbeSet(&pixels, filter_size.width, &.{
        .{ .column = 4, .row = 8, .rgba = Fixtures.red, .what = "the quad in front" },
        .{ .column = 24, .row = 1, .rgba = Fixtures.green, .what = "the triangle covering the view" },
        .{ .column = 31, .row = 15, .rgba = Fixtures.green, .what = "the triangle at the view's corner" },
    });
}

test "bloom spills a bright quad's light into its neighbors, less the farther, and off it spills none" {
    // A 2x2 quad eight times white on columns 3..4, rows 7..8, over the 0.1 clear (89). Bloomed above a
    // threshold of 1 at full intensity, the light above 1 spreads: the pixel two to its right is lifted
    // well above the clear, the far corner less. Bloom's shape is the filter's, not a number worth
    // deriving, so the probes are its order — near above far, both at or above the clear, the far one
    // close to it, which only the threshold keeps it — and without bloom the neighbor is exactly the
    // clear, as the quad itself is white either way.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    const bright = engine.math.Color{ .r = 8, .g = 8, .b = 8, .a = 1 };
    for ([_]bool{ true, false }) |blooming| {
        var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
        defer renderer.deinit();
        const group = try renderer.createGroup();
        if (blooming) renderer.setEnvironment(group, .{ .bloom = .{ .threshold = 1, .intensity = 1 } });
        try renderer.draw(.{ .transform = quad(-12, 0, 0.5, 2), .texture = null, .tint = bright });
        var pixels: [filter_size.width * filter_size.height * 4]u8 = undefined;
        try renderSmall(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, &pixels);
        const near = pixels[(7 * filter_size.width + 6) * 4];
        const far = pixels[(15 * filter_size.width + 31) * 4];
        const center = pixels[(7 * filter_size.width + 3) * 4];
        try std.testing.expectEqual(@as(u8, 255), center);
        if (blooming) {
            if (!(near > 89 + 10 and near > far and far >= 89 and far < 89 + 25)) {
                std.debug.print("bloom: near {d}, far {d}, expected near well above the clear and above far\n", .{ near, far });
                return error.ProbeMismatch;
            }
        } else {
            try std.testing.expectEqual(@as(u8, 89), near);
            try std.testing.expectEqual(@as(u8, 89), far);
        }
    }
}

const text_size = math.Size2Du{ .width = 128, .height = 48 };

test "text is written in a baked font, each glyph where the layout puts it" {
    // Inter, as the fixture pipeline bakes it (ASCII, 48 pixels per em, 8 of range), written "egg-9" in
    // white at 40 pixels per em, its origin — the first line's baseline — at (-56, -12): pixel column
    // `x + 64`, row `24 - y`. Probes, by hand from the layout's own numbers:
    // - the hyphen's center: its plane is its ink with even padding round it, so the center is the
    //   middle of the bar, about 3.4 pixels thick here — more than a pixel from either edge, where
    //   the field reads past the edge's half-pixel spread, so exactly white;
    // - four pixels left of the origin, half an em up, and the top row: nothing drawn, so exactly the
    //   clear color, (89, 89, 89).
    // The reference (`references/text.png`) holds the rest — the curves, the kerning, the descenders.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    // `makeArtifactPath`'s font scheme, which the pipeline test checks against the manifest.
    const layout_path = pipeline_fixtures.artifact_root ++ "/fonts/Inter-Regular.json";
    const layout_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, layout_path, arena, .limited(1 << 20));
    const layout = try engine.asset.FontLayout.parse(arena, layout_bytes);
    // Its first level alone, as the text is drawn at its bake size.
    const page_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, pipeline_fixtures.artifact_root ++ "/fonts/Inter-Regular.texture", arena, .limited(16 << 20));
    const page_image = try asset.TextureImage.parse(page_bytes);
    const page_size: math.Size2Du = .{ .width = layout.page_size.w, .height = layout.page_size.h };
    const page = try gpu.createTexture(.{ .size = page_size, .format = .r8_unorm });
    defer gpu.destroyTexture(page);
    try gpu.uploadTextureSlice(page, page_size, page_image.level(0));
    try Fixtures.waitForUploads(gpu);
    const font: engine.Assets.Font = .{ .page = page, .layout = &layout };

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    const placement: engine.renderer2d.text.Placement = .{
        .transform = .{ .position = .{ .x = -56, .y = -12, .z = 0.5 }, .rotation = 0, .scale = .{ .x = 1, .y = 1 } },
        .size = 40,
    };
    try std.testing.expectEqual(@as(usize, 0), try engine.renderer2d.text.draw(&renderer, font, "egg-9", placement));

    // The hyphen is the fourth glyph drawn.
    var laid = try engine.renderer2d.text.Layout.init(font, "egg-9", .left);
    for (0..3) |_| _ = laid.next().?;
    const hyphen = laid.next().?.plane;
    const hyphen_x = -56 + (hyphen.min.x + hyphen.max.x) / 2 * 40;
    const hyphen_y = -12 + (hyphen.min.y + hyphen.max.y) / 2 * 40;

    var pixels: [text_size.width * text_size.height * 4]u8 = undefined;
    try renderSized(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, text_size, .r8g8b8a8_srgb, &pixels);
    try expectProbeSet(&pixels, text_size.width, &.{
        .{ .column = @intFromFloat(hyphen_x + 64), .row = @intFromFloat(24 - hyphen_y), .rgba = Fixtures.white, .what = "inside the hyphen's bar" },
        .{ .column = 64 - 56 - 4, .row = 24 + 12 - 20, .rgba = .{ 89, 89, 89, 255 }, .what = "left of the text" },
        .{ .column = 64, .row = 0, .rgba = .{ 89, 89, 89, 255 }, .what = "above the text" },
    });
    try reference.expect(allocator, text_size, &pixels, "tests/rendering/references/text.png");
}

const shadow_size = math.Size2Du{ .width = 96, .height = 64 };

test "a text's shadow is written under it, on the screen layer" {
    // A hyphen in the fixtures' Inter at 80 pixels to the em on the screen layer, its origin 20 pixels
    // in and 20 up, its shadow black and opaque, 0.05 em — 4 pixels — below. The bar is about 6.8
    // pixels thick (the text test's 3.4 at 40 per em), so the shadow's bar overlaps the text's from
    // 0.6 below its center down, and runs on 4 pixels past its bottom edge. Pixel (column c, row r) has
    // its center at (c + 0.5, 63.5 - r). By hand:
    // - the bar's center is the text's, 3.4 pixels from its edges: exactly white — a shadow drawn over
    //   the text would cover part of this pixel, whose center is within half a pixel of its top edge;
    // - six pixels below the center: inside the shadow by 1.4 and outside the text by 2.6, give or
    //   take the half pixel to the probe's center, more than the edge's half-pixel spread either way:
    //   exactly black.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const layout_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, pipeline_fixtures.artifact_root ++ "/fonts/Inter-Regular.json", arena, .limited(1 << 20));
    const layout = try engine.asset.FontLayout.parse(arena, layout_bytes);
    // Its first level alone, as the text is drawn at its bake size.
    const page_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, pipeline_fixtures.artifact_root ++ "/fonts/Inter-Regular.texture", arena, .limited(16 << 20));
    const page_image = try asset.TextureImage.parse(page_bytes);
    const page_size: math.Size2Du = .{ .width = layout.page_size.w, .height = layout.page_size.h };
    const page = try gpu.createTexture(.{ .size = page_size, .format = .r8_unorm });
    defer gpu.destroyTexture(page);
    try gpu.uploadTextureSlice(page, page_size, page_image.level(0));
    try Fixtures.waitForUploads(gpu);
    const font: engine.Assets.Font = .{ .page = page, .layout = &layout };

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    const placement: engine.renderer2d.text.Placement = .{
        .transform = .{ .position = .{ .x = 20, .y = 20, .z = 0 }, .rotation = 0, .scale = .{ .x = 1, .y = 1 } },
        .size = 80,
        .layer = .screen,
        .shadow = .{ .offset = .{ .x = 0, .y = -0.05 }, .color = .{ .r = 0, .g = 0, .b = 0, .a = 1 } },
    };
    try std.testing.expectEqual(@as(usize, 0), try engine.renderer2d.text.draw(&renderer, font, "-", placement));

    var laid = try engine.renderer2d.text.Layout.init(font, "-", .left);
    const bar = laid.next().?.plane;
    const center_x = 20 + (bar.min.x + bar.max.x) / 2 * 80;
    const center_y = 20 + (bar.min.y + bar.max.y) / 2 * 80;
    const column: u32 = @intFromFloat(center_x);
    const row: u32 = @intFromFloat(64 - center_y);

    var pixels: [shadow_size.width * shadow_size.height * 4]u8 = undefined;
    try renderSized(backend, &renderer, group, .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) }, shadow_size, .r8g8b8a8_srgb, &pixels);
    try expectProbeSet(&pixels, shadow_size.width, &.{
        .{ .column = column, .row = row, .rgba = Fixtures.white, .what = "the text's bar, over its shadow" },
        .{ .column = column, .row = row + 6, .rgba = .{ 0, 0, 0, 255 }, .what = "the shadow, below the text" },
    });
}

/// The filtering tests' output: two 16x16 texel pairs side by side.
const filter_size = math.Size2Du{ .width = 32, .height = 16 };

/// One frame of what `renderer` holds, into a `filter_size` output, read back into `pixels`.
fn renderSmall(backend: anytype, renderer: *engine.renderer2d.Renderer2D, group: engine.renderer2d.Renderer2D.Group, camera: engine.camera.Camera, pixels: []u8) !void {
    return renderSized(backend, renderer, group, camera, filter_size, .r8g8b8a8_srgb, pixels);
}

fn renderSized(backend: anytype, renderer: *engine.renderer2d.Renderer2D, group: engine.renderer2d.Renderer2D.Group, camera: engine.camera.Camera, output_size: math.Size2Du, output_format: Gpu.Format.Color, pixels: []u8) !void {
    const gpu = backend.gpuContext();
    const output_desc = Gpu.OffscreenTarget.Desc{ .size = output_size, .format = .{ .color = output_format }, .readable = true };
    const output = try gpu.createOffscreenTarget(output_desc);
    defer gpu.destroyOffscreenTarget(output);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(output_desc.size, output_desc.format).?);
    defer gpu.destroyBuffer(readback);

    const frame = try backend.beginRendering();
    errdefer gpu_backend.testing.abandonFrame(backend);
    try renderer.render(frame, group, camera, .{ .offscreen = output }, 1);
    try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
    try backend.endRendering();
    try backend.submit();
    @memcpy(pixels, try gpu.readbackBytes(readback));
}

test "background layers tile, scroll with parallax, and band without repeating" {
    // Two background layers and no sprites, camera at (4, 0), one world unit per pixel. Pixel
    // (column c, row r) has its center at world (c + 0.5 - 28, 31.5 - r): the camera's x shifts the
    // first term. Every probe below is derived from that and the layer descriptions, and lands on a
    // texel center, so linear filtering is exact.
    //
    // - Layer 1: the 8x8 quadrant texture (red, green / blue, white), 8 units per tile, parallax 1,
    //   repeating both ways. Texel row 0 is the top of a tile, which is its *high* world y.
    // - Layer 2: an 8x8 texture, yellow left half and cyan right, at half alpha; parallax 0.5 on x,
    //   so it sits at world x - 2 here; a band (no vertical repeat) from world y -24 to -16, which is
    //   rows 48..55.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const quadrants = try Fixtures.texture(gpu, 8, 8, struct {
        fn at(x: usize, y: usize) [4]u8 {
            return Fixtures.quadrant(x, y, 4, .{ Fixtures.red, Fixtures.green, Fixtures.blue, Fixtures.white });
        }
    }.at);
    defer gpu.destroyTexture(quadrants);
    const halves = try Fixtures.texture(gpu, 8, 8, struct {
        fn at(x: usize, _: usize) [4]u8 {
            return if (x < 4) Fixtures.yellow else Fixtures.cyan;
        }
    }.at);
    defer gpu.destroyTexture(halves);
    try Fixtures.waitForUploads(gpu);

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    const output_desc = Gpu.OffscreenTarget.Desc{ .size = size, .format = .{ .color = .r8g8b8a8_srgb }, .readable = true };
    const output = try gpu.createOffscreenTarget(output_desc);
    defer gpu.destroyOffscreenTarget(output);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(output_desc.size, output_desc.format).?);
    defer gpu.destroyBuffer(readback);

    var camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) };
    camera.setTransform(.fromTransform2D(.{ .position = .{ .x = 4, .y = 0, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 }));

    try renderer.drawBackground(.{ .texture = quadrants, .tile_size = .{ .x = 8, .y = 8 } });
    try renderer.drawBackground(.{
        .texture = halves,
        .tile_size = .{ .x = 8, .y = 8 },
        .parallax = .{ .x = 0.5, .y = 1 },
        .offset = .{ .x = 0, .y = -24 },
        .repeat_y = false,
        .tint = .{ .r = 1, .g = 1, .b = 1, .a = 0.5 },
    });

    const frame = try backend.beginRendering();
    errdefer gpu_backend.testing.abandonFrame(backend);
    try renderer.render(frame, group, camera, .{ .offscreen = output }, 1);
    try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
    try backend.endRendering();
    try backend.submit();

    const pixels = try gpu.readbackBytes(readback);
    try expectProbeSet(pixels, size.width, &background_probes);
    try reference.expect(allocator, size, pixels, "tests/rendering/references/background.png");
}

/// For the background test above; the derivation is in its comment.
const background_probes = [_]Probe{
    // Row 26: world y 5.5, 0.6875 of the way up a tile, so the texture's top half.
    // Column 29: world x 1.5, 0.1875 across a tile — the left half. Inverting V makes this blue.
    .{ .column = 29, .row = 26, .rgba = Fixtures.red, .what = "layer 1, top left of a tile" },
    // Column 33: world x 5.5, 0.6875 across — the right half. The seam is between 32 and 33.
    .{ .column = 33, .row = 26, .rgba = Fixtures.green, .what = "layer 1, across the seam" },
    // Column 37: world x 9.5, the next tile over, 0.1875 across again.
    .{ .column = 37, .row = 26, .rgba = Fixtures.red, .what = "layer 1, repeated to the right" },
    // Column 21: world x -6.5, a tile to the left, 0.1875 across from that tile's edge.
    .{ .column = 21, .row = 26, .rgba = Fixtures.red, .what = "layer 1, repeated to the left" },
    // Row 30: world y 1.5, 0.1875 up a tile — the texture's bottom half.
    .{ .column = 29, .row = 30, .rgba = Fixtures.blue, .what = "layer 1, bottom left of a tile" },
    .{ .column = 33, .row = 30, .rgba = Fixtures.white, .what = "layer 1, bottom right of a tile" },

    // Row 50 is inside layer 2's band. Column 32: world x 4.5, so layer 2 samples at 4.5 - 2 = 2.5,
    // its yellow half; layer 1 underneath is at 0.5625 across and (y -18.5) 0.6875 up — green.
    // Yellow at half alpha over green, linear (0.5, 1, 0) → (188, 255, 0). Ignoring parallax, layer
    // 2 would sample at 4.5, its cyan half: (0, 255, 188).
    .{ .column = 32, .row = 50, .rgba = .{ 188, 255, 0, 255 }, .what = "layer 2 over layer 1, at half parallax" },
    // Column 35: layer 2 at 7.5 - 2 = 5.5, cyan, over layer 1 at 0.9375 across — green again.
    .{ .column = 35, .row = 50, .rgba = .{ 0, 255, 188, 255 }, .what = "layer 2's other half" },
    // Row 46, just above the band: world y -14.5, which a repeating layer 2 would cover. Layer 1
    // alone: 0.5625 across, 0.1875 up — white.
    .{ .column = 32, .row = 46, .rgba = Fixtures.white, .what = "above layer 2's band, layer 1 shows" },
    // Row 56, just below: world y -24.5, layer 1 0.9375 up — green.
    .{ .column = 32, .row = 56, .rgba = Fixtures.green, .what = "below layer 2's band, layer 1 shows" },
};

fn expectScene(comptime frames: u32, output_format: Gpu.Format.Color) !void {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(frames));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const fixtures = try Fixtures.init(gpu);
    defer fixtures.deinit(gpu);

    const output_desc = Gpu.OffscreenTarget.Desc{ .size = size, .format = .{ .color = output_format }, .readable = true };
    const output = try gpu.createOffscreenTarget(output_desc);
    defer gpu.destroyOffscreenTarget(output);

    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(output_desc.size, output_desc.format).?);
    defer gpu.destroyBuffer(readback);

    // One world unit per pixel, so every quad edge below falls on a pixel boundary and every texel
    // is sampled at its center — which is what makes linear filtering exact here.
    const camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) };

    {
        // Torn down at the end of this block, straight after the last submit with nothing stalling
        // in between, so a `destroyPipeline` or `destroySampler` that does
        // not wait for the frame that used it is caught here. Keep the scoping.
        //
        // Defaults throughout: depth, linear fp16, and the same 0.1 gray clear the probes expect.
        var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
        defer renderer.deinit();
        const group = try renderer.createGroup();
        for (0..frames) |frame_number| {
            const is_last = frame_number == frames - 1;
            if (is_last) try drawScene(&renderer, fixtures) else try drawDecoy(&renderer, fixtures);

            const frame = try backend.beginRendering();
            errdefer gpu_backend.testing.abandonFrame(backend);
            try renderer.render(frame, group, camera, .{ .offscreen = output }, 1);
            if (is_last) try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
            try backend.endRendering();
            try backend.submit();
        }
    }

    const pixels = try gpu.readbackBytes(readback);
    try expectProbes(pixels);
    try reference.expect(allocator, size, pixels, reference_path);
}

/// The textures the scene samples, made in code rather than loaded: the point is to know every
/// texel's value exactly. All `_srgb`, like every color texture an app loads, and every channel is
/// 0 or 255, which decode identically either way.
const Fixtures = struct {
    /// 1x1 white, for the quads that are all tint.
    solid: Gpu.Texture.Handle,
    /// 16x16 in four 8x8 quadrants: red, green / blue, white. Drawn 1:1, so a V flip swaps the rows
    /// and a U mirror swaps the columns — both of which a symmetric texture would hide.
    quadrants: Gpu.Texture.Handle,
    /// 32x16: a magenta decoy cell on the left, and on the right a cell in quadrants yellow, cyan /
    /// white, black. Sampling the decoy at all means the sub-rect was ignored.
    atlas: Gpu.Texture.Handle,

    const red = [4]u8{ 255, 0, 0, 255 };
    const green = [4]u8{ 0, 255, 0, 255 };
    const blue = [4]u8{ 0, 0, 255, 255 };
    const white = [4]u8{ 255, 255, 255, 255 };
    const yellow = [4]u8{ 255, 255, 0, 255 };
    const cyan = [4]u8{ 0, 255, 255, 255 };
    const black = [4]u8{ 0, 0, 0, 255 };
    const magenta = [4]u8{ 255, 0, 255, 255 };

    fn init(gpu: Gpu.Context) !Fixtures {
        const white_texture = try texture(gpu, 1, 1, struct {
            fn at(_: usize, _: usize) [4]u8 {
                return white;
            }
        }.at);
        errdefer gpu.destroyTexture(white_texture);

        const quadrants = try texture(gpu, 16, 16, struct {
            fn at(x: usize, y: usize) [4]u8 {
                return quadrant(x, y, 8, .{ red, green, blue, white });
            }
        }.at);
        errdefer gpu.destroyTexture(quadrants);

        const atlas = try texture(gpu, 32, 16, struct {
            fn at(x: usize, y: usize) [4]u8 {
                if (x < 16) return magenta;
                return quadrant(x - 16, y, 8, .{ yellow, cyan, white, black });
            }
        }.at);
        errdefer gpu.destroyTexture(atlas);

        try waitForUploads(gpu);
        return .{ .solid = white_texture, .quadrants = quadrants, .atlas = atlas };
    }

    fn deinit(self: Fixtures, gpu: Gpu.Context) void {
        gpu.destroyTexture(self.atlas);
        gpu.destroyTexture(self.quadrants);
        gpu.destroyTexture(self.solid);
    }

    /// Uploads go through the transfer queue; nothing may sample one before it lands. The ticket is
    /// read *before* the flush: it names the next submission, so read after, it names one that never
    /// comes and this spins forever.
    fn waitForUploads(gpu: Gpu.Context) !void {
        const ticket = gpu.pendingUploadTicket();
        try gpu.flushUploads();
        while (try gpu.completedUploads() < ticket) std.atomic.spinLoopHint();
    }

    /// Black on the left half, white on the right: one hard texel boundary to filter across.
    fn blackWhite(x: usize, _: usize) [4]u8 {
        return if (x == 0) black else white;
    }

    fn quadrant(x: usize, y: usize, half: usize, colors: [4][4]u8) [4]u8 {
        return colors[@as(usize, @intFromBool(y >= half)) * 2 + @intFromBool(x >= half)];
    }

    /// The marker a checker's level 1 holds instead of its average: sRGB 100, unlike anything level 0
    /// can filter to (188 would be the true average).
    const marker: [4]u8 = .{ 100, 100, 100, 255 };

    /// A 16x16 checker of single black and white texels, with `levels` levels: level 1, if any, the
    /// uniform `marker` — written by hand, not averaged, so what samples it is unmistakable.
    fn checker(gpu: Gpu.Context, levels: u32) !Gpu.Texture.Handle {
        const side: math.Size2Du = .{ .width = 16, .height = 16 };
        const handle = try gpu.createTexture(.{ .size = side, .format = .r8g8b8a8_srgb, .mip_levels = levels });
        errdefer gpu.destroyTexture(handle);
        const write = try gpu.beginTextureWrite(handle, .{ .chain = .{ .levels = levels } });
        errdefer gpu.cancelTextureWrite(write);
        for (write.levels.constSlice(), 0..) |level, index| {
            for (0..level.size.height) |y| for (0..level.size.width) |x| {
                level.bytes[y * level.bytes_per_row + x * 4 ..][0..4].* = if (index > 0) marker else if ((x + y) % 2 == 0) black else white;
            };
        }
        try gpu.endTextureWrite(write);
        return handle;
    }

    fn texture(gpu: Gpu.Context, comptime width: u32, comptime height: u32, comptime at: fn (usize, usize) [4]u8) !Gpu.Texture.Handle {
        return textureOf(gpu, .r8g8b8a8_srgb, width, height, at);
    }

    /// `texture` in `format`: `.r8g8b8a8_unorm` for data that is not color — a normal map.
    fn textureOf(gpu: Gpu.Context, format: Gpu.Format.Color, comptime width: u32, comptime height: u32, comptime at: fn (usize, usize) [4]u8) !Gpu.Texture.Handle {
        var bytes: [width * height * 4]u8 = undefined;
        for (0..height) |y| for (0..width) |x| {
            bytes[(y * width + x) * 4 ..][0..4].* = at(x, y);
        };
        const handle = try gpu.createTexture(.{ .size = .{ .width = width, .height = height }, .format = format });
        errdefer gpu.destroyTexture(handle);
        try gpu.uploadTextureSlice(handle, .{ .width = width, .height = height }, &bytes);
        return handle;
    }
};

fn quad(x: f32, y: f32, z: f32, side: f32) math.Transform2D {
    return .{ .position = .{ .x = x, .y = y, .z = z }, .scale = .{ .x = side, .y = side }, .rotation = 0 };
}

/// Every quad in pixel units: a quad centered on (x, y) with side s covers columns `x + 32 - s/2`
/// onwards and rows `32 - y - s/2` onwards (row 0 is the top; +y is up in the world).
fn drawScene(batch: *engine.renderer2d.Renderer2D, fixtures: Fixtures) !void {
    // Top left: the quadrant texture, 1:1. Columns 8..23, rows 8..23.
    try batch.draw(.{ .transform = quad(-16, 16, 0.5, 16), .texture = fixtures.quadrants });

    // Top right: the atlas's right-hand cell, once as packed and once as a rotated sprite.
    const right_cell = math.Rectf{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 0.5, .height = 1 } };
    // Columns 32..47, rows 8..23.
    try batch.draw(.{ .transform = quad(8, 16, 0.5, 16), .texture = fixtures.atlas, .source = right_cell });
    // Columns 48..63, rows 8..23.
    try batch.draw(.{ .transform = quad(24, 16, 0.5, 16), .texture = fixtures.atlas, .source = right_cell, .source_rotated = true });

    // Bottom left: two half-transparent quads, the *near* one handed over first. Blending is not
    // commutative, so the overlap's color says which was drawn last. Red columns 12..27, rows
    // 44..59; blue columns 4..19, rows 36..51.
    try batch.draw(.{ .transform = quad(-12, -20, 0.25, 16), .texture = fixtures.solid, .tint = .{ .r = 1, .g = 0, .b = 0, .a = 0.5 } });
    try batch.draw(.{ .transform = quad(-20, -12, 0.75, 16), .texture = fixtures.solid, .tint = .{ .r = 0, .g = 0, .b = 1, .a = 0.5 } });

    // Bottom right: a flat linear tint, chosen so each channel encodes to near a whole byte. Columns
    // 32..47, rows 32..47.
    try batch.draw(.{ .transform = quad(8, -8, 0.5, 16), .texture = fixtures.solid, .tint = .{ .r = 0.314, .g = 0.153, .b = 0.107, .a = 1 } });

    // Bottom right corner: two opaque quads at *equal* depth, green handed over first. A stable sort
    // keeps that order and `less_or_equal` lets the second pass the depth test, so yellow wins the
    // overlap. Green columns 49..58, rows 49..58; yellow columns 54..63, rows 54..63.
    try batch.draw(.{ .transform = quad(22, -22, 0.5, 10), .texture = fixtures.solid, .tint = .{ .r = 0, .g = 1, .b = 0, .a = 1 } });
    try batch.draw(.{ .transform = quad(27, -27, 0.5, 10), .texture = fixtures.solid, .tint = .{ .r = 1, .g = 1, .b = 0, .a = 1 } });
}

/// Something visibly not the scene, for the slots the real frame must not be read from.
fn drawDecoy(batch: *engine.renderer2d.Renderer2D, fixtures: Fixtures) !void {
    try batch.draw(.{ .transform = quad(0, 0, 0.5, 64), .texture = fixtures.atlas, .source = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0.5, .height = 1 } } });
}

const Probe = struct {
    column: usize,
    row: usize,
    rgba: [4]u8,
    what: []const u8,
};

/// Derived by hand, not read off a render. sRGB-encoded bytes, because the output is display-referred.
const probes = [_]Probe{
    // The clear color, 0.1 linear: 255 * srgb(0.1) = 89.0.
    .{ .column = 1, .row = 1, .rgba = .{ 89, 89, 89, 255 }, .what = "background (the scene's clear)" },

    .{ .column = 10, .row = 10, .rgba = Fixtures.red, .what = "quadrant texture, top left" },
    .{ .column = 21, .row = 10, .rgba = Fixtures.green, .what = "quadrant texture, top right" },
    .{ .column = 10, .row = 21, .rgba = Fixtures.blue, .what = "quadrant texture, bottom left" },
    .{ .column = 21, .row = 21, .rgba = Fixtures.white, .what = "quadrant texture, bottom right" },

    .{ .column = 34, .row = 10, .rgba = Fixtures.yellow, .what = "atlas sub-rect, top left" },
    .{ .column = 45, .row = 10, .rgba = Fixtures.cyan, .what = "atlas sub-rect, top right" },
    .{ .column = 34, .row = 21, .rgba = Fixtures.white, .what = "atlas sub-rect, bottom left" },
    .{ .column = 45, .row = 21, .rgba = Fixtures.black, .what = "atlas sub-rect, bottom right" },

    // A sprite packed turned 90° clockwise is drawn turned back, counterclockwise: what the cell holds
    // at top right is shown at top left, and so on round.
    .{ .column = 50, .row = 10, .rgba = Fixtures.cyan, .what = "rotated sprite, top left" },
    .{ .column = 61, .row = 10, .rgba = Fixtures.black, .what = "rotated sprite, top right" },
    .{ .column = 50, .row = 21, .rgba = Fixtures.yellow, .what = "rotated sprite, bottom left" },
    .{ .column = 61, .row = 21, .rgba = Fixtures.white, .what = "rotated sprite, bottom right" },

    // Blue at half alpha over the 0.1 background: linear (0.05, 0.05, 0.55) → (63, 63, 196).
    .{ .column = 6, .row = 38, .rgba = .{ 63, 63, 196, 255 }, .what = "far quad alone" },
    // Red at half alpha over that: linear (0.525, 0.025, 0.275) → (192, 44, 143). Drawn in the order
    // they were handed over, it would be blue over red: (143, 44, 192).
    .{ .column = 15, .row = 47, .rgba = .{ 192, 44, 143, 255 }, .what = "near over far (farthest-first order)" },

    // (0.314, 0.153, 0.107) linear → (152.0, 109.0, 92.0). Encoded twice it would be about
    // (205, 172, 160); not at all, (80, 39, 27).
    .{ .column = 40, .row = 40, .rgba = .{ 152, 109, 92, 255 }, .what = "sRGB tint (encoded exactly once)" },

    .{ .column = 51, .row = 51, .rgba = .{ 0, 255, 0, 255 }, .what = "equal-depth pair, first alone" },
    .{ .column = 56, .row = 56, .rgba = .{ 255, 255, 0, 255 }, .what = "equal-depth pair, overlap (second wins)" },
};

fn expectProbes(pixels: []const u8) !void {
    return expectProbeSet(pixels, size.width, &probes);
}

fn expectProbeSet(pixels: []const u8, width: usize, set: []const Probe) !void {
    var failures: usize = 0;
    for (set) |probe| {
        const got = pixels[(probe.row * width + probe.column) * 4 ..][0..4];
        if (!reference.withinTolerance(got, &probe.rgba)) {
            failures += 1;
            std.debug.print("probe '{s}' at ({}, {}): got {any}, expected {any}\n", .{ probe.what, probe.column, probe.row, got.*, probe.rgba });
        }
    }
    if (failures > 0) return error.ProbeMismatch;
}

// ---------------------------------------------------------------------------------------------------
// A rig's silhouettes. Each scene is a rig of 8 x 8 sprites of solid red, green, blue and white, drawn
// onto a 64 x 32 output, one world unit a pixel about the origin, so a square centered on (x, y) covers
// columns x + 28 to x + 35 and rows 12 - y to 19 - y. Every probe below is derived from that, the sRGB
// encode and the silhouette pass's rules, in the comment beside it.

const rig_size = math.Size2Du{ .width = 64, .height = 32 };
const magenta_line: math.Color = .{ .r = 1, .g = 0, .b = 1, .a = 1 };

/// An `Assets` holding one atlas — `rig_layout` on a page the test made — and nothing else: the calls a
/// renderer makes to load, wait for, read and give back an atlas.
const RigAtlas = struct {
    var atlas: engine.Assets.Atlas = undefined;
    fn loadAtlas(_: *anyopaque, _: asset.AtlasHandle) engine.Assets.Error!void {}
    fn wait(_: *anyopaque, _: asset.Handle) engine.Assets.Error!void {}
    fn get(_: *anyopaque, _: asset.AtlasHandle) ?engine.Assets.Atlas {
        return atlas;
    }
    fn unload(_: *anyopaque, _: asset.Handle) void {}
    const vtab: engine.Assets.VTab = vtab: {
        var table: engine.Assets.VTab = undefined;
        table.loadAtlas = &loadAtlas;
        table.wait = &wait;
        table.atlas = &get;
        table.unload = &unload;
        break :vtab table;
    };
    const handle: asset.AtlasHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
};

/// Seven 8 x 8 sprites on a 32 x 16 page: red, green / blue, white laid out as `Fixtures.quadrants` is;
/// right of them blue at half coverage — alpha 128, 128/255 of it — and at a quarter, alpha 64; and under
/// those blue whose left column alone is a quarter covered, a soft edge.
const rig_layout: asset.AtlasLayout = .{
    .frames = &.{
        .{ .filename = "red", .frame = .{ .x = 0, .y = 0, .w = 8, .h = 8 } },
        .{ .filename = "green", .frame = .{ .x = 8, .y = 0, .w = 8, .h = 8 } },
        .{ .filename = "blue", .frame = .{ .x = 0, .y = 8, .w = 8, .h = 8 } },
        .{ .filename = "white", .frame = .{ .x = 8, .y = 8, .w = 8, .h = 8 } },
        .{ .filename = "half_blue", .frame = .{ .x = 16, .y = 0, .w = 8, .h = 8 } },
        .{ .filename = "faint_blue", .frame = .{ .x = 24, .y = 0, .w = 8, .h = 8 } },
        .{ .filename = "soft_blue", .frame = .{ .x = 16, .y = 8, .w = 8, .h = 8 } },
    },
    .meta = .{ .image = "rig.png", .size = .{ .w = 32, .h = 16 } },
};

/// The rig page's texel at (`x`, `y`): `rig_layout`'s sprites.
fn rigTexel(x: usize, y: usize) [4]u8 {
    if (x < 16) return Fixtures.quadrant(x, y, 8, .{ Fixtures.red, Fixtures.green, Fixtures.blue, Fixtures.white });
    if (y >= 8) return if (x >= 24) .{ 0, 0, 0, 0 } else .{ 0, 0, 255, if (x == 16) 64 else 255 };
    return .{ 0, 0, 255, if (x < 24) 128 else 64 };
}

/// A rig's part, posed: its sprite's square — a pixel a unit — centered on (`x`, `y`) and stretched by
/// `scale`, in silhouette 0 as `member`, toned and edged as it says, or in none.
const RigPiece = struct {
    sprite: []const u8,
    x: f32,
    y: f32 = 0,
    scale: [2]f32 = .{ 1, 1 },
    member: ?u8 = null,
    tone: f32 = 1,
    edge: bool = true,
    /// Its tint's alpha: how far it is faded.
    alpha: f32 = 1,
    tone_from: math.Vec2f = .{ .x = 0, .y = 0 },
    edge_from: math.Vec2f = .{ .x = 0, .y = 0 },
};

/// `pieces` drawn as a rig with `silhouette`, in their order, through `camera`, onto a `rig_size` output
/// cleared to `clear`, read back into `pixels`, the silhouette lit up and to the left.
fn renderRig(backend: anytype, camera: engine.camera.Camera, silhouette: engine.renderer2d.Renderer2D.RigSilhouette, pieces: []const RigPiece, clear: math.Color, pixels: []u8) !void {
    return renderRigLit(backend, camera, silhouette, .{}, pieces, clear, pixels);
}

/// `renderRig` with the silhouette posed as `pose` says — its light.
fn renderRigLit(backend: anytype, camera: engine.camera.Camera, silhouette: engine.renderer2d.Renderer2D.RigSilhouette, pose: engine.renderer2d.Renderer2D.RigSilhouettePose, pieces: []const RigPiece, clear: math.Color, pixels: []u8) !void {
    return renderRigPlaced(backend, camera, silhouette, pose, pieces, .{ .position = .{ .x = 0, .y = 0, .z = 0.5 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 }, clear, pixels);
}

/// `renderRigLit` with the rig placed at `placement`.
fn renderRigPlaced(backend: anytype, camera: engine.camera.Camera, silhouette: engine.renderer2d.Renderer2D.RigSilhouette, silhouette_pose: engine.renderer2d.Renderer2D.RigSilhouettePose, pieces: []const RigPiece, placement: math.Transform2D, clear: math.Color, pixels: []u8) !void {
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    const page = try Fixtures.texture(gpu, 32, 16, rigTexel);
    defer gpu.destroyTexture(page);
    try Fixtures.waitForUploads(gpu);
    RigAtlas.atlas = .{ .page = page, .layout = &rig_layout, .pixels_per_unit = 1, .filter = .nearest };
    var context: u8 = 0;
    var assets: engine.AssetSet = .init(allocator, .{ .ctx = &context, .vtab = &RigAtlas.vtab });
    defer assets.deinit();

    const Renderer2D = engine.renderer2d.Renderer2D;
    var renderer = try Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    renderer.setClearColor(group, clear);
    var parts: [8]Renderer2D.RigPart = undefined;
    var poses: [8]Renderer2D.RigPartPose = undefined;
    for (pieces, parts[0..pieces.len], poses[0..pieces.len], 0..) |piece, *part, *pose, index| {
        part.* = .{ .sprite = .{ .atlas = RigAtlas.handle, .sprite = piece.sprite } };
        pose.* = .{
            .part = @intCast(index),
            .tint = .{ .r = 1, .g = 1, .b = 1, .a = piece.alpha },
            .shape = .{ .matrix = (math.Transform2D{ .position = .{ .x = piece.x, .y = piece.y, .z = 0 }, .scale = .{ .x = piece.scale[0], .y = piece.scale[1] }, .rotation = 0 }).mat4() },
            .silhouette = if (piece.member) |member| .{ .silhouette = 0, .member = member, .tone = piece.tone, .edge = piece.edge, .tone_from = piece.tone_from, .edge_from = piece.edge_from } else null,
        };
    }
    const rig = try renderer.addRig(group, &assets, parts[0..pieces.len], &.{silhouette}, placement.mat4());
    try renderer.poseRig(rig, poses[0..pieces.len], &.{silhouette_pose});
    try renderSized(backend, &renderer, group, camera, rig_size, .r8g8b8a8_srgb, pixels);
}

const pixel_camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1.0 } }) };

test "a silhouette's outline is a ring as wide as it says, in the figure's units scaled by the zoom and in points not" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    const square = [_]RigPiece{.{ .sprite = "red", .x = 0, .member = 0 }};

    // Two units wide, a pixel a unit: the red square on columns 28..35, rows 12..19. A pixel k out from
    // the nearest red one is covered by `clamp(2 + 1 - k, 0, 1)` of the line: whole at 1 and 2, none at
    // 3, where the clear shows — black.
    try renderRig(backend, pixel_camera, .{ .outline = .{ .width = 2, .color = magenta_line }, .members = &.{.{}} }, &square, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 31, .row = 15, .rgba = Fixtures.red, .what = "inside the silhouette, its slot's color" },
        .{ .column = 27, .row = 15, .rgba = Fixtures.magenta, .what = "outline, a pixel left" },
        .{ .column = 26, .row = 15, .rgba = Fixtures.magenta, .what = "outline, two pixels left" },
        .{ .column = 25, .row = 15, .rgba = Fixtures.black, .what = "past the outline, left" },
        .{ .column = 37, .row = 15, .rgba = Fixtures.magenta, .what = "outline, two pixels right" },
        .{ .column = 38, .row = 15, .rgba = Fixtures.black, .what = "past the outline, right" },
        .{ .column = 31, .row = 10, .rgba = Fixtures.magenta, .what = "outline, two pixels up" },
        .{ .column = 31, .row = 9, .rgba = Fixtures.black, .what = "past the outline, up" },
    });

    // Zoomed to two pixels a unit, the square is 16 pixels, columns 24..39 and rows 8..23. The figure's
    // two units are four pixels now: columns 20..23 the line, 19 the clear.
    const zoomed: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 2.0 } }) };
    try renderRig(backend, zoomed, .{ .outline = .{ .width = 2, .color = magenta_line }, .members = &.{.{}} }, &square, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 20, .row = 15, .rgba = Fixtures.magenta, .what = "figure units zoomed: four pixels out" },
        .{ .column = 19, .row = 15, .rgba = Fixtures.black, .what = "figure units zoomed: past four pixels" },
    });
    // Two points at a pixel a point stay two pixels at any zoom: columns 22..23, 21 the clear.
    try renderRig(backend, zoomed, .{ .unit = .points, .outline = .{ .width = 2, .color = magenta_line }, .members = &.{.{}} }, &square, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 22, .row = 15, .rgba = Fixtures.magenta, .what = "points zoomed: two pixels out" },
        .{ .column = 21, .row = 15, .rgba = Fixtures.black, .what = "points zoomed: past two pixels" },
        .{ .column = 24, .row = 15, .rgba = Fixtures.red, .what = "points zoomed: the square's own edge" },
    });
}

test "a silhouette keeps the draw order: a later run covers a slot drawn before it, and a slot drawn after covers the group and its outline" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    // Red in the silhouette at x -6 (columns 22..29), green in none at 0 (28..35), blue in the silhouette
    // at 6 (34..41), drawn in that order: two runs around a slot outside them.
    const pieces = [_]RigPiece{
        .{ .sprite = "red", .x = -6, .member = 0 },
        .{ .sprite = "green", .x = 0 },
        .{ .sprite = "blue", .x = 6, .member = 1 },
    };
    try renderRig(backend, pixel_camera, .{ .outline = .{ .width = 2, .color = magenta_line }, .members = &.{ .{}, .{} } }, &pieces, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &rig_order_probes);
    try reference.expect(std.testing.allocator, rig_size, &pixels, "tests/rendering/references/silhouettes.png");
}

const rig_order_probes = [_]Probe{
    .{ .column = 24, .row = 15, .rgba = Fixtures.red, .what = "the first run" },
    .{ .column = 38, .row = 15, .rgba = Fixtures.blue, .what = "the second run" },
    // Columns 28..29: red, then green over it — a slot drawn after the group's covers it.
    .{ .column = 28, .row = 15, .rgba = Fixtures.green, .what = "a slot drawn after a run covers it" },
    // Columns 34..35: green, then blue over it — the run after the slot covers it.
    .{ .column = 35, .row = 15, .rgba = Fixtures.blue, .what = "a run drawn after a slot covers it" },
    // Columns 30..33 are within two pixels of red or blue, so all the outline — under green, drawn
    // after it.
    .{ .column = 31, .row = 15, .rgba = Fixtures.green, .what = "a slot drawn after the outline covers it" },
    // The outline round both runs as one silhouette.
    .{ .column = 20, .row = 15, .rgba = Fixtures.magenta, .what = "the outline left of the first run" },
    .{ .column = 19, .row = 15, .rgba = Fixtures.black, .what = "past the outline, left" },
    .{ .column = 43, .row = 15, .rgba = Fixtures.magenta, .what = "the outline right of the second run" },
    .{ .column = 44, .row = 15, .rgba = Fixtures.black, .what = "past the outline, right" },
    .{ .column = 24, .row = 11, .rgba = Fixtures.magenta, .what = "the outline over the first run" },
    // Over green, (2, 3) from red's corner and (3, 3) from blue's: farther than 3 pixels, no line.
    .{ .column = 31, .row = 9, .rgba = Fixtures.black, .what = "nothing above the slot between" },
};

test "a silhouette is shaded on the side away from its light, and each slot toned, faded in from its bone" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    // The light toward +x, the shade two pixels at half darkness: a pixel is shaded where the pixel two
    // to its left is outside — columns 28 and 29 of the square on 28..35 — red 1 × 0.5 = 0.5, encoded
    // 188. Column 30 and the right edge are red whole.
    try renderRigLit(backend, pixel_camera, .{ .shade = .{ .offset = 2, .darkness = 0.5 }, .members = &.{.{}} }, .{ .toward_light = .{ .x = 1, .y = 0 } }, &.{.{ .sprite = "red", .x = 0, .member = 0 }}, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 28, .row = 15, .rgba = .{ 188, 0, 0, 255 }, .what = "shaded, the rim away from the light" },
        .{ .column = 29, .row = 15, .rgba = .{ 188, 0, 0, 255 }, .what = "shaded, two pixels in" },
        .{ .column = 30, .row = 15, .rgba = Fixtures.red, .what = "unshaded three pixels in" },
        .{ .column = 35, .row = 15, .rgba = Fixtures.red, .what = "unshaded on the side toward the light" },
    });

    // Two red slots: the first at x -8 (columns 20..27) toned 0.5 whole — encoded 188 — the second at
    // 8 (36..43) toned 0.5 faded in over 4 units from (4, 0.5), its left edge on row 15's center. Column
    // 36's center is 0.5 from it: 1 − 0.5 × 0.125 = 0.9375, encoded 248. Column 41's is 6.5 away, past 4:
    // 188.
    try renderRig(backend, pixel_camera, .{ .members = &.{ .{}, .{ .tone_distance = 4 } } }, &.{
        .{ .sprite = "red", .x = -8, .member = 0, .tone = 0.5 },
        .{ .sprite = "red", .x = 8, .member = 1, .tone = 0.5, .tone_from = .{ .x = 4, .y = 0.5 } },
    }, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 24, .row = 15, .rgba = .{ 188, 0, 0, 255 }, .what = "toned whole" },
        .{ .column = 36, .row = 15, .rgba = .{ 248, 0, 0, 255 }, .what = "toned little beside its bone" },
        .{ .column = 41, .row = 15, .rgba = .{ 188, 0, 0, 255 }, .what = "toned whole past its distance" },
    });
}

test "a slot's soft edge over an earlier slot mixes the two as they would be drawn toned, each by itself" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    // Red first on columns 28..35, blue at half coverage after it on 32..39: column 33 is blue at
    // a = 128/255 over red, each pixel `(1 − a) × red + a × blue` drawn as two sprites. Untoned: red
    // 0.498, blue 0.502 — encoded 187 and 188.
    const two: engine.renderer2d.Renderer2D.RigSilhouette = .{ .members = &.{ .{}, .{} } };
    try renderRig(backend, pixel_camera, two, &.{ .{ .sprite = "red", .x = 0, .member = 0 }, .{ .sprite = "half_blue", .x = 4, .member = 1 } }, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{.{ .column = 33, .row = 15, .rgba = .{ 187, 0, 188, 255 }, .what = "the plain mix, untoned" }});
    // The later slot toned 0.5: its blue a × 0.5 = 0.251, encoded 137, over red untouched — 187. Toning
    // the pixel by its topmost slot would darken red's half too, to 137.
    try renderRig(backend, pixel_camera, two, &.{ .{ .sprite = "red", .x = 0, .member = 0 }, .{ .sprite = "half_blue", .x = 4, .member = 1, .tone = 0.5 } }, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 33, .row = 15, .rgba = .{ 187, 0, 137, 255 }, .what = "the later slot toned, the earlier one under it not" },
        .{ .column = 37, .row = 15, .rgba = .{ 0, 0, 137, 255 }, .what = "the later slot toned over the clear" },
    });
    // The earlier slot toned 0.5 under it: red 0.5 × (1 − a) = 0.249, encoded 137, blue untouched.
    try renderRig(backend, pixel_camera, two, &.{ .{ .sprite = "red", .x = 0, .member = 0, .tone = 0.5 }, .{ .sprite = "half_blue", .x = 4, .member = 1 } }, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{.{ .column = 33, .row = 15, .rgba = .{ 137, 0, 188, 255 }, .what = "the earlier slot toned under the later one" }});
}

test "an inner edge lines an earlier slot where a later one lies over it, faded near the later slot's bone" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    // Red first on columns 28..35, blue after it on 32..39. A one-pixel edge falls on red's column 31,
    // a pixel from blue, black; column 30 is two pixels from it, red. Blue's fade from (0, 4) is a step at
    // 3 units: row 19's pixel on column 31, center (−0.5, −3.5), is 7.5 from it — edged; row 12's,
    // (−0.5, 3.5), is 0.7 — not.
    try renderRig(backend, pixel_camera, .{ .inner_edge = .{ .width = 1, .color = .black }, .members = &.{ .{}, .{ .edge_fade = .{ .near = 3, .far = 3 } } } }, &.{
        .{ .sprite = "red", .x = 0, .member = 0 },
        .{ .sprite = "blue", .x = 4, .member = 1, .edge_from = .{ .x = 0, .y = 4 } },
    }, .{ .r = 0.25, .g = 0.25, .b = 0.25, .a = 1 }, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 31, .row = 19, .rgba = Fixtures.black, .what = "edged far from the later slot's bone" },
        .{ .column = 31, .row = 12, .rgba = Fixtures.red, .what = "not edged near the later slot's bone" },
        .{ .column = 30, .row = 19, .rgba = Fixtures.red, .what = "not edged past the edge's width" },
        .{ .column = 33, .row = 19, .rgba = Fixtures.blue, .what = "the later slot itself, no edge" },
        // The clear: 0.25 encoded is 137, and nothing of the group's lines it.
        .{ .column = 26, .row = 15, .rgba = .{ 137, 137, 137, 255 }, .what = "outside the group, no edge" },
    });
}

test "a slot's soft edge too faint to be half its pixel leaves the earlier slot's rank, so the inner edge lines what shows" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    // Red first on columns 28..35, soft blue after it on 32..39, its column 32 a quarter covered. That
    // pixel shows red more than blue, so it keeps red's rank, and the one-pixel edge falls on it, a pixel
    // from blue's whole column 33: black. Column 31 is two pixels from blue: red. Taking the faintest blue
    // for blue's rank would put the edge on column 31 and leave column 32 the mix, 0.75 red and 0.25
    // blue, encoded 224 and 137.
    try renderRig(backend, pixel_camera, .{ .inner_edge = .{ .width = 1, .color = .black }, .members = &.{ .{}, .{} } }, &.{
        .{ .sprite = "red", .x = 0, .member = 0 },
        .{ .sprite = "soft_blue", .x = 4, .member = 1 },
    }, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 32, .row = 15, .rgba = Fixtures.black, .what = "the faint edge edged, as the earlier slot's" },
        .{ .column = 31, .row = 15, .rgba = Fixtures.red, .what = "past the edge's width from the later slot's half" },
        .{ .column = 33, .row = 15, .rgba = Fixtures.blue, .what = "the later slot whole, no edge" },
    });
    // Its shadow too, from what shows: blue casting two pixels from the light at +x, half dark. Column 30
    // reads column 32 — red's now — so takes none: red. Column 31 reads column 33, blue's: 0.5 red,
    // encoded 188. Taking the faintest blue for blue's would shadow column 30 too.
    try renderRigLit(backend, pixel_camera, .{ .members = &.{ .{}, .{ .shadow = .{ .offset = 2, .darkness = 0.5 } } } }, .{ .toward_light = .{ .x = 1, .y = 0 } }, &.{
        .{ .sprite = "red", .x = 0, .member = 0 },
        .{ .sprite = "soft_blue", .x = 4, .member = 1 },
    }, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 30, .row = 15, .rgba = Fixtures.red, .what = "no shadow from the faint edge" },
        .{ .column = 31, .row = 15, .rgba = .{ 188, 0, 0, 255 }, .what = "the shadow of the later slot's half" },
    });
}

test "a slot faded past covering any of its pixels shows nowhere, so it draws no inner edge" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    // The inner edge's scene, blue faded below a byte's first step, 1/255: its shape covers its
    // pixels whole, but at an alpha of 0.0001 it covers none of any, so it is no slot a pixel shows and
    // red's column 31, a pixel from it, stays red. Shown by its shape alone, it would edge column 31
    // black.
    try renderRig(backend, pixel_camera, .{ .inner_edge = .{ .width = 1, .color = .black }, .members = &.{ .{}, .{} } }, &.{
        .{ .sprite = "red", .x = 0, .member = 0 },
        .{ .sprite = "blue", .x = 4, .member = 1, .alpha = 0.0001 },
    }, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{.{ .column = 31, .row = 15, .rgba = Fixtures.red, .what = "no edge from a slot faded to nothing" }});
}

test "a slot that draws no inner edge leaves the earlier slot under it unedged" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    // The inner edge's scene, blue drawing none: red's column 31, a pixel from blue, is red. Blue's
    // edge drawn would make it black.
    try renderRig(backend, pixel_camera, .{ .inner_edge = .{ .width = 1, .color = .black }, .members = &.{ .{}, .{} } }, &.{
        .{ .sprite = "red", .x = 0, .member = 0 },
        .{ .sprite = "blue", .x = 4, .member = 1, .edge = false },
    }, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 31, .row = 15, .rgba = Fixtures.red, .what = "no edge from a slot that draws none" },
        .{ .column = 33, .row = 15, .rgba = Fixtures.blue, .what = "the later slot itself" },
    });
}

test "a light in the figure's frame turns with it, so a mirrored figure is shaded on its mirrored side" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    // The shade's scene — red on columns 28..35, the light toward +x, two pixels at half darkness — the
    // figure mirrored about its origin, which leaves the square where it is. In the world, the light
    // stays at +x: columns 28 and 29 shaded, 188, the right edge red.
    const mirrored: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0.5 }, .scale = .{ .x = -1, .y = 1 }, .rotation = 0 };
    const square = [_]RigPiece{.{ .sprite = "red", .x = 0, .member = 0 }};
    try renderRigPlaced(backend, pixel_camera, .{ .shade = .{ .offset = 2, .darkness = 0.5 }, .members = &.{.{}} }, .{ .toward_light = .{ .x = 1, .y = 0 } }, &square, mirrored, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 28, .row = 15, .rgba = .{ 188, 0, 0, 255 }, .what = "world light: shaded on the world's left" },
        .{ .column = 35, .row = 15, .rgba = Fixtures.red, .what = "world light: lit on the world's right" },
    });
    // In the figure's frame, +x is the world's −x once mirrored: the light from the left, the shade on
    // columns 34 and 35, and 28 red.
    try renderRigPlaced(backend, pixel_camera, .{ .light_space = .figure, .shade = .{ .offset = 2, .darkness = 0.5 }, .members = &.{.{}} }, .{ .toward_light = .{ .x = 1, .y = 0 } }, &square, mirrored, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 35, .row = 15, .rgba = .{ 188, 0, 0, 255 }, .what = "figure light: shaded on the mirrored side" },
        .{ .column = 34, .row = 15, .rgba = .{ 188, 0, 0, 255 }, .what = "figure light: shaded two pixels in" },
        .{ .column = 28, .row = 15, .rgba = Fixtures.red, .what = "figure light: lit on the side its light is" },
    });
}

test "a slot's shadow falls away from the light onto the group's earlier slots alone" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    // Red first on columns 28..35, rows 12..19; blue after it on 36..43, twice as tall — rows 8..23 — its
    // shadow two pixels from the light at +x, half dark. A pixel is under it where the pixel two to its
    // right is blue: red's columns 34 and 35, 1 × 0.5 = 0.5, encoded 188; 33 is not. Row 9 has no red, so
    // the clear on column 34 there — 0.25, 137 — is no slot and takes no shadow; blue takes none of its
    // own.
    try renderRigLit(backend, pixel_camera, .{ .members = &.{ .{}, .{ .shadow = .{ .offset = 2, .darkness = 0.5 } } } }, .{ .toward_light = .{ .x = 1, .y = 0 } }, &.{
        .{ .sprite = "red", .x = 0, .member = 0 },
        .{ .sprite = "blue", .x = 8, .scale = .{ 1, 2 }, .member = 1 },
    }, .{ .r = 0.25, .g = 0.25, .b = 0.25, .a = 1 }, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 34, .row = 15, .rgba = .{ 188, 0, 0, 255 }, .what = "the earlier slot in the shadow" },
        .{ .column = 35, .row = 15, .rgba = .{ 188, 0, 0, 255 }, .what = "the earlier slot in the shadow, beside the caster" },
        .{ .column = 33, .row = 15, .rgba = Fixtures.red, .what = "the earlier slot past the shadow" },
        .{ .column = 34, .row = 9, .rgba = .{ 137, 137, 137, 255 }, .what = "no slot, no shadow" },
        .{ .column = 37, .row = 15, .rgba = Fixtures.blue, .what = "the caster takes none of its own" },
    });
}

test "a silhouette crossing the output's edge reads what lies past it, so its shade falls only where it is" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    // Red at x −32 covers columns −4..3, half past the output's left edge. The light toward +x, the shade
    // two pixels: a pixel is shaded where the one two to its left is outside, which on the output is
    // none — column 0 reads column −2, red. A region cut a pixel past the edge would read −2 as
    // outside, and shade columns 0 and 1 to 188.
    try renderRigLit(backend, pixel_camera, .{ .shade = .{ .offset = 2, .darkness = 0.5 }, .members = &.{.{}} }, .{ .toward_light = .{ .x = 1, .y = 0 } }, &.{.{ .sprite = "red", .x = -32, .member = 0 }}, .black, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 0, .row = 15, .rgba = Fixtures.red, .what = "the output's edge, its left past it red" },
        .{ .column = 1, .row = 15, .rgba = Fixtures.red, .what = "a pixel in from the edge" },
        .{ .column = 3, .row = 15, .rgba = Fixtures.red, .what = "the square's right edge, toward the light" },
        .{ .column = 4, .row = 15, .rgba = Fixtures.black, .what = "past the square" },
    });
}

/// A 64 x 128 output, one unit a pixel about the origin: a square centered on (x, y) covers columns
/// x + 28 to x + 35 and rows 60 − y to 67 − y.
const tall_size = math.Size2Du{ .width = 64, .height = 128 };

test "a mesh member is drawn frame after frame on one renderer, the images growing for a taller pose and shrinking back" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    const page = try Fixtures.texture(gpu, 32, 16, rigTexel);
    defer gpu.destroyTexture(page);
    try Fixtures.waitForUploads(gpu);
    RigAtlas.atlas = .{ .page = page, .layout = &rig_layout, .pixels_per_unit = 1, .filter = .nearest };
    var context: u8 = 0;
    var assets: engine.AssetSet = .init(allocator, .{ .ctx = &context, .vtab = &RigAtlas.vtab });
    defer assets.deinit();

    const Renderer2D = engine.renderer2d.Renderer2D;
    var renderer = try Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    renderer.setClearColor(group, .black);
    // Red as a mesh of two triangles over its whole image, its corners from the top-left
    // counterclockwise; blue a quad. Both in a silhouette outlined a pixel wide.
    const uvs = [_][2]f32{ .{ 0, 0 }, .{ 0, 8 }, .{ 8, 8 }, .{ 8, 0 } };
    const triangles = [_][3]u16{ .{ 0, 1, 2 }, .{ 2, 3, 0 } };
    const rig = try renderer.addRig(group, &assets, &.{
        .{ .sprite = .{ .atlas = RigAtlas.handle, .sprite = "red", .mesh = .{ .uvs = &uvs, .triangles = &triangles } } },
        .{ .sprite = .{ .atlas = RigAtlas.handle, .sprite = "blue" } },
    }, &.{.{ .outline = .{ .width = 1, .color = magenta_line }, .members = &.{ .{}, .{} } }}, (math.Transform2D{ .position = .{ .x = 0, .y = 0, .z = 0.5 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 }).mat4());
    const blue: Renderer2D.RigPartPose = .{ .part = 1, .shape = .{ .matrix = (math.Transform2D{ .position = .{ .x = 8, .y = 0, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 }).mat4() }, .silhouette = .{ .silhouette = 0, .member = 1 } };
    const square = [_]math.Vec2f{ .{ .x = -4, .y = 4 }, .{ .x = -4, .y = -4 }, .{ .x = 4, .y = -4 }, .{ .x = 4, .y = 4 } };
    const stretched = [_]math.Vec2f{ .{ .x = -4, .y = 50 }, .{ .x = -4, .y = -50 }, .{ .x = 4, .y = -50 }, .{ .x = 4, .y = 50 } };
    var pixels: [tall_size.width * tall_size.height * 4]u8 = undefined;

    // The square: red on columns 28..35 and blue on 36..43, rows 60..67, a pixel of outline round
    // them both and the clear a pixel further. Its region is 12 rows: the images' first 64.
    const square_probes = [_]Probe{
        .{ .column = 30, .row = 63, .rgba = Fixtures.red, .what = "the mesh member" },
        .{ .column = 40, .row = 63, .rgba = Fixtures.blue, .what = "the quad member" },
        .{ .column = 27, .row = 63, .rgba = Fixtures.magenta, .what = "the outline left of the mesh" },
        .{ .column = 26, .row = 63, .rgba = Fixtures.black, .what = "past the outline" },
        .{ .column = 30, .row = 59, .rgba = Fixtures.magenta, .what = "the outline over the mesh" },
        .{ .column = 30, .row = 58, .rgba = Fixtures.black, .what = "past it" },
        .{ .column = 44, .row = 63, .rgba = Fixtures.magenta, .what = "the outline right of the quad" },
    };
    try renderer.poseRig(rig, &.{ .{ .part = 0, .shape = .{ .vertices = &square }, .silhouette = .{ .silhouette = 0, .member = 0 } }, blue }, &.{.{}});
    try renderSized(backend, &renderer, group, pixel_camera, tall_size, .r8g8b8a8_srgb, &pixels);
    try expectProbeSet(&pixels, tall_size.width, &square_probes);
    try std.testing.expectEqual(@as(u32, 64), renderer.silhouette_pass.images.?.size.height);

    // The mesh stretched to rows 14..113: a region of 104 rows, past the images' 64 — they grow to 128,
    // packed again from their top, and both frames draw where they should.
    try renderer.poseRig(rig, &.{ .{ .part = 0, .shape = .{ .vertices = &stretched }, .silhouette = .{ .silhouette = 0, .member = 0 } }, blue }, &.{.{}});
    try renderSized(backend, &renderer, group, pixel_camera, tall_size, .r8g8b8a8_srgb, &pixels);
    try expectProbeSet(&pixels, tall_size.width, &.{
        .{ .column = 30, .row = 20, .rgba = Fixtures.red, .what = "the stretched mesh, near its top" },
        .{ .column = 30, .row = 110, .rgba = Fixtures.red, .what = "the stretched mesh, near its bottom" },
        .{ .column = 30, .row = 13, .rgba = Fixtures.magenta, .what = "the outline over the stretched mesh" },
        .{ .column = 30, .row = 12, .rgba = Fixtures.black, .what = "past it" },
        .{ .column = 27, .row = 20, .rgba = Fixtures.magenta, .what = "the outline beside it, far from the quad" },
        .{ .column = 40, .row = 63, .rgba = Fixtures.blue, .what = "the quad member, as it was" },
        .{ .column = 40, .row = 58, .rgba = Fixtures.black, .what = "two pixels over the quad, five from the mesh" },
    });
    try std.testing.expectEqual(@as(u32, 128), renderer.silhouette_pass.images.?.size.height);

    // Square again: the images hold more than twice its need, kept for 119 frames and made again at 64
    // on the 120th — still drawn as it should be.
    try renderer.poseRig(rig, &.{ .{ .part = 0, .shape = .{ .vertices = &square }, .silhouette = .{ .silhouette = 0, .member = 0 } }, blue }, &.{.{}});
    for (1..@TypeOf(renderer.silhouette_pass).shrink_after_frames) |_| {
        try renderSized(backend, &renderer, group, pixel_camera, tall_size, .r8g8b8a8_srgb, &pixels);
        try std.testing.expectEqual(@as(u32, 128), renderer.silhouette_pass.images.?.size.height);
    }
    try renderSized(backend, &renderer, group, pixel_camera, tall_size, .r8g8b8a8_srgb, &pixels);
    try std.testing.expectEqual(@as(u32, 64), renderer.silhouette_pass.images.?.size.height);
    try expectProbeSet(&pixels, tall_size.width, &square_probes);
}

// ---------------------------------------------------------------------------------------------------
// A rig's shape parts. Each scene is a rig of shapes — with `rig_layout`'s sprites where a test mixes
// them — drawn onto a 64 x 32 output cleared black, a pixel a unit about the origin, the rig placed at
// the origin: the pixel at column c and row r is centered on (c − 31.5, 15.5 − r). A shape's edge is
// spread over one pixel from how fast its distance moves, so a pixel centered half a pixel or more inside
// it is the shape's color exactly and one half a pixel or more outside it the clear: each exact probe
// below keeps that margin, worked out beside it. A pixel nearer its edge is checked as strictly between.

/// A rig's part posed: a shape with its head, or a sprite of `rig_layout` with its center, at (`x`, `y`),
/// turned `rotation` radians and scaled by `scale` in the rig's frame; in silhouette 0 as `member`, or in
/// none.
const ShapePiece = struct {
    part: engine.renderer2d.Renderer2D.RigPart,
    x: f32,
    y: f32 = 0,
    rotation: f32 = 0,
    scale: [2]f32 = .{ 1, 1 },
    member: ?u8 = null,
};

/// `pieces` drawn as one rig, posed in the order `order` names them, with `silhouette` if any, onto a
/// `rig_size` output cleared black, read back into `pixels`.
fn renderShapes(backend: anytype, pieces: []const ShapePiece, order: []const u16, silhouette: ?engine.renderer2d.Renderer2D.RigSilhouette, pixels: []u8) !void {
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    const page = try Fixtures.texture(gpu, 32, 16, rigTexel);
    defer gpu.destroyTexture(page);
    try Fixtures.waitForUploads(gpu);
    RigAtlas.atlas = .{ .page = page, .layout = &rig_layout, .pixels_per_unit = 1, .filter = .nearest };
    var context: u8 = 0;
    var assets: engine.AssetSet = .init(allocator, .{ .ctx = &context, .vtab = &RigAtlas.vtab });
    defer assets.deinit();

    const Renderer2D = engine.renderer2d.Renderer2D;
    var renderer = try Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    renderer.setClearColor(group, .black);
    var parts: [8]Renderer2D.RigPart = undefined;
    for (pieces, parts[0..pieces.len]) |piece, *part| part.* = piece.part;
    var poses: [8]Renderer2D.RigPartPose = undefined;
    for (order, poses[0..order.len]) |index, *pose| {
        const piece = pieces[index];
        pose.* = .{
            .part = index,
            .shape = .{ .matrix = (math.Transform2D{ .position = .{ .x = piece.x, .y = piece.y, .z = 0 }, .scale = .{ .x = piece.scale[0], .y = piece.scale[1] }, .rotation = piece.rotation }).mat4() },
            .silhouette = if (piece.member) |member| .{ .silhouette = 0, .member = member } else null,
        };
    }
    const silhouettes: []const Renderer2D.RigSilhouette = if (silhouette) |one| &.{one} else &.{};
    const silhouette_poses: []const Renderer2D.RigSilhouettePose = if (silhouette != null) &.{.{}} else &.{};
    const placement: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0.5 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 };
    const rig = try renderer.addRig(group, &assets, parts[0..pieces.len], silhouettes, placement.mat4());
    try renderer.poseRig(rig, poses[0..order.len], silhouette_poses);
    try renderSized(backend, &renderer, group, pixel_camera, rig_size, .r8g8b8a8_srgb, pixels);
}

/// Fails unless the pixel at (`column`, `row`) has `channel` strictly between `low` and `high` and the
/// other two color channels within the tolerance of 0: a shape's edge over the black clear.
fn expectEdgeBetween(pixels: []const u8, column: usize, row: usize, channel: usize, low: u8, high: u8, what: []const u8) !void {
    const got = pixels[(row * rig_size.width + column) * 4 ..][0..4];
    var others_clear = true;
    for (got[0..3], 0..) |value, index| {
        if (index != channel and value > reference.tolerance) others_clear = false;
    }
    if (!(got[channel] > low and got[channel] < high and others_clear)) {
        std.debug.print("{s} at ({}, {}): got {any}, expected channel {} between {} and {}\n", .{ what, column, row, got.*, channel, low, high });
        return error.ProbeMismatch;
    }
}

test "a capsule part covers its span along its bone, round at each end, its edge over a pixel" {
    // A capsule 16 long and 8 wide, its head at (−12, 0): x −12..4, y −4..4, its ends half circles of
    // radius 4 about (−8, 0) and (0, 0). Red, sRGB (255, 0, 0), is linear (1, 0, 0).
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    const pieces = [_]ShapePiece{.{ .part = .{ .shape = .{ .length = 16, .widths = .{ 8, 8 }, .color = "#ff0000" } }, .x = -12 }};
    try renderShapes(backend, &pieces, &.{0}, null, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 27, .row = 15, .rgba = Fixtures.red, .what = "inside, its color" },
        // (−10.5, 0.5) is 2.55 from (−8, 0), 1.45 inside the head's circle.
        .{ .column = 21, .row = 15, .rgba = Fixtures.red, .what = "inside the head end" },
        // (−12.5, 0.5) is 4.53 from (−8, 0): 0.53 past the head.
        .{ .column = 19, .row = 15, .rgba = Fixtures.black, .what = "past the head, the clear" },
        // (−11.5, 3.5) is 4.95 from (−8, 0): inside the box the capsule spans, outside its round end.
        .{ .column = 20, .row = 12, .rgba = Fixtures.black, .what = "the box's corner, cut round" },
        // (−4.5, 3.5) and (−4.5, 4.5): half a pixel inside its side and half a pixel outside.
        .{ .column = 27, .row = 12, .rgba = Fixtures.red, .what = "half a pixel inside its side" },
        .{ .column = 27, .row = 11, .rgba = Fixtures.black, .what = "half a pixel outside its side" },
        // (3.5, 0.5) is 3.54 from (0, 0), and (4.5, 0.5) 4.53: inside its tail end's circle by 0.46 —
        // covered 0.995, sRGB 254 — and past it.
        .{ .column = 35, .row = 15, .rgba = Fixtures.red, .what = "inside the tail end" },
        .{ .column = 36, .row = 15, .rgba = Fixtures.black, .what = "past the tail, the clear" },
    });
    // (−11.5, 1.5) is 3.81 from (−8, 0), 0.19 inside the edge: covered about 0.77, sRGB about 227.
    try expectEdgeBetween(&pixels, 20, 14, 0, 120, 250, "on the head's round edge");
}

test "a rounded part's corners are as round as it says, and an ellipse part tapers into an egg" {
    // Green, half round, 20 long and 8 wide from (−28, 0): x −28..−8, its corners circles of radius 2
    // — half of half its width — about (−26, ±2) and (−10, ±2). Blue, an ellipse 16 long from (8, 0),
    // 8 wide at its head and 4 at its tail, in a quad 16 by 8 about (16, 0).
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    const pieces = [_]ShapePiece{
        .{ .part = .{ .shape = .{ .length = 20, .widths = .{ 8, 8 }, .roundness = 0.5, .color = "#00ff00" } }, .x = -28 },
        .{ .part = .{ .shape = .{ .kind = .ellipse, .length = 16, .widths = .{ 8, 4 }, .color = "#0000ff" } }, .x = 8 },
    };
    try renderShapes(backend, &pieces, &.{ 0, 1 }, null, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        // (−27.5, 0.5), on the straight of its end, half a pixel inside; (−28.5, 0.5) half outside.
        .{ .column = 4, .row = 15, .rgba = Fixtures.green, .what = "the straight of its end" },
        .{ .column = 3, .row = 15, .rgba = Fixtures.black, .what = "past its end" },
        // (−27.5, 2.5) is 1.58 from (−26, 2), 0.42 inside its corner: covered 0.98, sRGB 253, where a
        // capsule's end — 4.30 from (−24, 0) — would leave it nearly clear.
        .{ .column = 4, .row = 13, .rgba = .{ 0, 253, 0, 255 }, .what = "inside its corner, past where a capsule's end is" },
        // `d`, 1 on an ellipse's edge, is `length(2 (x − 16) / 16, 2 y / (8 h))`, its height share `h`
        // running 1 to 0.5 along it. The egg at its wide end, (13.5, 2.5): `h` 0.83, `d` 0.82, inside by
        // a fifth of a pixel past the edge's spread. At its narrow end, (19.5, 3.5): `h` 0.64, `d` 1.43,
        // outside — where an ellipse that did not taper, `d` 0.98 there, would cover more than half.
        .{ .column = 45, .row = 13, .rgba = Fixtures.blue, .what = "the egg's wide end" },
        .{ .column = 51, .row = 12, .rgba = Fixtures.black, .what = "beside the egg's narrow end, which an ellipse would cover" },
    });
    // (−27.5, 3.5) is 2.12 from (−26, 2), 0.12 outside its corner: covered about 0.32, sRGB about 153,
    // where a square corner would be green.
    try expectEdgeBetween(&pixels, 4, 12, 1, 60, 230, "on its rounded corner");
}

test "a tapering part narrows from its head to its tail and reaches its overlaps before and past them" {
    // Red, fully round, 16 long from its head at (−20, 0), reaching 2 before it and 3 past its tail at
    // (−4, 0): x −22..−1, 10 wide at −22 and 4 at −1, its sides straight between, at y = 5 − 3 (x + 22) / 21.
    // The side runs along (0.990, −0.141); each end's circle touches the end and both sides: radius
    // 5 · 0.990 / 1.141 = 4.34 about (−17.66, 0), and 2 · 0.990 / 0.859 = 2.31 about (−3.31, 0).
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    const pieces = [_]ShapePiece{.{ .part = .{ .shape = .{ .length = 16, .widths = .{ 10, 4 }, .overlaps = .{ 2, 3 }, .color = "#ff0000" } }, .x = -20 }};
    try renderShapes(backend, &pieces, &.{0}, null, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        // (−18.5, 3.5) is 3.60 from (−17.66, 0): 0.74 inside the wide end.
        .{ .column = 13, .row = 12, .rgba = Fixtures.red, .what = "the wide end, 3.5 up" },
        // (−5.5, 3.5): the side is 2.64 high there, 0.85 below it — what a shape 10 wide its length covers.
        .{ .column = 26, .row = 12, .rgba = Fixtures.black, .what = "beside the narrow end, 3.5 up" },
        // (−21.5, 0.5) is 3.87 from (−17.66, 0): 0.47 inside, covered 0.997 — 1.5 before the bone's head,
        // inside the overlap — and (−23.5, 0.5), 5.86 from it, past it.
        .{ .column = 10, .row = 15, .rgba = Fixtures.red, .what = "the overlap before the head" },
        .{ .column = 8, .row = 15, .rgba = Fixtures.black, .what = "past the overlap before the head" },
        // (−1.5, 0.5) is 1.87 from (−3.31, 0): 0.43 inside, covered 0.987, sRGB 253 — 2.5 past the bone's
        // tail — and (0.5, 0.5), 3.84 from it, past it.
        .{ .column = 30, .row = 15, .rgba = .{ 253, 0, 0, 255 }, .what = "the overlap past the tail" },
        .{ .column = 32, .row = 15, .rgba = Fixtures.black, .what = "past the overlap past the tail" },
    });
}

test "a shape part follows its bone turned, mirrored and stretched across, as a sprite would" {
    // Red, a capsule 12 long and 6 wide, its head at (−16, −6) turned a quarter: x −19..−13 and y −6..6,
    // its tail's circle of radius 3 about (−16, 3). Blue, square-cornered, 16 long, 8 wide at its head
    // and 2 at its tail, its head at (16, 0) mirrored along its bone: it runs left to x 0, its side at
    // 4 − 3 s / 16 high s from its head. Green, square-cornered, 4 long and 2 wide from (−30, −10)
    // stretched three times across: x −30..−26 and y −13..−7.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    const pieces = [_]ShapePiece{
        .{ .part = .{ .shape = .{ .length = 12, .widths = .{ 6, 6 }, .color = "#ff0000" } }, .x = -16, .y = -6, .rotation = std.math.pi / 2.0 },
        .{ .part = .{ .shape = .{ .length = 16, .widths = .{ 8, 2 }, .roundness = 0, .color = "#0000ff" } }, .x = 16, .scale = .{ -1, 1 } },
        .{ .part = .{ .shape = .{ .length = 4, .widths = .{ 2, 2 }, .roundness = 0, .color = "#00ff00" } }, .x = -30, .y = -10, .scale = .{ 1, 3 } },
    };
    try renderShapes(backend, &pieces, &.{ 0, 1, 2 }, null, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 16, .row = 15, .rgba = Fixtures.red, .what = "the turned capsule" },
        // (−13.5, 0.5) and (−12.5, 0.5): half a pixel inside its side and half outside.
        .{ .column = 18, .row = 15, .rgba = Fixtures.red, .what = "inside the turned capsule's side" },
        .{ .column = 19, .row = 15, .rgba = Fixtures.black, .what = "outside the turned capsule's side" },
        // (−15.5, 5.5) is 2.55 from (−16, 3), inside its tail; (−15.5, 6.5), 3.54, past it — where a
        // capsule left lying along x would draw nothing at all.
        .{ .column = 16, .row = 10, .rgba = Fixtures.red, .what = "the turned capsule's tail, up the screen" },
        .{ .column = 16, .row = 9, .rgba = Fixtures.black, .what = "past the turned capsule's tail" },
        // (14.5, 2.5), 1.5 from the mirrored head where its side is 3.72 high; (1.5, 0.5), 14.5 from it
        // where the side is 1.28 high, 0.76 inside — both where an unmirrored part, at x 16..32, draws
        // nothing — and (1.5, 2.5), 1.2 above that side.
        .{ .column = 46, .row = 13, .rgba = Fixtures.blue, .what = "the mirrored part's wide head, on the right" },
        .{ .column = 33, .row = 15, .rgba = Fixtures.blue, .what = "the mirrored part's narrow tail, on the left" },
        .{ .column = 33, .row = 13, .rgba = Fixtures.black, .what = "above the mirrored part's narrow tail" },
        // (16.5, 0.5): half a pixel right of its square head.
        .{ .column = 48, .row = 15, .rgba = Fixtures.black, .what = "past the mirrored part's head" },
        // (−28.5, −9.5) and (−28.5, −7.5), 2.5 above its axis, half a pixel inside its stretched side —
        // which unstretched, 1 from the axis, leaves it clear — and (−28.5, −6.5), half outside.
        .{ .column = 3, .row = 25, .rgba = Fixtures.green, .what = "the stretched part" },
        .{ .column = 3, .row = 23, .rgba = Fixtures.green, .what = "inside the stretched part's side" },
        .{ .column = 3, .row = 22, .rgba = Fixtures.black, .what = "outside the stretched part's side" },
    });
}

test "a shape part and a sprite part are drawn in their pose's order, either over the other" {
    // Red, an 8 x 8 sprite centered on the origin: columns 28..35, rows 12..19. Green, a capsule 16 long
    // and 6 wide from (−8, 0): x −8..8, y −3..3. They overlap at (0.5, 0.5).
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    const pieces = [_]ShapePiece{
        .{ .part = .{ .sprite = .{ .atlas = RigAtlas.handle, .sprite = "red" } }, .x = 0 },
        .{ .part = .{ .shape = .{ .length = 16, .widths = .{ 6, 6 }, .color = "#00ff00" } }, .x = -8 },
    };
    // (−7.5, 0.5) is 2.55 from the capsule's head circle about (−5, 0): the capsule alone. (0.5, 3.5)
    // is half a pixel above its side: the sprite alone.
    const alone = [_]Probe{
        .{ .column = 24, .row = 15, .rgba = Fixtures.green, .what = "the capsule alone" },
        .{ .column = 32, .row = 12, .rgba = Fixtures.red, .what = "the sprite alone" },
    };
    try renderShapes(backend, &pieces, &.{ 0, 1 }, null, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &alone);
    try expectProbeSet(&pixels, rig_size.width, &.{.{ .column = 32, .row = 15, .rgba = Fixtures.green, .what = "the shape posed after the sprite, over it" }});
    try renderShapes(backend, &pieces, &.{ 1, 0 }, null, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &alone);
    try expectProbeSet(&pixels, rig_size.width, &.{.{ .column = 32, .row = 15, .rgba = Fixtures.red, .what = "the sprite posed after the shape, over it" }});
}

test "a shape part in a silhouette is drawn into it, outlined round its own round outline" {
    // The capsule of the first shape test — x −12..4, y −4..4, round about (−8, 0) and (0, 0) — a member
    // of a silhouette outlined two units wide in magenta. A pixel k out from the nearest covered one is
    // covered by `clamp(2 + 1 − k, 0, 1)` of the line: (−10.5, 0.5) is covered, (−11.5, 0.5) nearly and
    // (−12.5, 0.5) not at all, so (−13.5, 0.5), two from the first, is the line and (−14.5, 0.5), three
    // from it, the clear; above it, (−4.5, 4.5) and (−4.5, 5.5) are one and two out, (−4.5, 6.5) three.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    const pieces = [_]ShapePiece{.{ .part = .{ .shape = .{ .length = 16, .widths = .{ 8, 8 }, .color = "#ff0000" } }, .x = -12, .member = 0 }};
    try renderShapes(backend, &pieces, &.{0}, .{ .outline = .{ .width = 2, .color = magenta_line }, .members = &.{.{}} }, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 27, .row = 15, .rgba = Fixtures.red, .what = "the member, its color" },
        .{ .column = 18, .row = 15, .rgba = Fixtures.magenta, .what = "the outline past its round head" },
        .{ .column = 17, .row = 15, .rgba = Fixtures.black, .what = "past the outline" },
        .{ .column = 27, .row = 11, .rgba = Fixtures.magenta, .what = "the outline a pixel above its side" },
        .{ .column = 27, .row = 10, .rgba = Fixtures.magenta, .what = "the outline two pixels above its side" },
        .{ .column = 27, .row = 9, .rgba = Fixtures.black, .what = "past the outline above it" },
    });
}

test "a shape part's edge between pixels is spread over a pixel either side of it, past its quad's edge too, turned or not" {
    // Red, a capsule 16 long and 8 wide from (−12, 0.3): its sides at y 4.3 and −3.7, on its quad's top
    // and bottom edges. (−4.5, 4.5) is 0.2 outside the top side — outside the quad, which a quad drawn
    // only to its edge leaves the clear — and (−4.5, −3.5) 0.2 inside the bottom one. Spread over a
    // pixel, a pixel d past an edge is covered `1 − smoothstep(−0.5, 0.5, d)`: 0.216 at 0.2 out, sRGB
    // 128, and 0.784 at 0.2 in, sRGB 229.
    // Green, the same capsule turned 45° from (13.813, −1.127): 8 along its axis and 4.2 across it,
    // (13.813, −1.127) + (8 − 4.2, 8 + 4.2) / √2 = (16.5, 7.5), a pixel's center 0.2 outside its side
    // and outside its quad; 8 along its axis, (19.47, 4.53), inside it.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    const pieces = [_]ShapePiece{
        .{ .part = .{ .shape = .{ .length = 16, .widths = .{ 8, 8 }, .color = "#ff0000" } }, .x = -12, .y = 0.3 },
        .{ .part = .{ .shape = .{ .length = 16, .widths = .{ 8, 8 }, .color = "#00ff00" } }, .x = 13.813, .y = -1.127, .rotation = std.math.pi / 4.0 },
    };
    try renderShapes(backend, &pieces, &.{ 0, 1 }, null, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 27, .row = 15, .rgba = Fixtures.red, .what = "inside the capsule" },
        .{ .column = 27, .row = 11, .rgba = .{ 128, 0, 0, 255 }, .what = "0.2 past the capsule's side, past its quad's edge" },
        .{ .column = 27, .row = 19, .rgba = .{ 229, 0, 0, 255 }, .what = "0.2 inside the capsule's other side" },
        .{ .column = 27, .row = 10, .rgba = Fixtures.black, .what = "1.2 past the capsule's side" },
        .{ .column = 51, .row = 11, .rgba = Fixtures.green, .what = "inside the turned capsule" },
        .{ .column = 48, .row = 8, .rgba = .{ 0, 128, 0, 255 }, .what = "0.2 past the turned capsule's side, past its quad's edge" },
    });
}

test "a rig handed to the renderer by RigFigure is drawn as its rig set posed it, each part's tint times the figure's" {
    // A rig of one bone at the origin turned a quarter, a white capsule 16 long and 8 wide on it from
    // its joint: x −4..4, y 0..16, posed by a real rig set and handed on by `engine.RigFigure` — once
    // at white, its color, and once tinted green, as the editor draws a silhouette preview in black.
    // (0.5, 8.5) is inside it, (6.5, 8.5) beside it, where a capsule left lying along x is not.
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;
    var context: u8 = 0;
    var assets: engine.AssetSet = .init(allocator, .{ .ctx = &context, .vtab = &RigAtlas.vtab });
    defer assets.deinit();
    const bones = [_]asset.Rig.Bone{ .{ .name = "root" }, .{ .name = "arm", .parent = "root", .rotation = 90, .length = 16 } };
    const slots = [_]asset.Rig.Slot{.{ .name = "arm", .bone = "arm", .attachment = "arm" }};
    const attachments = [_]asset.Rig.Attachment{.{ .name = "arm", .shape = .{ .length = 16, .widths = .{ 8, 8 }, .color = "#ffffff" } }};
    const file: asset.Rig = .{ .pixels_per_unit = 1, .bones = &bones, .slots = &slots, .attachments = &attachments };
    var skeleton = try engine.rig2d.Skeleton.init(allocator, &file, &.{.{ 0, 0 }}, null);
    defer skeleton.deinit();
    var rigs: engine.rig2d.RigSet = .init(allocator);
    defer rigs.deinit();
    const played = try rigs.add(&skeleton);
    _ = try rigs.update(0);

    const Renderer2D = engine.renderer2d.Renderer2D;
    var renderer = try Renderer2D.init(allocator, gpu, .{});
    defer renderer.deinit();
    const group = try renderer.createGroup();
    renderer.setClearColor(group, .black);
    var figure: engine.RigFigure = .init(allocator);
    defer figure.deinit();
    const placement: math.Transform2D = .{ .position = .{ .x = 0, .y = -8, .z = 0.5 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 };
    const drawn = try figure.add(&renderer, group, &assets, &skeleton, placement.mat4());
    var pixels: [rig_size.width * rig_size.height * 4]u8 = undefined;
    try figure.pose(&renderer, &rigs, played, drawn, &skeleton, .white);
    try renderSized(backend, &renderer, group, pixel_camera, rig_size, .r8g8b8a8_srgb, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{
        .{ .column = 32, .row = 15, .rgba = .{ 255, 255, 255, 255 }, .what = "the capsule up its turned bone, white" },
        .{ .column = 38, .row = 15, .rgba = Fixtures.black, .what = "beside the turned capsule" },
    });
    try figure.pose(&renderer, &rigs, played, drawn, &skeleton, .{ .r = 0, .g = 1, .b = 0, .a = 1 });
    try renderSized(backend, &renderer, group, pixel_camera, rig_size, .r8g8b8a8_srgb, &pixels);
    try expectProbeSet(&pixels, rig_size.width, &.{.{ .column = 32, .row = 15, .rgba = Fixtures.green, .what = "the capsule tinted green by the figure" }});
}
