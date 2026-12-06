//! A collision mesh baked from a model file: the triangles a static body collides as, in one binary
//! buffer beside this file — their corners, which of their edges are real edges, and a tree of boxes
//! over them. What `asset_baker collision-mesh` writes and the loader reads — the one definition both go
//! through, as `MeshLayout.zig` is for a mesh drawn.
//!
//! **In egg-9's space**, as a drawn mesh is (`MeshLayout`): left-handed, +x right, +y up, +z forward, in
//! meters, the model's nodes' placements already applied. A triangle's outward normal is
//! `cross(c - a, b - a)`, written component-wise: its corners go round counterclockwise seen from outside.
//!
//! **Welded**: a corner is one position however many triangles share it, so two triangles meeting along
//! an edge share its two indices.
//!
//! **Each edge is active or not.** Edge `i` of a triangle runs from its corner `i` to corner `(i + 1) % 3`,
//! and bit `1 << i` of the triangle's edge byte is set when the edge is a real edge: its two triangles
//! fold away from each other — convex — by more than a little, or the edge bounds one triangle alone. A
//! contact on an edge that is not — between two triangles of one flat floor, or in a concave fold — is
//! read as the triangle's face, so nothing slides across a floor's diagonal as if over a ridge.
//!
//! **The tree** is the triangles' boxes nested, every node's box holding everything under it, in
//! depth-first order: node 0 is the root; an inner node's first child is the node after it and its
//! second the node `first` names; a leaf is the `count` triangles from `first`. The triangles are in the
//! order the leaves are met, so each leaf's are a run and every triangle is in exactly one.

const std = @import("std");
const envelope = @import("envelope.zig");
const pages = @import("pages.zig");

pub const format_name = "egg9.collision_mesh";
pub const format_version = 1;

/// The deepest a tree may be, its root counted: what a search through it keeps on a stack of its own.
pub const max_depth = 64;

const CollisionMeshLayout = @This();

/// The binary file, relative to the directory holding this file: `vertex_count` corners, each three
/// `f32`s; `triangle_count` triangles, each three `u32` indices; `node_count` nodes (`Node`); and one
/// edge byte per triangle — every number little-endian.
buffer: []const u8,
vertex_count: u32,
triangle_count: u32,
node_count: u32,
/// The box around every corner: the root's.
bounds: Bounds,

pub const Bounds = struct {
    min: [3]f32,
    max: [3]f32,
};

/// A node of the tree, as the buffer holds it.
pub const Node = extern struct {
    min: [3]f32,
    max: [3]f32,
    /// A leaf's first triangle, or an inner node's second child.
    first: u32,
    /// A leaf's triangle count, at least one; 0 for an inner node.
    count: u32,

    pub fn isLeaf(self: Node) bool {
        return self.count > 0;
    }

    comptime {
        std.debug.assert(@sizeOf(Node) == 32);
    }
};

/// The buffer's four parts, read in place: what `split` returns and `writeBuffer` writes.
pub const Parts = struct {
    positions: []const [3]f32,
    triangles: []const [3]u32,
    nodes: []const Node,
    /// A triangle's active edges, a bit each: `1 << i` for the edge from its corner `i`.
    edges: []const u8,
};

/// What `validate` refuses.
pub const ValidateError = error{ CollisionMeshBufferNotBeside, CollisionMeshEmpty, CollisionMeshValuesInvalid };

/// What `parse` fails with: the JSON, a file of another format or version, and `ValidateError`.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ CollisionMeshFileUnrecognized, CollisionMeshVersionUnsupported } || ValidateError;

/// Every string is owned by `allocator` — pass an arena.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!CollisionMeshLayout {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    _ = envelope.checkEnvelope(root, format_name, format_version) catch |err| return switch (err) {
        error.OtherFormat => error.CollisionMeshFileUnrecognized,
        error.VersionUnsupported => error.CollisionMeshVersionUnsupported,
    };
    const layout = try std.json.parseFromValueLeaky(CollisionMeshLayout, allocator, root, .{ .ignore_unknown_fields = true });
    try layout.validate();
    return layout;
}

pub fn validate(self: CollisionMeshLayout) ValidateError!void {
    if (self.buffer.len == 0 or !pages.isBeside(self.buffer)) return error.CollisionMeshBufferNotBeside;
    if (self.triangle_count == 0) return error.CollisionMeshEmpty;
    for (self.bounds.min, self.bounds.max) |low, high| {
        if (!std.math.isFinite(low) or !std.math.isFinite(high) or low > high) return error.CollisionMeshValuesInvalid;
    }
}

/// What `validateBuffer` refuses: a buffer not the size its counts make, an index naming no corner, a
/// corner that is no number or an edge byte with bits past the third, a tree not laid out as this file
/// says — a node out of order, a leaf's triangles not the next run, a triangle in no leaf, deeper than
/// `max_depth` — and a box not holding what is under it.
pub const BufferError = error{
    CollisionMeshBufferSizeMismatch,
    CollisionMeshIndexOutOfRange,
    CollisionMeshValuesInvalid,
    CollisionMeshTreeMalformed,
    CollisionMeshBoundsInvalid,
};

/// The size of the buffer this layout's counts make: what a reader reads one byte past, to tell a longer
/// file from one of the right size.
pub fn bufferSize(self: CollisionMeshLayout) usize {
    const triangles: usize = self.triangle_count;
    return @as(usize, self.vertex_count) * 12 + triangles * 12 + @as(usize, self.node_count) * @sizeOf(Node) + triangles;
}

/// Whether `bytes`, the buffer file, holds what this layout says, every part of it — so a search
/// through the tree stays inside the buffer and meets every triangle once. Reads the bytes as they lie,
/// so they need no alignment.
pub fn validateBuffer(self: CollisionMeshLayout, bytes: []const u8) BufferError!void {
    if (bytes.len != self.bufferSize()) return error.CollisionMeshBufferSizeMismatch;
    const positions = bytes[0 .. @as(usize, self.vertex_count) * 12];
    const triangles = bytes[positions.len..][0 .. @as(usize, self.triangle_count) * 12];
    const nodes = bytes[positions.len + triangles.len ..][0 .. @as(usize, self.node_count) * @sizeOf(Node)];
    const edges = bytes[positions.len + triangles.len + nodes.len ..];
    for (0..positions.len / 4) |at| if (!std.math.isFinite(readFloat(positions, at))) return error.CollisionMeshValuesInvalid;
    for (0..triangles.len / 4) |at| if (readWord(triangles, at) >= self.vertex_count) return error.CollisionMeshIndexOutOfRange;
    for (edges) |edge| if (edge > 0b111) return error.CollisionMeshValuesInvalid;

    // Walked depth first, every node must be the next one and every leaf's triangles the next run. A
    // node waits on the stack with its depth, so no more wait than the tree is deep.
    const Pending = struct { node: u32, parent: u32, depth: u32 };
    var stack: [max_depth + 1]Pending = undefined;
    var waiting: usize = 1;
    stack[0] = .{ .node = 0, .parent = 0, .depth = 1 };
    var next_node: u32 = 0;
    var next_triangle: u32 = 0;
    while (waiting > 0) {
        waiting -= 1;
        const pending = stack[waiting];
        if (pending.node != next_node or pending.node >= self.node_count or pending.depth > max_depth) return error.CollisionMeshTreeMalformed;
        next_node += 1;
        const node = readNode(nodes, pending.node);
        for (node.min, node.max) |low, high| {
            if (!std.math.isFinite(low) or !std.math.isFinite(high) or low > high) return error.CollisionMeshBoundsInvalid;
        }
        const outer = if (pending.node == 0) self.bounds else boundsOf(readNode(nodes, pending.parent));
        if (!holds(outer, boundsOf(node))) return error.CollisionMeshBoundsInvalid;
        if (node.isLeaf()) {
            if (node.first != next_triangle or node.count > self.triangle_count - node.first) return error.CollisionMeshTreeMalformed;
            next_triangle += node.count;
            for (node.first..node.first + node.count) |triangle| for (0..3) |corner| {
                const vertex = readWord(triangles, triangle * 3 + corner);
                const position: [3]f32 = .{ readFloat(positions, vertex * 3), readFloat(positions, vertex * 3 + 1), readFloat(positions, vertex * 3 + 2) };
                if (!holds(boundsOf(node), .{ .min = position, .max = position })) return error.CollisionMeshBoundsInvalid;
            };
        } else {
            // The second child is met once the first's subtree is done, so it is pushed first — and it
            // can only come after the first child. A child past the bound is refused when it is met:
            // until then the stack holds at most one more than the bound.
            if (node.first <= pending.node + 1) return error.CollisionMeshTreeMalformed;
            stack[waiting] = .{ .node = node.first, .parent = pending.node, .depth = pending.depth + 1 };
            stack[waiting + 1] = .{ .node = pending.node + 1, .parent = pending.node, .depth = pending.depth + 1 };
            waiting += 2;
        }
    }
    if (next_node != self.node_count or next_triangle != self.triangle_count) return error.CollisionMeshTreeMalformed;
}

fn readWord(bytes: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, bytes[at * 4 ..][0..4], .little);
}

fn readFloat(bytes: []const u8, at: usize) f32 {
    return @bitCast(readWord(bytes, at));
}

fn readNode(nodes: []const u8, at: u32) Node {
    var node: Node = undefined;
    const words: *[8]u32 = @ptrCast(&node);
    for (words, 0..) |*word, index| word.* = readWord(nodes, @as(usize, at) * 8 + index);
    return node;
}

fn boundsOf(node: Node) Bounds {
    return .{ .min = node.min, .max = node.max };
}

fn holds(outer: Bounds, inner: Bounds) bool {
    for (outer.min, outer.max, inner.min, inner.max) |low, high, inner_low, inner_high| {
        if (inner_low < low or inner_high > high) return false;
    }
    return true;
}

/// The parts of `bytes`, a buffer `validateBuffer` accepted, read in place: the bytes must be aligned
/// for a `u32`, as an allocation for them is.
pub fn split(self: CollisionMeshLayout, bytes: []align(4) const u8) Parts {
    // The parts are read as they lie, so the file's little-endian numbers must be this machine's.
    comptime std.debug.assert(@as(u32, @bitCast([4]u8{ 1, 0, 0, 0 })) == 1);
    std.debug.assert(bytes.len == self.bufferSize());
    const positions_len = @as(usize, self.vertex_count) * 12;
    const triangles_len = @as(usize, self.triangle_count) * 12;
    const nodes_len = @as(usize, self.node_count) * @sizeOf(Node);
    return .{
        .positions = @as([*]const [3]f32, @ptrCast(bytes.ptr))[0..self.vertex_count],
        .triangles = @as([*]const [3]u32, @ptrCast(@alignCast(bytes[positions_len..].ptr)))[0..self.triangle_count],
        .nodes = @as([*]const Node, @ptrCast(@alignCast(bytes[positions_len + triangles_len ..].ptr)))[0..self.node_count],
        .edges = bytes[positions_len + triangles_len + nodes_len ..],
    };
}

/// The buffer of `parts`, in the order `validateBuffer` reads it, every number little-endian.
pub fn writeBuffer(parts: Parts, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    for (parts.positions) |position| for (position) |value| try writer.writeInt(u32, @bitCast(value), .little);
    for (parts.triangles) |triangle| for (triangle) |index| try writer.writeInt(u32, index, .little);
    for (parts.nodes) |node| {
        for (node.min ++ node.max) |value| try writer.writeInt(u32, @bitCast(value), .little);
        try writer.writeInt(u32, node.first, .little);
        try writer.writeInt(u32, node.count, .little);
    }
    try writer.writeAll(parts.edges);
}

/// The file, envelope first — what the baker writes, and `parse` reads back unchanged.
pub fn write(self: CollisionMeshLayout, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const File = struct {
        format: []const u8 = format_name,
        version: u32 = format_version,
        buffer: []const u8,
        vertex_count: u32,
        triangle_count: u32,
        node_count: u32,
        bounds: Bounds,
    };
    try std.json.Stringify.value(File{
        .buffer = self.buffer,
        .vertex_count = self.vertex_count,
        .triangle_count = self.triangle_count,
        .node_count = self.node_count,
        .bounds = self.bounds,
    }, .{ .whitespace = .indent_1 }, writer);
}

/// A unit quad on y = 0, two triangles meeting along its diagonal, which is not a real edge, under a
/// root with a leaf each.
const test_parts: Parts = .{
    .positions = &.{ .{ 0, 0, 0 }, .{ 0, 0, 1 }, .{ 1, 0, 1 }, .{ 1, 0, 0 } },
    .triangles = &.{ .{ 0, 1, 2 }, .{ 0, 2, 3 } },
    .nodes = &.{
        .{ .min = .{ 0, 0, 0 }, .max = .{ 1, 0, 1 }, .first = 2, .count = 0 },
        .{ .min = .{ 0, 0, 0 }, .max = .{ 1, 0, 1 }, .first = 0, .count = 1 },
        .{ .min = .{ 0, 0, 0 }, .max = .{ 1, 0, 1 }, .first = 1, .count = 1 },
    },
    // The first triangle's edges from corner 0 and 1 bound it alone; from corner 2 is the diagonal.
    .edges = &.{ 0b011, 0b110 },
};

const test_layout: CollisionMeshLayout = .{
    .buffer = "quad.bin",
    .vertex_count = 4,
    .triangle_count = 2,
    .node_count = 3,
    .bounds = .{ .min = .{ 0, 0, 0 }, .max = .{ 1, 0, 1 } },
};

fn writeTestBuffer(allocator: std.mem.Allocator, parts: Parts) ![]align(4) u8 {
    var written: std.Io.Writer.Allocating = .init(allocator);
    defer written.deinit();
    try writeBuffer(parts, &written.writer);
    const bytes = try allocator.alignedAlloc(u8, .@"4", written.written().len);
    @memcpy(bytes, written.written());
    return bytes;
}

test "a collision mesh layout writes and parses back the same" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var written: std.Io.Writer.Allocating = .init(arena.allocator());
    try test_layout.write(&written.writer);
    const parsed = try parse(arena.allocator(), written.written());
    var rewritten: std.Io.Writer.Allocating = .init(arena.allocator());
    try parsed.write(&rewritten.writer);
    try std.testing.expectEqualStrings(written.written(), rewritten.written());
    try std.testing.expectEqual(@as(u32, 3), parsed.node_count);
}

test "a buffer written is accepted and read back in place as it was written" {
    const bytes = try writeTestBuffer(std.testing.allocator, test_parts);
    defer std.testing.allocator.free(bytes);
    try test_layout.validateBuffer(bytes);
    const parts = test_layout.split(bytes);
    try std.testing.expectEqualSlices([3]f32, test_parts.positions, parts.positions);
    try std.testing.expectEqualSlices([3]u32, test_parts.triangles, parts.triangles);
    try std.testing.expectEqualSlices(Node, test_parts.nodes, parts.nodes);
    try std.testing.expectEqualSlices(u8, test_parts.edges, parts.edges);
}

test "a file that is not a collision mesh, or of another version, is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.CollisionMeshFileUnrecognized, parse(arena.allocator(), "{\"format\":\"egg9.mesh\",\"version\":1}"));
    try std.testing.expectError(error.CollisionMeshVersionUnsupported, parse(arena.allocator(), "{\"format\":\"egg9.collision_mesh\",\"version\":2}"));
}

test "each thing a layout must keep is refused by name when it is broken" {
    var layout = test_layout;
    layout.buffer = "../quad.bin";
    try std.testing.expectError(error.CollisionMeshBufferNotBeside, layout.validate());
    layout = test_layout;
    layout.triangle_count = 0;
    try std.testing.expectError(error.CollisionMeshEmpty, layout.validate());
    layout = test_layout;
    layout.bounds.max[1] = std.math.inf(f32);
    try std.testing.expectError(error.CollisionMeshValuesInvalid, layout.validate());
    layout = test_layout;
    layout.bounds.min[0] = 2;
    try std.testing.expectError(error.CollisionMeshValuesInvalid, layout.validate());
}

/// `test_parts` with `edit` made to a copy, checked against `layout`.
fn validateEdited(layout: CollisionMeshLayout, edit: *const fn (*EditableParts) void) BufferError!void {
    var parts: EditableParts = .{};
    edit(&parts);
    const bytes = writeTestBuffer(std.testing.allocator, parts.view()) catch unreachable;
    defer std.testing.allocator.free(bytes);
    return layout.validateBuffer(bytes);
}

const EditableParts = struct {
    positions: [4][3]f32 = test_parts.positions[0..4].*,
    triangles: [2][3]u32 = test_parts.triangles[0..2].*,
    nodes: [3]Node = test_parts.nodes[0..3].*,
    edges: [2]u8 = test_parts.edges[0..2].*,

    fn view(self: *const EditableParts) Parts {
        return .{ .positions = &self.positions, .triangles = &self.triangles, .nodes = &self.nodes, .edges = &self.edges };
    }
};

test "each thing a buffer must keep is refused by name when it is broken" {
    const bytes = try writeTestBuffer(std.testing.allocator, test_parts);
    defer std.testing.allocator.free(bytes);
    try std.testing.expectError(error.CollisionMeshBufferSizeMismatch, test_layout.validateBuffer(bytes[0 .. bytes.len - 1]));
    const E = EditableParts;
    // An index past the four corners.
    try std.testing.expectError(error.CollisionMeshIndexOutOfRange, validateEdited(test_layout, struct {
        fn f(p: *E) void {
            p.triangles[1][2] = 4;
        }
    }.f));
    try std.testing.expectError(error.CollisionMeshValuesInvalid, validateEdited(test_layout, struct {
        fn f(p: *E) void {
            p.positions[2][0] = std.math.nan(f32);
        }
    }.f));
    try std.testing.expectError(error.CollisionMeshValuesInvalid, validateEdited(test_layout, struct {
        fn f(p: *E) void {
            p.edges[0] = 0b1000;
        }
    }.f));
    // The root's second child named as its first: met out of order.
    try std.testing.expectError(error.CollisionMeshTreeMalformed, validateEdited(test_layout, struct {
        fn f(p: *E) void {
            p.nodes[0].first = 1;
        }
    }.f));
    // The leaves' triangles swapped: the first leaf's run is not the next.
    try std.testing.expectError(error.CollisionMeshTreeMalformed, validateEdited(test_layout, struct {
        fn f(p: *E) void {
            p.nodes[1].first = 1;
            p.nodes[2].first = 0;
        }
    }.f));
    // The second triangle in no leaf, the second leaf holding the first again.
    try std.testing.expectError(error.CollisionMeshTreeMalformed, validateEdited(test_layout, struct {
        fn f(p: *E) void {
            p.nodes[1].count = 2;
        }
    }.f));
    // A leaf's box short of its triangle's far corner.
    try std.testing.expectError(error.CollisionMeshBoundsInvalid, validateEdited(test_layout, struct {
        fn f(p: *E) void {
            p.nodes[1].max[2] = 0.5;
        }
    }.f));
    // A child's box past its parent's.
    try std.testing.expectError(error.CollisionMeshBoundsInvalid, validateEdited(test_layout, struct {
        fn f(p: *E) void {
            p.nodes[2].max[1] = 1;
        }
    }.f));
    // A node count past the tree's: a node no walk reaches.
    var layout = test_layout;
    layout.node_count = 4;
    var longer: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer longer.deinit();
    var parts = test_parts;
    parts.nodes = &(test_parts.nodes[0..3].* ++ [_]Node{test_parts.nodes[1]});
    try writeBuffer(parts, &longer.writer);
    try std.testing.expectError(error.CollisionMeshTreeMalformed, layout.validateBuffer(longer.written()));
}

test "a tree deeper than the bound is refused, and one as deep accepted" {
    // A chain: each inner node's first child a leaf of one triangle and its second the next inner
    // node, so `count` triangles make a tree `count` deep.
    inline for (.{ max_depth, max_depth + 1 }) |count| {
        var positions: [count * 3][3]f32 = undefined;
        var triangles: [count][3]u32 = undefined;
        var nodes: [2 * count - 1]Node = undefined;
        const edges: [count]u8 = @splat(0);
        for (0..count) |at| {
            for (0..3) |corner| positions[at * 3 + corner] = .{ @floatFromInt(corner), 0, 0 };
            triangles[at] = .{ @intCast(at * 3), @intCast(at * 3 + 1), @intCast(at * 3 + 2) };
        }
        const box: [2][3]f32 = .{ .{ 0, 0, 0 }, .{ 2, 0, 0 } };
        var node: u32 = 0;
        for (0..count - 1) |at| {
            nodes[node] = .{ .min = box[0], .max = box[1], .first = node + 2, .count = 0 };
            nodes[node + 1] = .{ .min = box[0], .max = box[1], .first = @intCast(at), .count = 1 };
            node += 2;
        }
        nodes[node] = .{ .min = box[0], .max = box[1], .first = count - 1, .count = 1 };
        const layout: CollisionMeshLayout = .{ .buffer = "chain.bin", .vertex_count = count * 3, .triangle_count = count, .node_count = 2 * count - 1, .bounds = .{ .min = box[0], .max = box[1] } };
        const bytes = try writeTestBuffer(std.testing.allocator, .{ .positions = &positions, .triangles = &triangles, .nodes = &nodes, .edges = &edges });
        defer std.testing.allocator.free(bytes);
        if (count <= max_depth) {
            try layout.validateBuffer(bytes);
        } else {
            try std.testing.expectError(error.CollisionMeshTreeMalformed, layout.validateBuffer(bytes));
        }
    }
}

test "any layout edited at random is parsed and checked, or refused by name, never more" {
    try std.testing.fuzz({}, parseEditedLayout, .{ .corpus = &.{""} });
}

fn parseEditedLayout(_: void, smith: *std.testing.Smith) anyerror!void {
    var written: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer written.deinit();
    try test_layout.write(&written.writer);
    const bytes = written.written();
    for (0..smith.valueRangeAtMost(u8, 0, 8)) |_| {
        const at = smith.index(bytes.len);
        const len = @min(smith.valueRangeAtMost(u8, 1, 4), bytes.len - at);
        smith.bytes(bytes[at..][0..len]);
    }
    const edited = bytes[0 .. bytes.len - smith.valueRangeAtMost(u32, 0, @intCast(bytes.len))];
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const layout = parse(arena.allocator(), edited) catch return;
    try std.testing.expect(layout.triangle_count > 0);
    try std.testing.expect(pages.isBeside(layout.buffer));
}

test "any buffer accepted is a tree that meets every triangle once, inside every box above it" {
    try std.testing.fuzz({}, validateEditedBuffer, .{ .corpus = &.{""} });
}

fn validateEditedBuffer(_: void, smith: *std.testing.Smith) anyerror!void {
    var written: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer written.deinit();
    try writeBuffer(test_parts, &written.writer);
    const bytes = try std.testing.allocator.alignedAlloc(u8, .@"4", written.written().len);
    defer std.testing.allocator.free(bytes);
    @memcpy(bytes, written.written());
    for (0..smith.valueRangeAtMost(u8, 0, 6)) |_| {
        const at = smith.index(bytes.len);
        const len = @min(smith.valueRangeAtMost(u8, 1, 4), bytes.len - at);
        smith.bytes(bytes[at..][0..len]);
    }
    test_layout.validateBuffer(bytes) catch return;
    // Checked again by brute force, from the parts read in place: each triangle met once by walking the
    // tree, its corners inside every box on the way down.
    const parts = test_layout.split(bytes);
    var met: [2]u32 = .{ 0, 0 };
    try walk(parts, 0, test_layout.bounds, &met);
    try std.testing.expectEqual([2]u32{ 1, 1 }, met);
}

fn walk(parts: Parts, at: u32, outer: Bounds, met: *[2]u32) !void {
    const node = parts.nodes[at];
    try std.testing.expect(holds(outer, boundsOf(node)));
    if (node.isLeaf()) {
        for (node.first..node.first + node.count) |triangle| {
            met[triangle] += 1;
            for (parts.triangles[triangle]) |corner| {
                const position = parts.positions[corner];
                try std.testing.expect(holds(boundsOf(node), .{ .min = position, .max = position }));
            }
        }
    } else {
        try walk(parts, at + 1, boundsOf(node), met);
        try walk(parts, node.first, boundsOf(node), met);
    }
}
