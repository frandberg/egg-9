const std = @import("std");

/// A version-4 uuid (RFC 4122 variant) as a type of its own per `tag`, so a `Uuid(.texture_asset)`
/// cannot be passed where a `Uuid(.shader_asset)` belongs. Written and read as the canonical
/// 8-4-4-4-12 lowercase hex string, in JSON too.
pub fn Uuid(comptime tag: @EnumLiteral()) type {
    return struct {
        const Self = @This();

        /// Which flavour of id this is; `isUuid` reads it to recognise the type.
        // Also the only use of `tag`, which the compiler would otherwise reject as unused — and `tag`
        // is what makes each flavour a type of its own.
        pub const uuid_tag = tag;

        value: u128,

        /// A fresh random uuid, its version and variant bits set.
        pub fn generate(random: std.Random) Self {
            return .{ .value = markV4(random.int(u128)) };
        }

        /// The uuid of `part` within `base`: the same for the same pair, in that order, on every call
        /// and every machine, and as unlikely to equal another pair's as two random uuids are to
        /// collide — `base` and `part` hashed together (BLAKE3), the version and variant bits set as
        /// `generate`'s. What names each of several things made from one, with nothing stored: an
        /// instance's entity, from the instance and the prefab's entity it is made from. `part` is a
        /// uuid of any flavour.
        pub fn derive(base: Self, part: anytype) Self {
            comptime if (!isUuid(@TypeOf(part))) @compileError("derive takes a uuid, not " ++ @typeName(@TypeOf(part)));
            var input: [32]u8 = undefined;
            std.mem.writeInt(u128, input[0..16], base.value, .little);
            std.mem.writeInt(u128, input[16..32], part.value, .little);
            var digest: [16]u8 = undefined;
            std.crypto.hash.Blake3.hash(&input, &digest, .{});
            return .{ .value = markV4(std.mem.readInt(u128, &digest, .little)) };
        }

        /// The same uuid as another flavour, for one thing with two identities: an entity of a prefab
        /// file is keyed in it as any file's entity is, and named from outside as the prefab's.
        pub fn as(self: Self, comptime Other: type) Other {
            comptime if (!isUuid(Other)) @compileError(@typeName(Other) ++ " is not a uuid");
            return .{ .value = self.value };
        }

        /// `value` as a uuid; asserts it is a version-4 one.
        pub fn fromInt(value: u128) Self {
            std.debug.assert(isV4(value));
            return .{ .value = value };
        }

        pub const ParseError = error{ InvalidUuid, InvalidUuidVersion, InvalidUuidVariant };

        /// The canonical 36-character form, either case. `error.InvalidUuid` for anything else,
        /// `InvalidUuidVersion` for a uuid of another version, `InvalidUuidVariant` for one not of the
        /// RFC 4122 variant.
        pub fn parse(text: []const u8) ParseError!Self {
            if (text.len != 36) return error.InvalidUuid;
            if (text[8] != '-' or text[13] != '-' or text[18] != '-' or text[23] != '-') return error.InvalidUuid;

            var value: u128 = 0;
            var digit_count: u8 = 0;
            for (text, 0..) |char, i| {
                switch (i) {
                    8, 13, 18, 23 => continue,
                    else => {},
                }

                const digit = try hexValue(char);
                value = (value << 4) | digit;
                digit_count += 1;
            }

            if (digit_count != 32) return error.InvalidUuid;

            const version = (value >> 76) & 0xf;
            if (version != 4) return error.InvalidUuidVersion;

            const variant = (value >> 62) & 0x3;
            if (variant != 0x2) return error.InvalidUuidVariant;

            return .{ .value = value };
        }

        pub fn eql(lhs: Self, rhs: Self) bool {
            return lhs.value == rhs.value;
        }

        /// The canonical lowercase form, written into `buffer` and returned.
        pub fn toString(self: Self, buffer: *[36]u8) []const u8 {
            var out_index: usize = 0;
            var digit_index: usize = 0;
            while (digit_index < 32) : (digit_index += 1) {
                if (out_index == 8 or out_index == 13 or out_index == 18 or out_index == 23) {
                    buffer[out_index] = '-';
                    out_index += 1;
                }

                const shift: u7 = @intCast((31 - digit_index) * 4);
                const digit: u8 = @intCast((self.value >> shift) & 0xf);
                buffer[out_index] = hexDigit(digit);
                out_index += 1;
            }
            return buffer[0..];
        }

        pub fn format(self: Self, writer: *std.Io.Writer) std.Io.Writer.Error!void {
            var buffer: [36]u8 = undefined;
            try writer.writeAll(self.toString(&buffer));
        }

        pub fn jsonStringify(self: Self, jws: anytype) std.json.Stringify.Error!void {
            var buffer: [36]u8 = undefined;
            try jws.write(self.toString(&buffer));
        }

        /// `parse`'s own errors aren't members of `std.json.ParseFromValueError`, so a malformed
        /// uuid surfaces as `error.InvalidCharacter` — the closest member, via `ParseIntError`.
        pub fn jsonParse(allocator: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) (@TypeOf(source.*).AllocError || error{ UnexpectedToken, InvalidCharacter })!Self {
            const token = try source.nextAllocMax(allocator, .alloc_if_needed, options.max_value_len.?);
            defer switch (token) {
                .allocated_string => |slice| allocator.free(slice),
                else => {},
            };

            const slice = switch (token) {
                inline .string, .allocated_string => |slice| slice,
                else => return error.UnexpectedToken,
            };
            return Self.parse(slice) catch error.InvalidCharacter;
        }

        pub fn jsonParseFromValue(allocator: std.mem.Allocator, source: std.json.Value, options: std.json.ParseOptions) error{ UnexpectedToken, InvalidCharacter }!Self {
            _ = allocator;
            _ = options;
            return switch (source) {
                .string => |slice| Self.parse(slice) catch error.InvalidCharacter,
                else => error.UnexpectedToken,
            };
        }
    };
}

/// `value` with the version-4 and RFC 4122 variant bits set, the rest kept.
fn markV4(value: u128) u128 {
    var marked = value;
    marked &= ~(@as(u128, 0xf) << 76);
    marked |= @as(u128, 0x4) << 76;
    marked &= ~(@as(u128, 0x3) << 62);
    marked |= @as(u128, 0x2) << 62;
    return marked;
}

fn isV4(value: u128) bool {
    const version = (value >> 76) & 0xf;
    const variant = (value >> 62) & 0x3;
    return version == 4 and variant == 0x2;
}

fn hexValue(char: u8) error{InvalidUuid}!u128 {
    return switch (char) {
        '0'...'9' => char - '0',
        'a'...'f' => char - 'a' + 10,
        'A'...'F' => char - 'A' + 10,
        else => error.InvalidUuid,
    };
}

fn hexDigit(value: u8) u8 {
    return switch (value) {
        0...9 => '0' + value,
        10...15 => 'a' + value - 10,
        else => unreachable,
    };
}

/// Whether `T` is a `Uuid` of some tag, by identity.
pub fn isUuid(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "uuid_tag")) return false;
    return T == Uuid(T.uuid_tag);
}

test "a uuid is recognised by identity, not by shape" {
    try std.testing.expect(comptime isUuid(Uuid(.entity)));
    try std.testing.expect(comptime !isUuid(struct { value: u128 }));
}

test "uuid parses and formats canonical v4 values" {
    const TestId = Uuid(.uuid_test);
    const id = try TestId.parse("8b8f60f7-9a6e-4c7d-9122-9f2d43a3d61c");

    var buffer: [36]u8 = undefined;
    try std.testing.expectEqualStrings("8b8f60f7-9a6e-4c7d-9122-9f2d43a3d61c", id.toString(&buffer));
}

test "parse says what is wrong: not the form, another version, or another variant" {
    const TestId = Uuid(.uuid_test);
    // A digit that is not hex, a hyphen moved, a digit short: none is the canonical form.
    try std.testing.expectError(error.InvalidUuid, TestId.parse("8b8f60f7-9a6e-4c7d-9122-9f2d43a3d61g"));
    try std.testing.expectError(error.InvalidUuid, TestId.parse("8b8f60f79-a6e-4c7d-9122-9f2d43a3d61c"));
    try std.testing.expectError(error.InvalidUuid, TestId.parse("8b8f60f7-9a6e-4c7d-9122-9f2d43a3d61"));
    // The version digit, the 13th, is 1, not 4.
    try std.testing.expectError(error.InvalidUuidVersion, TestId.parse("8b8f60f7-9a6e-1c7d-9122-9f2d43a3d61c"));
    // The variant, the 17th digit's top two bits, is 11 (c), not 10 (8 to b).
    try std.testing.expectError(error.InvalidUuidVariant, TestId.parse("8b8f60f7-9a6e-4c7d-c122-9f2d43a3d61c"));
}

test "uuid round-trips through json as a canonical string" {
    const TestId = Uuid(.uuid_test);
    const text =
        \\"8b8f60f7-9a6e-4c7d-9122-9f2d43a3d61c"
    ;

    const parsed = try std.json.parseFromSlice(TestId, std.testing.allocator, text, .{});
    defer parsed.deinit();

    var buffer: [36]u8 = undefined;
    try std.testing.expectEqualStrings("8b8f60f7-9a6e-4c7d-9122-9f2d43a3d61c", parsed.value.toString(&buffer));

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try std.json.Stringify.value(parsed.value, .{}, &out.writer);
    try std.testing.expectEqualStrings(text, out.written());
}

test "uuid json parse rejects malformed strings and non-strings" {
    const TestId = Uuid(.uuid_test);

    try std.testing.expectError(error.InvalidCharacter, std.json.parseFromSlice(
        TestId,
        std.testing.allocator,
        \\"not-a-uuid"
    ,
        .{},
    ));

    try std.testing.expectError(error.UnexpectedToken, std.json.parseFromSlice(
        TestId,
        std.testing.allocator,
        "42",
        .{},
    ));
}

test "uuid generation sets v4 version and rfc variant bits" {
    const TestId = Uuid(.uuid_test);
    var prng = std.Random.DefaultPrng.init(1234);
    const id = TestId.generate(prng.random());

    try std.testing.expectEqual(@as(u128, 4), (id.value >> 76) & 0xf);
    try std.testing.expectEqual(@as(u128, 2), (id.value >> 62) & 0x3);
}

test "a derived uuid is the same for the same pair, another for another pair or the other order, and a v4 one" {
    const TestId = Uuid(.uuid_test);
    const a = try TestId.parse("8b8f60f7-9a6e-4c7d-9122-9f2d43a3d61c");
    const b = try TestId.parse("1f1096c5-414c-4628-b188-986cee32b05c");
    try std.testing.expect(TestId.derive(a, b).eql(TestId.derive(a, b)));
    try std.testing.expect(!TestId.derive(a, b).eql(TestId.derive(b, a)));
    try std.testing.expect(isV4(TestId.derive(a, b).value));
    // Neither of its inputs, and distinct across a sweep of pairs sharing a base, as an instance's
    // entities do — a sequential `part` included, which a weak mix would fold together.
    var seen: std.AutoHashMapUnmanaged(u128, void) = .empty;
    defer seen.deinit(std.testing.allocator);
    var prng = std.Random.DefaultPrng.init(7);
    for (0..512) |n| {
        const part: TestId = if (n % 2 == 0) .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n)) else .generate(prng.random());
        const derived = TestId.derive(a, part);
        try std.testing.expect(!derived.eql(a) and !derived.eql(part));
        try seen.put(std.testing.allocator, derived.value, {});
    }
    try std.testing.expectEqual(512, seen.count());
}

test "a uuid derived from a part of another flavour is the one the same values derive" {
    // Flavours type a uuid's use, not its value: deriving through one must not change the result, or
    // a uuid derived from a prefab's entity would differ from the one its file's key derives.
    const TestId = Uuid(.uuid_test);
    const OtherId = Uuid(.uuid_test_other);
    const a = try TestId.parse("8b8f60f7-9a6e-4c7d-9122-9f2d43a3d61c");
    const b = try TestId.parse("1f1096c5-414c-4628-b188-986cee32b05c");
    try std.testing.expect(TestId.derive(a, b.as(OtherId)).eql(TestId.derive(a, b)));
    try std.testing.expectEqual(b.value, b.as(OtherId).value);
}
