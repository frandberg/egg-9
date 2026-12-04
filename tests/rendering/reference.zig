//! Comparing a readback against a committed reference image — shared by every golden test, on every
//! backend: one reference for both, within `tolerance`.
//!
//! `EGG9_UPDATE_GOLDEN=1` rewrites the reference instead of comparing, from the backend whose
//! `writes_references` is set alone, so two runs never write one file; look at it before committing.
//! On a mismatch the render is written beside the reference as `<name>.<backend>.actual.png`, ignored
//! by git.

const std = @import("std");
const engine = @import("egg-9");
const zigimg = @import("zigimg");
const golden = @import("golden");

const math = engine.math;

/// Per channel, in 8-bit steps. Covers hardware sRGB encode against a shader's `pow`, fp16 rounding,
/// and blend precision across drivers — small next to anything a golden test exists to catch.
pub const tolerance = 2;

pub fn withinTolerance(got: *const [4]u8, want: *const [4]u8) bool {
    for (got, want) |a, b| {
        if (@abs(@as(i16, a) - @as(i16, b)) > tolerance) return false;
    }
    return true;
}

/// Compare `pixels` (tightly packed RGBA8, top row first) against `reference_path`, a `.png`, or
/// rewrite it under `EGG9_UPDATE_GOLDEN`.
pub fn expect(allocator: std.mem.Allocator, size: math.Size2Du, pixels: []const u8, reference_path: []const u8) !void {
    const io = std.testing.io;
    if (try std.testing.environ.containsUnempty(allocator, "EGG9_UPDATE_GOLDEN")) {
        if (!golden.writes_references) return;
        try writePng(allocator, size, reference_path, pixels);
        std.debug.print("\nwrote {s}; look at it before committing\n", .{reference_path});
        return;
    }

    var read_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    var reference = zigimg.Image.fromFilePath(allocator, io, reference_path, &read_buffer) catch |err| {
        std.debug.print("\ncould not read {s} ({t}); run with EGG9_UPDATE_GOLDEN=1 to create it\n", .{ reference_path, err });
        return err;
    };
    defer reference.deinit(allocator);

    if (reference.width != size.width or reference.height != size.height or reference.pixels != .rgba32) {
        std.debug.print("\n{s} is {}x{} {t}, expected {}x{} rgba32\n", .{ reference_path, reference.width, reference.height, reference.pixels, size.width, size.height });
        return error.ReferenceShapeMismatch;
    }
    const expected = std.mem.sliceAsBytes(reference.pixels.rgba32);

    var mismatched: usize = 0;
    for (0..size.width * size.height) |index| {
        const got = pixels[index * 4 ..][0..4];
        const want = expected[index * 4 ..][0..4];
        if (withinTolerance(got, want)) continue;
        if (mismatched < 8) {
            std.debug.print("pixel ({}, {}): got {any}, reference {any}\n", .{ index % size.width, index / size.width, got.*, want.* });
        }
        mismatched += 1;
    }
    if (mismatched > 0) {
        const stem = reference_path[0 .. reference_path.len - ".png".len];
        const actual_path = try std.fmt.allocPrint(allocator, "{s}.{s}.actual.png", .{ stem, golden.backend });
        defer allocator.free(actual_path);
        try writePng(allocator, size, actual_path, pixels);
        std.debug.print("{} pixels differ from {s} by more than {}; this render is in {s}\n", .{ mismatched, reference_path, tolerance, actual_path });
        return error.ReferenceMismatch;
    }
}

pub fn writePng(allocator: std.mem.Allocator, size: math.Size2Du, path: []const u8, pixels: []const u8) !void {
    var image = try zigimg.Image.fromRawPixels(allocator, size.width, size.height, pixels, .rgba32);
    defer image.deinit(allocator);
    var write_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    try image.writeToFilePath(allocator, std.testing.io, path, &write_buffer, .{ .png = .{} });
}
