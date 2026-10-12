//! Rewrites C pointers to opaque types in a `translate-c` output into Zig single-item pointers.
//!
//! `translate-c` demotes a struct it cannot represent (a bitfield, an opaque member) to `opaque {}`,
//! but pointers to it that were translated *before* the demotion stay `[*c]T` — and Zig rejects a C
//! pointer to an opaque type ("indexable pointer to opaque type not allowed"), so the whole module
//! fails to compile over types nobody reads. ImGui's `imgui_internal.h` structs are the case at hand:
//! `ImGuiContext` and a dozen others have bitfields, and cimgui's public structs hold pointers to
//! them. `?*T` is what `translate-c` itself emits for a pointer to a type it already knew was opaque,
//! so this makes the output what it would have been with the demotion known up front.
//!
//! Usage: `opaque_pointer_fixup <input.zig> <output.zig>`.

const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len != 3) return error.Usage;
    const source = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], allocator, .unlimited);
    const fixed = try fixup(allocator, source);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[2], .data = fixed });
}

/// The rewritten source. Opaque names are collected first — `pub const X = opaque` and every alias
/// `pub const Y = X;` of one — then each `[*c]Name` and `[*c]const Name` naming one becomes `?*Name`
/// or `?*const Name`, matched on identifier boundaries so `ImGuiContextHook` is not mistaken for
/// `ImGuiContext`.
pub fn fixup(allocator: std.mem.Allocator, source: []const u8) ![]u8 {
    var opaque_names: std.StringHashMapUnmanaged(void) = .empty;
    defer opaque_names.deinit(allocator);

    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        const name, const value = declaration(line) orelse continue;
        if (std.mem.startsWith(u8, value, "opaque")) try opaque_names.put(allocator, name, {});
    }
    // Aliases, repeated until nothing new is found: an alias may be declared before what it names.
    var grew = true;
    while (grew) {
        grew = false;
        lines = std.mem.splitScalar(u8, source, '\n');
        while (lines.next()) |line| {
            const name, const value = declaration(line) orelse continue;
            const target = std.mem.trimEnd(u8, std.mem.sliceTo(value, ';'), " ");
            if (opaque_names.contains(target) and !opaque_names.contains(name)) {
                try opaque_names.put(allocator, name, {});
                grew = true;
            }
        }
    }

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var index: usize = 0;
    while (index < source.len) {
        const prefix = "[*c]";
        if (std.mem.startsWith(u8, source[index..], prefix)) {
            var cursor = index + prefix.len;
            const is_const = std.mem.startsWith(u8, source[cursor..], "const ");
            if (is_const) cursor += "const ".len;
            const end = identifierEnd(source, cursor);
            if (end > cursor and opaque_names.contains(source[cursor..end])) {
                try out.appendSlice(allocator, if (is_const) "?*const " else "?*");
                try out.appendSlice(allocator, source[cursor..end]);
                index = end;
                continue;
            }
        }
        try out.append(allocator, source[index]);
        index += 1;
    }
    return out.toOwnedSlice(allocator);
}

/// `name` and the text after `=` for a `pub const name = value` line.
fn declaration(line: []const u8) ?struct { []const u8, []const u8 } {
    const head = "pub const ";
    if (!std.mem.startsWith(u8, line, head)) return null;
    const rest = line[head.len..];
    const equals = std.mem.indexOf(u8, rest, " = ") orelse return null;
    return .{ rest[0..equals], rest[equals + 3 ..] };
}

fn identifierEnd(source: []const u8, start: usize) usize {
    var end = start;
    while (end < source.len and (std.ascii.isAlphanumeric(source[end]) or source[end] == '_')) end += 1;
    return end;
}

test "pointers to opaque types and their aliases become single-item pointers" {
    const input =
        \\pub const struct_Ctx = opaque {};
        \\pub const Ctx = struct_Ctx;
        \\pub const Io = extern struct {
        \\    a: [*c]Ctx = null,
        \\    b: [*c]const struct_Ctx = null,
        \\    hook: [*c]CtxHook = null,
        \\    f: ?*const fn (ctx: [*c]Ctx) callconv(.c) void = null,
        \\};
        \\pub const CtxHook = extern struct { x: c_int };
    ;
    const output = try fixup(std.testing.allocator, input);
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "a: ?*Ctx = null") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "b: ?*const struct_Ctx = null") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "(ctx: ?*Ctx)") != null);
    // A longer identifier that merely starts with an opaque name is left alone.
    try std.testing.expect(std.mem.indexOf(u8, output, "hook: [*c]CtxHook = null") != null);
}
