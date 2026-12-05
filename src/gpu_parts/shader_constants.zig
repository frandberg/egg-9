//! The rules shader constants keep, the same on every backend: what a pipeline layout may declare
//! (`PipelineLayout.Desc.shader_constants`) and which stages a push reaches
//! (`CommandBuffer.setShaderConstants`).

const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;

/// What `checkRanges` refuses: a range of no bytes, or one no stage reads.
pub const CheckError = error{ ShaderConstantsRangeEmpty, ShaderConstantsVisibilityEmpty };

/// What `findStages` refuses: a push overlapping no range, or one a stage it reaches does not cover.
pub const FindError = error{ ShaderConstantsRangeNotFound, ShaderConstantsNotCovered };

/// Whether a layout may declare `ranges`.
pub fn checkRanges(ranges: []const Gpu.ShaderConstants.Range) CheckError!void {
    for (ranges) |range| {
        if (range.size == 0) return error.ShaderConstantsRangeEmpty;
        if (!range.visibility.vertex and !range.visibility.fragment and !range.visibility.compute) return error.ShaderConstantsVisibilityEmpty;
    }
}

/// The stages a push of `size` bytes at `offset` reaches: every stage of every range it overlaps — and
/// each of those stages' ranges must cover the whole push (`CommandBuffer.setShaderConstants`).
pub fn findStages(ranges: []const Gpu.ShaderConstants.Range, offset: u32, size: u32) FindError!Gpu.ShaderConstants.Visibility {
    const start: u64 = offset;
    const end: u64 = start + size;
    var visibility: Gpu.ShaderConstants.Visibility = .{};
    for (ranges) |range| {
        const range_end = @as(u64, range.offset) + range.size;
        if (range.offset >= end or range_end <= start) continue;
        visibility.vertex = visibility.vertex or range.visibility.vertex;
        visibility.fragment = visibility.fragment or range.visibility.fragment;
        visibility.compute = visibility.compute or range.visibility.compute;
    }
    if (!visibility.vertex and !visibility.fragment and !visibility.compute) return error.ShaderConstantsRangeNotFound;

    inline for (comptime std.meta.fieldNames(Gpu.ShaderConstants.Visibility)) |stage| {
        if (@field(visibility, stage) and !isCovered(ranges, @field(std.meta.FieldEnum(Gpu.ShaderConstants.Visibility), stage), start, end)) return error.ShaderConstantsNotCovered;
    }
    return visibility;
}

/// Whether the ranges visible to `stage` cover every byte of `[start, end)` between them.
fn isCovered(ranges: []const Gpu.ShaderConstants.Range, comptime stage: std.meta.FieldEnum(Gpu.ShaderConstants.Visibility), start: u64, end: u64) bool {
    var covered_to = start;
    while (covered_to < end) {
        var reach = covered_to;
        for (ranges) |range| {
            if (!@field(range.visibility, @tagName(stage))) continue;
            const range_end = @as(u64, range.offset) + range.size;
            if (range.offset <= covered_to and range_end > reach) reach = range_end;
        }
        if (reach == covered_to) return false;
        covered_to = reach;
    }
    return true;
}

test "a push names every stage it overlaps, and each of those stages must cover all of it" {
    const vertex: Gpu.ShaderConstants.Visibility = .{ .vertex = true };
    const fragment: Gpu.ShaderConstants.Visibility = .{ .fragment = true };
    const both: Gpu.ShaderConstants.Visibility = .{ .vertex = true, .fragment = true };

    // Inside one range: its stages.
    const one = [_]Gpu.ShaderConstants.Range{.{ .offset = 0, .size = 16, .visibility = vertex }};
    try std.testing.expectEqual(Gpu.ShaderConstants.Visibility{ .vertex = true }, try findStages(&one, 4, 8));

    // Inside one range that another overlaps: both stages, when the other covers the push too.
    const nested = [_]Gpu.ShaderConstants.Range{
        .{ .offset = 0, .size = 32, .visibility = vertex },
        .{ .offset = 8, .size = 8, .visibility = fragment },
    };
    try std.testing.expectEqual(Gpu.ShaderConstants.Visibility{ .vertex = true, .fragment = true }, try findStages(&nested, 8, 8));
    // ...and refused when it does not: the fragment range covers only part of this push.
    try std.testing.expectError(error.ShaderConstantsNotCovered, findStages(&nested, 4, 8));

    // Across two ranges of the same stages: covered between them.
    const adjacent = [_]Gpu.ShaderConstants.Range{
        .{ .offset = 0, .size = 8, .visibility = both },
        .{ .offset = 8, .size = 8, .visibility = both },
    };
    try std.testing.expectEqual(Gpu.ShaderConstants.Visibility{ .vertex = true, .fragment = true }, try findStages(&adjacent, 4, 8));

    // Past the last range, and outside every one.
    try std.testing.expectError(error.ShaderConstantsNotCovered, findStages(&one, 8, 16));
    try std.testing.expectError(error.ShaderConstantsRangeNotFound, findStages(&one, 16, 4));
}
