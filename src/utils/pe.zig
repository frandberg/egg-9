//! What a Windows image (a `.dll` or `.exe`, the PE format) says about its debug information: the
//! `.pdb` file its CodeView record names. A debugger looks for that file by the recorded path first,
//! then by its file name beside the image — so an image copied somewhere with its `.pdb` beside it
//! finds the copy, provided the record names a bare file rather than a path back to the original.

const std = @import("std");

pub const Error = error{
    /// Too short, or not starting with the `MZ` and `PE\0\0` signatures.
    ImageUnrecognized,
    /// A header or the debug record points outside the file.
    ImageTruncated,
};

/// The `.pdb` file an image's CodeView record names, as `stripDebugInfoPath` leaves it.
pub const DebugInfoName = struct {
    /// The file name alone, in the image.
    name: []const u8,
    /// Whether the record held a path and was cut to `name`: the image changed only then.
    rewritten: bool,
};

/// The `.pdb` file name `image`'s CodeView record names, with the record changed in place to name that
/// file alone when it held a path: a bare name, which a debugger finds beside the image. `null` when
/// the image has no CodeView record.
pub fn stripDebugInfoPath(image: []u8) Error!?DebugInfoName {
    const record = try findCodeViewRecord(image) orelse return null;
    // `RSDS`, a 16-byte GUID, a 4-byte age, then the path, zero-terminated within the record.
    if (record.len < 24 or !std.mem.eql(u8, record[0..4], "RSDS")) return null;
    const field = record[24..];
    const path = field[0 .. std.mem.indexOfScalar(u8, field, 0) orelse return Error.ImageTruncated];
    const start = if (std.mem.lastIndexOfAny(u8, path, "\\/")) |separator| separator + 1 else 0;
    if (start == 0) return .{ .name = path, .rewritten = false };
    const name_len = path.len - start;
    // Moved to the field's start and zero-padded: never longer than what it replaces.
    std.mem.copyForwards(u8, field[0..name_len], path[start..]);
    @memset(field[name_len..path.len], 0);
    return .{ .name = field[0..name_len], .rewritten = true };
}

/// The bytes of `image`'s CodeView debug record, or `null` when it has none.
fn findCodeViewRecord(image: []u8) Error!?[]u8 {
    if (image.len < 0x40 or !std.mem.eql(u8, image[0..2], "MZ")) return Error.ImageUnrecognized;
    // Offsets from the file are summed as `u64`: a hostile header's `u32`s would overflow their own
    // width before the bounds checks could refuse them.
    const pe: u64 = read(u32, image, 0x3c) catch return Error.ImageUnrecognized;
    if (pe + 24 > image.len or !std.mem.eql(u8, image[@intCast(pe)..][0..4], "PE\x00\x00")) return Error.ImageUnrecognized;
    const section_count = try read(u16, image, pe + 6);
    const optional_size = try read(u16, image, pe + 20);
    const optional = pe + 24;
    // PE32+ (64-bit) and PE32 put the data directories at different offsets.
    const directories: u64 = switch (try read(u16, image, optional)) {
        0x20b => optional + 112,
        0x10b => optional + 96,
        else => return Error.ImageUnrecognized,
    };
    const debug_directory = 6;
    const debug_rva = try read(u32, image, directories + debug_directory * 8);
    const debug_size = try read(u32, image, directories + debug_directory * 8 + 4);
    if (debug_rva == 0 or debug_size == 0) return null;
    const sections = optional + optional_size;
    const debug_offset = try findFileOffset(image, sections, section_count, debug_rva) orelse return Error.ImageTruncated;

    const entry_size = 28;
    const codeview = 2;
    var entry: u64 = 0;
    while (entry < debug_size / entry_size) : (entry += 1) {
        const at = debug_offset + entry * entry_size;
        if (try read(u32, image, at + 12) != codeview) continue;
        const size = try read(u32, image, at + 16);
        const offset = try read(u32, image, at + 24);
        if (@as(u64, offset) + size > image.len) return Error.ImageTruncated;
        return image[offset..][0..size];
    }
    return null;
}

/// Where in the file the section holding `rva` has it.
fn findFileOffset(image: []const u8, sections: u64, count: u16, rva: u32) Error!?u64 {
    for (0..count) |index| {
        const header = sections + index * 40;
        const virtual_size = try read(u32, image, header + 8);
        const virtual_address = try read(u32, image, header + 12);
        const raw_size = try read(u32, image, header + 16);
        const raw_offset = try read(u32, image, header + 20);
        if (rva >= virtual_address and rva < @as(u64, virtual_address) + @max(virtual_size, raw_size)) {
            return @as(u64, raw_offset) + (rva - virtual_address);
        }
    }
    return null;
}

fn read(comptime T: type, image: []const u8, offset: u64) Error!T {
    if (offset > image.len or image.len - offset < @sizeOf(T)) return Error.ImageTruncated;
    return std.mem.readInt(T, image[@intCast(offset)..][0..@sizeOf(T)], .little);
}

/// A minimal PE32+ image: the headers, one section, a debug directory of one CodeView entry naming
/// `path` in a field of `field_len` bytes. What Zig's own DLLs carry, made by hand so a test can choose
/// the path.
fn testImage(comptime field_len: usize, path: []const u8) [0x400]u8 {
    var image: [0x400]u8 = @splat(0);
    image[0] = 'M';
    image[1] = 'Z';
    const pe = 0x80;
    std.mem.writeInt(u32, image[0x3c..][0..4], pe, .little);
    @memcpy(image[pe..][0..4], "PE\x00\x00");
    std.mem.writeInt(u16, image[pe + 6 ..][0..2], 1, .little); // one section
    const optional_size = 240;
    std.mem.writeInt(u16, image[pe + 20 ..][0..2], optional_size, .little);
    const optional = pe + 24;
    std.mem.writeInt(u16, image[optional..][0..2], 0x20b, .little);
    // The debug directory: RVA 0x1000, one entry.
    std.mem.writeInt(u32, image[optional + 112 + 6 * 8 ..][0..4], 0x1000, .little);
    std.mem.writeInt(u32, image[optional + 112 + 6 * 8 + 4 ..][0..4], 28, .little);
    // The section: RVA 0x1000 at file offset 0x200.
    const section = optional + optional_size;
    std.mem.writeInt(u32, image[section + 8 ..][0..4], 0x100, .little);
    std.mem.writeInt(u32, image[section + 12 ..][0..4], 0x1000, .little);
    std.mem.writeInt(u32, image[section + 16 ..][0..4], 0x100, .little);
    std.mem.writeInt(u32, image[section + 20 ..][0..4], 0x200, .little);
    // The entry: CodeView, its record at file offset 0x300.
    const entry = 0x200;
    std.mem.writeInt(u32, image[entry + 12 ..][0..4], 2, .little);
    std.mem.writeInt(u32, image[entry + 16 ..][0..4], 24 + field_len, .little);
    std.mem.writeInt(u32, image[entry + 24 ..][0..4], 0x300, .little);
    @memcpy(image[0x300..][0..4], "RSDS");
    @memset(image[0x304..][0..16], 0xab); // the GUID
    std.mem.writeInt(u32, image[0x314..][0..4], 7, .little); // the age
    @memcpy(image[0x318..][0..path.len], path);
    return image;
}

test "a recorded path is cut to its file name, in place, the GUID and age untouched" {
    const path = "C:\\build\\zig-out\\bin\\Game.pdb";
    var image = testImage(64, path);
    // Past the path's terminator the field holds bytes of its own, which the cut must not touch.
    @memset(image[0x318 + path.len + 1 .. 0x318 + 64], 0xcd);
    const before = image;
    const stripped = (try stripDebugInfoPath(&image)).?;
    try std.testing.expectEqualStrings("Game.pdb", stripped.name);
    try std.testing.expect(stripped.rewritten);
    // The record now names the bare file, zero-padded to the old path's end.
    try std.testing.expectEqualStrings("Game.pdb", std.mem.sliceTo(image[0x318..], 0));
    try std.testing.expect(std.mem.allEqual(u8, image[0x318 + 8 .. 0x318 + path.len], 0));
    // Every other byte is as it was: the signature, the GUID, the age, the headers, and the field
    // past the old path.
    try std.testing.expectEqualSlices(u8, before[0..0x318], image[0..0x318]);
    try std.testing.expectEqualSlices(u8, before[0x318 + path.len ..], image[0x318 + path.len ..]);
}

test "a bare file name is left as it is and says so, and either separator counts" {
    var bare = testImage(16, "Game.pdb");
    const before = bare;
    const kept = (try stripDebugInfoPath(&bare)).?;
    try std.testing.expectEqualStrings("Game.pdb", kept.name);
    try std.testing.expect(!kept.rewritten);
    try std.testing.expectEqualSlices(u8, &before, &bare);
    var forward = testImage(32, "/out/bin/Game.pdb");
    try std.testing.expectEqualStrings("Game.pdb", (try stripDebugInfoPath(&forward)).?.name);
}

test "what is not an image is refused, and an image without debug info names nothing" {
    var text: [0x100]u8 = @splat(0x78);
    try std.testing.expectError(Error.ImageUnrecognized, stripDebugInfoPath(&text));
    var image = testImage(16, "Game.pdb");
    @memset(image[0x80 + 24 + 112 + 6 * 8 ..][0..8], 0);
    try std.testing.expectEqual(null, try stripDebugInfoPath(&image));
}

test "any image is refused or has only its record's path cut to the file name, never a crash" {
    // A read past the image, a write outside the record's path, or a cut that leaves a separator or
    // says nothing of what it changed fails here: the image is whatever the build wrote, read on every
    // export. The input is the hand-made image edited, its path the fuzzer's; the corpus's empty
    // input is the image unedited, naming a Windows path.
    try std.testing.fuzz({}, stripEditedImage, .{ .corpus = &.{""} });
}

fn stripEditedImage(_: void, smith: *std.testing.Smith) anyerror!void {
    var path_buffer: [63]u8 = undefined;
    const path = if (smith.value(bool)) path_buffer[0..smith.slice(&path_buffer)] else "C:\\build\\zig-out\\bin\\Game.pdb";
    var image = testImage(64, path);
    for (0..smith.valueRangeAtMost(u8, 0, 8)) |_| {
        const at = smith.index(image.len);
        const len = @min(smith.valueRangeAtMost(u8, 1, 4), image.len - at);
        smith.bytes(image[at..][0..len]);
    }
    const bytes = image[0 .. image.len - smith.valueRangeAtMost(u32, 0, image.len)];
    const before = image;

    const stripped = stripDebugInfoPath(bytes) catch null orelse {
        try std.testing.expectEqualSlices(u8, &before, &image);
        return;
    };
    try std.testing.expect(std.mem.indexOfAny(u8, stripped.name, "\\/") == null);
    // The name is the last part of the path the record held, from its start to its terminator.
    const field = @intFromPtr(stripped.name.ptr) - @intFromPtr(&image);
    const held = std.mem.sliceTo(before[field..bytes.len], 0);
    const last = if (std.mem.lastIndexOfAny(u8, held, "\\/")) |separator| held[separator + 1 ..] else held;
    try std.testing.expectEqualStrings(last, stripped.name);
    // Only that path changed, and only when the result says so.
    try std.testing.expectEqual(stripped.rewritten, !std.mem.eql(u8, &before, &image));
    try std.testing.expectEqualSlices(u8, before[0..field], image[0..field]);
    try std.testing.expectEqualSlices(u8, before[field + held.len ..], image[field + held.len ..]);
}

test "header offsets near 4 GiB are refused or followed, never overflowed" {
    // A PE header offset whose fields lie past the `u32` range: refused, not wrapped to the file's start.
    var far_header = testImage(16, "Game.pdb");
    std.mem.writeInt(u32, far_header[0x3c..][0..4], 0xffff_fff0, .little);
    try std.testing.expectError(Error.ImageUnrecognized, stripDebugInfoPath(&far_header));

    // A section at the top of the address space, whose end is past `u32`: its debug directory still
    // maps to its file offset.
    var high_section = testImage(16, "Game.pdb");
    const optional = 0x80 + 24;
    std.mem.writeInt(u32, high_section[optional + 112 + 6 * 8 ..][0..4], 0xffff_ff80, .little);
    std.mem.writeInt(u32, high_section[optional + 240 + 12 ..][0..4], 0xffff_ff80, .little);
    try std.testing.expectEqualStrings("Game.pdb", (try stripDebugInfoPath(&high_section)).?.name);
}
