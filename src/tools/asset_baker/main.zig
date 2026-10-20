//! The asset pipeline's baker: turns a source file into an artifact of another shape, at build time.
//! Fonts are the first — a TrueType face into a distance-field page and its `asset.FontLayout`.
//!
//! Driven by a cached `Run` per entry in `build/assets/assets.zig`, as `mr_glsl` is per shader, never
//! typed. Apart from `asset_registry`, which edits the registry and generates what is read from it:
//! this one links C (stb_truetype), which the registry tool has no reason to carry. See `CLAUDE.md`.

const std = @import("std");
const clap = @import("clap");
const asset = @import("asset");
const zigimg = @import("zigimg");

const font = @import("font.zig");

const Command = enum { font };

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();

    var iter = try init.minimal.args.iterateAllocator(allocator);
    _ = iter.next(); // exe

    const command_text = iter.next() orelse return fail("missing command\n{s}", .{usage});
    const command = std.meta.stringToEnum(Command, command_text) orelse
        return fail("unknown command '{s}'\n{s}", .{ command_text, usage });

    switch (command) {
        .font => try bakeFont(init, allocator, &iter),
    }
}

const font_usage =
    \\-h, --help                 Show this help.
    \\    --source <str>         The TrueType file.
    \\    --bake-size <u32>      Pixels per em the field is baked at.
    \\    --distance-range <u32> The field's span in pixels, outside to inside.
    \\    --charset <str>        Which codepoints: ascii or latin1.
    \\    --page-name <str>      The page's file name, as the layout names it.
    \\    --layout <str>         Where to write the layout.
    \\    --page <str>           Where to write the page image.
    \\
;

fn bakeFont(init: std.process.Init, allocator: std.mem.Allocator, iter: *std.process.Args.Iterator) !void {
    const params = comptime clap.parseParamsComptime(font_usage);
    var diag: clap.Diagnostic = .{};
    var res = clap.parseEx(clap.Help, &params, .{ .str = clap.parsers.string, .u32 = clap.parsers.int(u32, 10) }, iter, .{
        .allocator = allocator,
        .diagnostic = &diag,
    }) catch |err| {
        var buffer: [512]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        diag.report(&stderr.interface, err) catch {};
        stderr.interface.flush() catch {};
        return fail("see `font --help`", .{});
    };
    defer res.deinit();
    if (res.args.help != 0) return fail("usage: asset_baker font [options]\n\n{s}", .{font_usage});

    const source = res.args.source orelse return fail("font needs --source", .{});
    const page_name = res.args.@"page-name" orelse return fail("font needs --page-name", .{});
    const layout_path = res.args.layout orelse return fail("font needs --layout", .{});
    const page_path = res.args.page orelse return fail("font needs --page", .{});
    const charset_text = res.args.charset orelse "ascii";
    const metadata: asset.font.MetaData = .{
        .bake_size = res.args.@"bake-size" orelse (asset.font.MetaData{}).bake_size,
        .distance_range = res.args.@"distance-range" orelse (asset.font.MetaData{}).distance_range,
        .charset = std.meta.stringToEnum(asset.font.Charset, charset_text) orelse
            return fail("unknown charset '{s}'", .{charset_text}),
    };

    const ttf = std.Io.Dir.cwd().readFileAlloc(init.io, source, allocator, .limited(64 << 20)) catch |err| {
        return fail("cannot read '{s}': {t}", .{ source, err });
    };
    const baked = font.bake(allocator, ttf, metadata, page_name) catch |err| {
        return fail("cannot bake '{s}': {t}", .{ source, err });
    };

    var written: std.Io.Writer.Allocating = .init(allocator);
    try baked.layout.write(&written.writer);
    std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = layout_path, .data = written.written() }) catch |err| {
        return fail("cannot write '{s}': {t}", .{ layout_path, err });
    };

    const size = baked.layout.page_size;
    var image = try zigimg.Image.fromRawPixels(allocator, size.w, size.h, baked.page, .grayscale8);
    defer image.deinit(allocator);
    var write_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    image.writeToFilePath(allocator, init.io, page_path, &write_buffer, .{ .png = .{} }) catch |err| {
        return fail("cannot write '{s}': {t}", .{ page_path, err });
    };
}

const usage =
    \\usage: asset_baker <command> [options]
    \\
    \\  font    Bake a TrueType face into a distance-field page and its layout.
    \\
    \\Driven by the build, one run per registry entry; not meant to be typed.
    \\
;

fn fail(comptime fmt: []const u8, fmt_args: anytype) error{BakeFailed} {
    std.debug.print("asset_baker: " ++ fmt ++ "\n", fmt_args);
    return error.BakeFailed;
}

test {
    _ = @import("font.zig");
    _ = @import("pack.zig");
    _ = @import("TrueType.zig");
    _ = @import("gpos.zig");
    _ = @import("sfnt.zig");
}
