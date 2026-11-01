//! Errors across a binary boundary: an interface's call made from one binary into another — a game
//! loaded into the editor as a dynamic library, calling the editor's device, assets and canvases.
//!
//! **An error's value is its binary's own.** Zig numbers the global error set per compilation, so
//! `error.OutOfMemory` returned by the editor's backend is a number that, read in the game's library,
//! names some other error — or none, and `@errorName` reads past its table. So every interface
//! declares one explicit error set (`Gpu.Context.Error`, `Assets.Error`, …): the implementing side
//! narrows what it returns onto it (`narrow`, `implement`), and the calling side's wrapper translates
//! what it receives by name (`receive`) — the host's name for the value, matched against the set's
//! members in the library's own numbering.
//!
//! **Free where there is no boundary.** `host_error_name` is set only by a library's entry, when its
//! host loads it; everywhere else `receive` is the error it was handed, behind one branch on an error
//! path.

const std = @import("std");

const log = std.log.scoped(.core);

/// An error value as a binary numbers it.
pub const Value = @TypeOf(@intFromError(@as(anyerror, error.Unexpected)));

/// The host's `@errorName`, when this binary is a library a host loaded: set once, by the library's
/// entry (`application.library.exportGame`), before anything of the host's is called. `null` in every program
/// that is not a loaded library.
pub var host_error_name: ?*const fn (Value) callconv(.c) [*:0]const u8 = null;

/// This binary's `@errorName`, to hand to a library it loads: what `host_error_name` is set to there.
pub fn errorName(value: Value) callconv(.c) [*:0]const u8 {
    return @errorName(@errorFromInt(value));
}

/// An error an interface's call returned, as this binary numbers it: itself, unless this binary is a
/// library and the call was its host's, when it is the member of `E` the host named — or
/// `error.Unexpected` for a name `E` lacks. What every interface wrapper does with an error.
pub fn receive(comptime E: type, err: E) E {
    const name_of = host_error_name orelse return err;
    return translate(E, name_of, @intFromError(err));
}

/// `value`, as the other binary's `name_of` names it, found by name among `E`'s members.
fn translate(comptime E: type, name_of: *const fn (Value) callconv(.c) [*:0]const u8, value: Value) E {
    comptime requireUnexpected(E);
    const name = std.mem.span(name_of(value));
    inline for (@typeInfo(E).error_set.error_names.?) |member| {
        if (std.mem.eql(u8, name, member)) return @field(E, member);
    }
    log.warn("error.{s} from the host has no place in {s}; received as Unexpected", .{ name, @typeName(E) });
    return error.Unexpected;
}

/// `err` as a member of the interface's set `E`, on the implementing side, where both are this
/// binary's: itself when `E` has it, `error.Unexpected` — logged with its name, which is otherwise
/// lost — when it does not.
pub fn narrow(comptime E: type, err: anyerror) E {
    comptime requireUnexpected(E);
    inline for (@typeInfo(E).error_set.error_names.?) |member| {
        if (err == @field(E, member)) return @field(E, member);
    }
    log.warn("error.{t} has no place in {s}; returned as Unexpected", .{ err, @typeName(E) });
    return error.Unexpected;
}

fn requireUnexpected(comptime E: type) void {
    for (@typeInfo(E).error_set.error_names.?) |member| {
        if (std.mem.eql(u8, member, "Unexpected")) return;
    }
    @compileError("boundary: " ++ @typeName(E) ++ " needs error.Unexpected, for what it does not name");
}

/// A vtable of type `VTab` from `impls`, an anonymous struct naming each entry's function: an entry
/// whose function already returns the entry's type is used as it is, and one returning a wider error
/// set — `anyerror`, inferred — is wrapped to `narrow` onto the entry's. So an implementation keeps
/// its own error sets, and only its table says what crosses.
pub fn implement(comptime VTab: type, comptime impls: anytype) VTab {
    var table: VTab = undefined;
    inline for (@typeInfo(VTab).@"struct".field_names) |name| {
        const Want = @FieldType(VTab, name);
        const have = @field(impls, name);
        @field(table, name) = if (@TypeOf(have) == Want) have else narrowing(Want, have);
    }
    return table;
}

/// `have`, a function returning a wider error set, as `Want`: the same call, its error narrowed. For a
/// table built some other way than `implement` — an overlay forwarding most entries to another
/// implementation — one entry at a time.
pub fn narrowing(comptime Want: type, comptime have: anytype) Want {
    const info = @typeInfo(@typeInfo(Want).pointer.child).@"fn";
    const R = info.return_type.?;
    const E = @typeInfo(R).error_union.error_set;
    const P = info.param_types;
    return switch (P.len) {
        1 => &struct {
            fn call(a: P[0].?) R {
                return have(a) catch |err| return narrow(E, err);
            }
        }.call,
        2 => &struct {
            fn call(a: P[0].?, b: P[1].?) R {
                return have(a, b) catch |err| return narrow(E, err);
            }
        }.call,
        3 => &struct {
            fn call(a: P[0].?, b: P[1].?, c: P[2].?) R {
                return have(a, b, c) catch |err| return narrow(E, err);
            }
        }.call,
        4 => &struct {
            fn call(a: P[0].?, b: P[1].?, c: P[2].?, d: P[3].?) R {
                return have(a, b, c, d) catch |err| return narrow(E, err);
            }
        }.call,
        5 => &struct {
            fn call(a: P[0].?, b: P[1].?, c: P[2].?, d: P[3].?, e: P[4].?) R {
                return have(a, b, c, d, e) catch |err| return narrow(E, err);
            }
        }.call,
        6 => &struct {
            fn call(a: P[0].?, b: P[1].?, c: P[2].?, d: P[3].?, e: P[4].?, f: P[5].?) R {
                return have(a, b, c, d, e, f) catch |err| return narrow(E, err);
            }
        }.call,
        else => @compileError("boundary: an entry of " ++ @typeName(Want) ++ " takes more parameters than `implement` wraps"),
    };
}

const TestSet = error{ Alpha, Beta, Unexpected };

/// Another binary's numbering, unlike this one's: Beta is 1, Alpha 2, and Gamma, which `TestSet` lacks, 3.
fn otherName(value: Value) callconv(.c) [*:0]const u8 {
    return switch (value) {
        1 => "Beta",
        2 => "Alpha",
        3 => "Gamma",
        else => "?",
    };
}

test "an error from another binary is found by the name that binary gives it" {
    // A name with no place in the set is a warning.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try std.testing.expectEqual(error.Beta, translate(TestSet, &otherName, 1));
    try std.testing.expectEqual(error.Alpha, translate(TestSet, &otherName, 2));
    try std.testing.expectEqual(error.Unexpected, translate(TestSet, &otherName, 3));
}

test "with no host, an error received is the error it was" {
    try std.testing.expectEqual(null, host_error_name);
    try std.testing.expectEqual(error.Beta, receive(TestSet, error.Beta));
}

test "an implementation's wider error is narrowed onto the interface's set" {
    const VTab = struct { run: *const fn (*anyopaque, u32) TestSet!u32 };
    const Impl = struct {
        fn run(_: *anyopaque, value: u32) anyerror!u32 {
            return switch (value) {
                0 => error.Alpha,
                1 => error.Gamma,
                else => value,
            };
        }
    };
    const table = comptime implement(VTab, .{ .run = &Impl.run });
    var context: u8 = 0;
    try std.testing.expectEqual(error.Alpha, table.run(&context, 0));
    {
        // An error with no place in the interface's set is a warning.
        const level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = level;
        try std.testing.expectEqual(error.Unexpected, table.run(&context, 1));
    }
    try std.testing.expectEqual(7, try table.run(&context, 7));
}
