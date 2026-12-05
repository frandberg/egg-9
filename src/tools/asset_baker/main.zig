//! The asset pipeline's baker: turns a source file into an artifact of another shape, at build time.
//! A TrueType face into a distance-field page and its `asset.FontLayout`; a glTF model into an
//! `asset.MeshLayout`, its buffer and its pages, or into an `asset.CollisionMeshLayout` and its buffer.
//!
//! Driven by a cached `Run` per entry in `build/assets/assets.zig`, as `mr_glsl` is per shader, never
//! typed. A tool apart from `asset_registry`, which edits the registry (`CLAUDE.md`).

const std = @import("std");
const clap = @import("clap");
const asset = @import("asset");
const zigimg = @import("zigimg");

const font = @import("font/font.zig");
const mesh = @import("mesh/mesh.zig");
const collision = @import("collision_mesh/collision_mesh.zig");
const Gltf = @import("model/Gltf.zig");

const Command = enum { font, mesh, @"collision-mesh" };

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();

    var iter = try init.minimal.args.iterateAllocator(allocator);
    _ = iter.next(); // exe

    const command_text = iter.next() orelse return fail("missing command\n{s}", .{usage});
    const command = std.meta.stringToEnum(Command, command_text) orelse
        return fail("unknown command '{s}'\n{s}", .{ command_text, usage });

    switch (command) {
        .font => try bakeFont(init, allocator, &iter),
        .mesh => try bakeMesh(init, allocator, &iter),
        .@"collision-mesh" => try bakeCollisionMesh(init, allocator, &iter),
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
        var stderr = std.Io.File.stderr().writerStreaming(init.io, &buffer);
        diag.report(&stderr.interface, err) catch {};
        stderr.interface.flush() catch {};
        return fail("see `font --help`", .{});
    };
    defer res.deinit();
    if (res.args.help != 0) return printHelp(init.io, "font", font_usage);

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

const mesh_usage =
    \\-h, --help                 Show this help.
    \\    --source <str>         The glTF model, .gltf or .glb.
    \\    --name <str>           What the layout, its buffer and its pages are named after.
    \\    --out-dir <str>        The directory to write them into, which must exist.
    \\    --max-simplified-levels <u8>  Simpler levels of detail beside each full surface, at most.
    \\    --no-clusters                 No clusters and hierarchy, however large a submesh.
    \\
;

fn bakeMesh(init: std.process.Init, allocator: std.mem.Allocator, iter: *std.process.Args.Iterator) !void {
    const params = comptime clap.parseParamsComptime(mesh_usage);
    var diag: clap.Diagnostic = .{};
    var res = clap.parseEx(clap.Help, &params, .{ .str = clap.parsers.string, .u8 = clap.parsers.int(u8, 10) }, iter, .{
        .allocator = allocator,
        .diagnostic = &diag,
    }) catch |err| {
        var buffer: [512]u8 = undefined;
        var stderr = std.Io.File.stderr().writerStreaming(init.io, &buffer);
        diag.report(&stderr.interface, err) catch {};
        stderr.interface.flush() catch {};
        return fail("see `mesh --help`", .{});
    };
    defer res.deinit();
    if (res.args.help != 0) return printHelp(init.io, "mesh", mesh_usage);

    const source = res.args.source orelse return fail("mesh needs --source", .{});
    const name = res.args.name orelse return fail("mesh needs --name", .{});
    const out_dir_path = res.args.@"out-dir" orelse return fail("mesh needs --out-dir", .{});

    const cwd = std.Io.Dir.cwd();
    const model = cwd.readFileAlloc(init.io, source, allocator, .limited(asset.gltf.max_model_bytes)) catch |err| {
        return fail("cannot read '{s}': {t}", .{ source, err });
    };
    var beside: Beside = .{ .io = init.io, .allocator = allocator, .dir = std.fs.path.dirname(source) orelse "." };
    const metadata: asset.mesh.MetaData = .{
        .max_simplified_levels = res.args.@"max-simplified-levels" orelse (asset.mesh.MetaData{}).max_simplified_levels,
        .clusters = res.args.@"no-clusters" == 0,
    };
    const baked = mesh.bake(allocator, model, beside.files(), name, metadata) catch |err| {
        return fail("cannot bake '{s}': {t}", .{ source, err });
    };

    var out_dir = cwd.openDir(init.io, out_dir_path, .{}) catch |err| return fail("cannot open '{s}': {t}", .{ out_dir_path, err });
    defer out_dir.close(init.io);
    var written: std.Io.Writer.Allocating = .init(allocator);
    try baked.layout.write(&written.writer);
    const layout_name = try std.fmt.allocPrint(allocator, "{s}.json", .{name});
    const outputs = [_]mesh.Page{ .{ .name = layout_name, .bytes = written.written() }, .{ .name = baked.layout.buffer, .bytes = baked.buffer } };
    for (&outputs) |output| try writeOutput(init.io, out_dir, out_dir_path, output);
    for (baked.pages) |page| try writeOutput(init.io, out_dir, out_dir_path, page);
}

const collision_usage =
    \\-h, --help                 Show this help.
    \\    --source <str>         The glTF model, .gltf or .glb.
    \\    --name <str>           What the layout and its buffer are named after.
    \\    --out-dir <str>        The directory to write them into, which must exist.
    \\
;

fn bakeCollisionMesh(init: std.process.Init, allocator: std.mem.Allocator, iter: *std.process.Args.Iterator) !void {
    const params = comptime clap.parseParamsComptime(collision_usage);
    var diag: clap.Diagnostic = .{};
    var res = clap.parseEx(clap.Help, &params, .{ .str = clap.parsers.string }, iter, .{
        .allocator = allocator,
        .diagnostic = &diag,
    }) catch |err| {
        var buffer: [512]u8 = undefined;
        var stderr = std.Io.File.stderr().writerStreaming(init.io, &buffer);
        diag.report(&stderr.interface, err) catch {};
        stderr.interface.flush() catch {};
        return fail("see `collision-mesh --help`", .{});
    };
    defer res.deinit();
    if (res.args.help != 0) return printHelp(init.io, "collision-mesh", collision_usage);

    const source = res.args.source orelse return fail("collision-mesh needs --source", .{});
    const name = res.args.name orelse return fail("collision-mesh needs --name", .{});
    const out_dir_path = res.args.@"out-dir" orelse return fail("collision-mesh needs --out-dir", .{});

    const cwd = std.Io.Dir.cwd();
    const model = cwd.readFileAlloc(init.io, source, allocator, .limited(asset.gltf.max_model_bytes)) catch |err| {
        return fail("cannot read '{s}': {t}", .{ source, err });
    };
    var beside: Beside = .{ .io = init.io, .allocator = allocator, .dir = std.fs.path.dirname(source) orelse "." };
    const baked = collision.bake(allocator, model, beside.files(), name) catch |err| {
        return fail("cannot bake '{s}': {t}", .{ source, err });
    };

    var out_dir = cwd.openDir(init.io, out_dir_path, .{}) catch |err| return fail("cannot open '{s}': {t}", .{ out_dir_path, err });
    defer out_dir.close(init.io);
    var written: std.Io.Writer.Allocating = .init(allocator);
    try baked.layout.write(&written.writer);
    const layout_name = try std.fmt.allocPrint(allocator, "{s}.json", .{name});
    try writeOutput(init.io, out_dir, out_dir_path, .{ .name = layout_name, .bytes = written.written() });
    try writeOutput(init.io, out_dir, out_dir_path, .{ .name = baked.layout.buffer, .bytes = baked.buffer });
}

fn writeOutput(io: std.Io, dir: std.Io.Dir, dir_path: []const u8, output: mesh.Page) !void {
    dir.writeFile(io, .{ .sub_path = output.name, .data = output.bytes }) catch |err| {
        return fail("cannot write '{s}' in '{s}': {t}", .{ output.name, dir_path, err });
    };
}

/// The files a model names, read from the directory it is in.
const Beside = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    dir: []const u8,

    fn files(self: *Beside) Gltf.Files {
        return .{ .context = self, .readFn = read };
    }

    fn read(context: ?*anyopaque, name: []const u8) Gltf.Files.ReadError![]const u8 {
        const self: *Beside = @ptrCast(@alignCast(context.?));
        const path = try std.fs.path.join(self.allocator, &.{ self.dir, name });
        return std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(asset.gltf.max_model_bytes)) catch |err| switch (err) {
            error.OutOfMemory => |e| e,
            else => error.ModelFileUnreadable,
        };
    }
};

const usage =
    \\usage: asset_baker <command> [options]
    \\
    \\  font    Bake a TrueType face into a distance-field page and its layout.
    \\  mesh    Bake a glTF model into a mesh layout, its buffer and its pages.
    \\  collision-mesh
    \\          Bake a glTF model into a collision mesh: its triangles, their real edges and a tree.
    \\
    \\Driven by the build, one run per registry entry; not meant to be typed.
    \\
;

/// A command's options, on stdout: asked for, so not a failure.
fn printHelp(io: std.Io, comptime command: []const u8, comptime options: []const u8) std.Io.Writer.Error!void {
    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &buffer);
    try out.interface.writeAll("usage: asset_baker " ++ command ++ " [options]\n\n" ++ options);
    try out.interface.flush();
}

fn fail(comptime fmt: []const u8, fmt_args: anytype) error{BakeFailed} {
    std.debug.print("asset_baker: " ++ fmt ++ "\n", fmt_args);
    return error.BakeFailed;
}

test {
    _ = @import("font/font.zig");
    _ = @import("mesh/mesh.zig");
    _ = @import("collision_mesh/collision_mesh.zig");
    _ = @import("model/model.zig");
}
