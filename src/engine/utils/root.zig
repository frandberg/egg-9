const std = @import("std");

const distinct_handle = @import("distinct_handle.zig");
const array_map = @import("array_map.zig");
const union_map = @import("union_map.zig");

pub const DistinctHandle = distinct_handle.DistinctHandle;

pub const ArrayMap = array_map.ArrayMap;

pub const UnionMap = union_map.UnionMap;
pub const ArrayUnionMap = union_map.ArrayUnionMap;

pub fn bytesFromKB(kilobytes: usize) usize {
    return kilobytes * 1024;
}
pub fn bytesFromMB(megabytes: usize) usize {
    return megabytes * 1024 * 1024;
}

pub fn bytesFromGB(gigabytes: usize) usize {
    return gigabytes * 1024 * 1024 * 1024;
}
