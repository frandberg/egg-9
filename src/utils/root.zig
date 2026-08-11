const std = @import("std");

const asserts = @import("asserts.zig");
const distinct_int = @import("distinct_int.zig");
const uuid = @import("uuid.zig");
const array_map = @import("array_map.zig");
const union_map = @import("union_map.zig");
const generational_store = @import("generational_store.zig");

pub const DistinctInt = distinct_int.DistinctInt;
pub const Uuid = uuid.Uuid;

pub const ArrayMap = array_map.ArrayMap;

pub const UnionMap = union_map.UnionMap;
pub const ArrayUnionMap = union_map.ArrayUnionMap;

pub const GenerationalStore = generational_store.GenerationalStore;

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
