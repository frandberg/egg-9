const std = @import("std");

const asserts = @import("asserts.zig");
const distinct_int = @import("distinct_int.zig");
const array_map = @import("array_map.zig");
const union_map = @import("union_map.zig");
const uuid = @import("uuid.zig");

pub const DistinctInt = distinct_int.DistinctInt;

/// A tagged v4 uuid newtype. Lives here rather than in `asset` because identity is not an asset
/// concept — serialized entities need the same generic, and reaching it through `asset` would be
/// backwards layering.
pub const Uuid = uuid.Uuid;

pub const ArrayMap = array_map.ArrayMap;

pub const UnionMap = union_map.UnionMap;
pub const ArrayUnionMap = union_map.ArrayUnionMap;

pub const assert = asserts.assert;

pub fn bytesFromKB(kilobytes: usize) usize {
    return kilobytes * 1024;
}
pub fn bytesFromMB(megabytes: usize) usize {
    return megabytes * 1024 * 1024;
}

pub fn bytesFromGB(gigabytes: usize) usize {
    return gigabytes * 1024 * 1024 * 1024;
}

test {
    _ = @import("uuid.zig");
}
