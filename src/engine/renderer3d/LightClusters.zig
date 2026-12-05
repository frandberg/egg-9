//! The view cut into clusters — `tiles_x` by `tiles_y` tiles of the target, by `slices` slices of depth —
//! each listing the point lights whose reach touches its box, so a fragment shades its own cluster's
//! lights rather than every light (`shading.glsl`). Built on the CPU each frame and read by address; the
//! fragment finds its cluster as `findCell` does.
//!
//! Slices are spaced evenly in the logarithm of depth through a perspective view — a cluster as deep as
//! it is wide on screen, near and far (Doom 2016's) — and evenly in depth through an orthographic one,
//! from the view's near plane to as far as the farthest light reaches. Everything is read off the view
//! and projection matrices, so any kind of camera clusters alike.

const std = @import("std");
const math = @import("math");

const LightClusters = @This();

pub const tiles_x = 16;
pub const tiles_y = 9;
pub const slices = 24;
pub const cell_count = tiles_x * tiles_y * slices;

/// A cluster's run of the light list: `cluster.glsl`'s `uvec2`.
pub const Cell = extern struct {
    offset: u32,
    count: u32,
};

/// A point light's reach in view space: its center, and how far it reaches.
pub const Sphere = struct {
    center: math.Vec3f,
    radius: f32,
};

/// A box in view space.
pub const Box = struct {
    min: @Vector(3, f32),
    max: @Vector(3, f32),

    pub fn touches(self: Box, sphere: Sphere) bool {
        const center: @Vector(3, f32) = .{ sphere.center.x, sphere.center.y, sphere.center.z };
        const nearest = @min(@max(center, self.min), self.max);
        const offset = center - nearest;
        return @reduce(.Add, offset * offset) <= sphere.radius * sphere.radius;
    }
};

/// One frame's grid: the view, its projection onto a target, and the depths it slices.
pub const Grid = struct {
    view: math.Mat4f,
    projection: math.Mat4f,
    size: math.Size2Du,
    /// The depths the first slice starts and the last ends at.
    near: f32,
    far: f32,
    /// Slices evenly spaced in the logarithm of depth: a perspective view's.
    logarithmic: bool,

    /// The grid for `view` and `projection` onto a target of `size`, its slices reaching as far as the
    /// farthest of `spheres` (in view space) does, within the projection's far plane.
    pub fn init(view: math.Mat4f, projection: math.Mat4f, size: math.Size2Du, spheres: []const Sphere) Grid {
        // A view-space depth z lands at clip z = P22·z + P32 over w: the near plane at 0, the far at w.
        const near = -projection[3][2] / projection[2][2];
        const logarithmic = projection[2][3] != 0;
        const camera_far = if (logarithmic) projection[2][2] * near / (projection[2][2] - 1) else near + 1 / projection[2][2];
        var reach = near;
        for (spheres) |sphere| reach = @max(reach, sphere.center.z + sphere.radius);
        return .{
            .view = view,
            .projection = projection,
            .size = size,
            .near = near,
            .far = @max(@min(reach, camera_far), near * 1.0001 + 1e-4),
            .logarithmic = logarithmic,
        };
    }

    /// What the shader computes a fragment's slice with: `floor(x · scale − bias)`, `x` its depth or
    /// the depth's logarithm.
    pub fn sliceScaleBias(self: Grid) [2]f32 {
        if (self.logarithmic) {
            const scale = slices / @log(self.far / self.near);
            return .{ scale, @log(self.near) * scale };
        }
        const scale = slices / (self.far - self.near);
        return .{ scale, self.near * scale };
    }

    /// A tile's side in pixels.
    pub fn tileSize(self: Grid) [2]f32 {
        return .{ @as(f32, @floatFromInt(self.size.width)) / tiles_x, @as(f32, @floatFromInt(self.size.height)) / tiles_y };
    }

    /// The depth slice `slice` starts at; `slices` is where the last ends.
    fn sliceDepth(self: Grid, slice: usize) f32 {
        const t = @as(f32, @floatFromInt(slice)) / slices;
        return if (self.logarithmic) self.near * std.math.pow(f32, self.far / self.near, t) else self.near + (self.far - self.near) * t;
    }

    /// The slice a view-space depth is in, clamped to the grid, as the shader finds it.
    pub fn findSlice(self: Grid, depth: f32) usize {
        const scale, const bias = self.sliceScaleBias();
        const x = if (self.logarithmic) @log(@max(depth, 1e-6)) else depth;
        const slice = @floor(x * scale - bias);
        return @intFromFloat(std.math.clamp(slice, 0, slices - 1));
    }

    /// The view-space point at a target pixel `pixel` and depth `depth`: the projection undone.
    fn unproject(self: Grid, pixel: [2]f32, depth: f32) @Vector(3, f32) {
        const p = self.projection;
        const w = p[2][3] * depth + p[3][3];
        const ndc_x = 2 * pixel[0] / @as(f32, @floatFromInt(self.size.width)) - 1;
        const ndc_y = 2 * pixel[1] / @as(f32, @floatFromInt(self.size.height)) - 1;
        return .{ (ndc_x * w - p[2][0] * depth - p[3][0]) / p[0][0], (ndc_y * w - p[2][1] * depth - p[3][1]) / p[1][1], depth };
    }

    /// A view-space point's target pixel.
    fn project(self: Grid, point: @Vector(3, f32)) [2]f32 {
        const p = self.projection;
        const w = p[2][3] * point[2] + p[3][3];
        const ndc_x = (p[0][0] * point[0] + p[2][0] * point[2] + p[3][0]) / w;
        const ndc_y = (p[1][1] * point[1] + p[2][1] * point[2] + p[3][1]) / w;
        return .{ (ndc_x + 1) / 2 * @as(f32, @floatFromInt(self.size.width)), (ndc_y + 1) / 2 * @as(f32, @floatFromInt(self.size.height)) };
    }

    /// The box around cluster (`tile_x`, `tile_y`, `slice`) in view space: its tile's corners at the depths
    /// its slice starts and ends.
    pub fn cellBox(self: Grid, tile_x: usize, tile_y: usize, slice: usize) Box {
        const tile = self.tileSize();
        const x0 = @as(f32, @floatFromInt(tile_x)) * tile[0];
        const y0 = @as(f32, @floatFromInt(tile_y)) * tile[1];
        var box: Box = .{ .min = @splat(std.math.inf(f32)), .max = @splat(-std.math.inf(f32)) };
        for ([_]f32{ self.sliceDepth(slice), self.sliceDepth(slice + 1) }) |depth| {
            for ([_]f32{ x0, x0 + tile[0] }) |x| for ([_]f32{ y0, y0 + tile[1] }) |y| {
                const corner = self.unproject(.{ x, y }, depth);
                box.min = @min(box.min, corner);
                box.max = @max(box.max, corner);
            };
        }
        return box;
    }

    /// The cluster a view-space point at target pixel `pixel` is in, as the shader finds a fragment's.
    pub fn findCell(self: Grid, pixel: [2]f32, depth: f32) usize {
        const tile = self.tileSize();
        const x: usize = @intFromFloat(std.math.clamp(@floor(pixel[0] / tile[0]), 0, tiles_x - 1));
        const y: usize = @intFromFloat(std.math.clamp(@floor(pixel[1] / tile[1]), 0, tiles_y - 1));
        return cellIndex(x, y, self.findSlice(depth));
    }
};

pub fn cellIndex(tile_x: usize, tile_y: usize, slice: usize) usize {
    return (slice * tiles_y + tile_y) * tiles_x + tile_x;
}

/// A world-space point in view space.
fn toView(view: math.Mat4f, point: math.Vec3f) math.Vec3f {
    const p = view[0] * @as(@Vector(4, f32), @splat(point.x)) + view[1] * @as(@Vector(4, f32), @splat(point.y)) + view[2] * @as(@Vector(4, f32), @splat(point.z)) + view[3];
    return .{ .x = p[0], .y = p[1], .z = p[2] };
}

/// The lights' spheres, given in the world, carried into view space.
pub fn toViewSpheres(view: math.Mat4f, world: []const Sphere, out: []Sphere) void {
    for (out, world) |*to, from| to.* = .{ .center = toView(view, from.center), .radius = from.radius };
}

/// Each of `cells` the run of `indices` listing the lights of `spheres` (in view space) whose reach
/// touches its box, by their index: every cluster a sphere touches, and no other. `indices` is cleared
/// first; `pairs` is scratch, kept for its capacity.
pub fn assign(allocator: std.mem.Allocator, grid: Grid, spheres: []const Sphere, cells: *[cell_count]Cell, indices: *std.ArrayList(u32), pairs: *std.ArrayList([2]u32)) std.mem.Allocator.Error!void {
    pairs.clearRetainingCapacity();
    indices.clearRetainingCapacity();
    @memset(cells, .{ .offset = 0, .count = 0 });
    const tile = grid.tileSize();
    for (spheres, 0..) |sphere, light| {
        const c = sphere.center;
        const nearest = @max(c.z - sphere.radius, grid.near);
        const farthest = @min(c.z + sphere.radius, grid.far);
        if (nearest > farthest) continue;
        // The tiles under the box round the sphere, between the depths it reaches in the grid: a convex
        // box projects inside the hull of its corners' projections, all in front of the eye.
        var low: [2]f32 = .{ std.math.inf(f32), std.math.inf(f32) };
        var high: [2]f32 = .{ -std.math.inf(f32), -std.math.inf(f32) };
        for ([_]f32{ nearest, farthest }) |depth| for ([_]f32{ -1, 1 }) |sx| for ([_]f32{ -1, 1 }) |sy| {
            const pixel = grid.project(.{ c.x + sx * sphere.radius, c.y + sy * sphere.radius, depth });
            for (0..2) |axis| {
                low[axis] = @min(low[axis], pixel[axis]);
                high[axis] = @max(high[axis], pixel[axis]);
            }
        };
        const x0 = tileOf(low[0], tile[0], tiles_x);
        const x1 = tileOf(high[0], tile[0], tiles_x);
        const y0 = tileOf(low[1], tile[1], tiles_y);
        const y1 = tileOf(high[1], tile[1], tiles_y);
        for (grid.findSlice(nearest)..grid.findSlice(farthest) + 1) |slice| {
            for (y0..y1 + 1) |y| for (x0..x1 + 1) |x| {
                if (!grid.cellBox(x, y, slice).touches(sphere)) continue;
                try pairs.append(allocator, .{ @intCast(cellIndex(x, y, slice)), @intCast(light) });
            };
        }
    }
    // Counted, then each cluster's run placed after the ones before it, then filled: a counting sort
    // by cluster, the lights of one in the order given.
    for (pairs.items) |pair| cells[pair[0]].count += 1;
    var offset: u32 = 0;
    for (cells) |*cell| {
        cell.offset = offset;
        offset += cell.count;
        cell.count = 0;
    }
    try indices.resize(allocator, pairs.items.len);
    for (pairs.items) |pair| {
        const cell = &cells[pair[0]];
        indices.items[cell.offset + cell.count] = pair[1];
        cell.count += 1;
    }
}

/// The tile a pixel coordinate is in along one axis, clamped to the grid.
fn tileOf(pixel: f32, tile: f32, count: usize) usize {
    return @intFromFloat(std.math.clamp(@floor(pixel / tile), 0, @as(f32, @floatFromInt(count - 1))));
}

const target = math.Size2Du{ .width = 1280, .height = 720 };

fn perspectiveGrid(spheres: []const Sphere) Grid {
    const view = math.Matrix.identity(4, f32);
    return .init(view, math.makePerspective(std.math.pi / 3.0, 16.0 / 9.0, 0.1, 500), target, spheres);
}

fn orthographicGrid(spheres: []const Sphere) Grid {
    const view = math.Matrix.identity(4, f32);
    return .init(view, math.makeOrthographic(-16, 16, -9, 9, 0, 100), target, spheres);
}

fn randomSpheres(random: std.Random, out: []Sphere) void {
    for (out) |*sphere| sphere.* = .{
        .center = .{ .x = (random.float(f32) - 0.5) * 30, .y = (random.float(f32) - 0.5) * 18, .z = random.float(f32) * 60 - 5 },
        .radius = 0.2 + random.float(f32) * 6,
    };
}

// A light put in a cluster it does not reach costs that light's shading at every fragment there, for
// nothing. (Missing one it reaches is the next test's: a box round a slice of a pyramid pokes out past
// its tile, so a light touching the box may yet reach none of the cluster.)
test "a cluster lists only lights whose reach touches its box" {
    var prng: std.Random.DefaultPrng = .init(7);
    var spheres: [40]Sphere = undefined;
    for ([_]bool{ true, false }) |perspective| for (0..4) |_| {
        randomSpheres(prng.random(), &spheres);
        const grid = if (perspective) perspectiveGrid(&spheres) else orthographicGrid(&spheres);
        var cells: [cell_count]Cell = undefined;
        var indices: std.ArrayList(u32) = .empty;
        defer indices.deinit(std.testing.allocator);
        var pairs: std.ArrayList([2]u32) = .empty;
        defer pairs.deinit(std.testing.allocator);
        try assign(std.testing.allocator, grid, &spheres, &cells, &indices, &pairs);
        try std.testing.expect(indices.items.len > 0);
        for (0..slices) |slice| for (0..tiles_y) |y| for (0..tiles_x) |x| {
            const cell = cells[cellIndex(x, y, slice)];
            const box = grid.cellBox(x, y, slice);
            for (indices.items[cell.offset..][0..cell.count]) |light| try std.testing.expect(box.touches(spheres[light]));
        };
    };
}

// What the fragment sees: the cluster it finds for a point a light reaches must list that light — the
// boxes and the lookup agreeing about where a cluster is.
test "a point a light reaches finds a cluster listing that light" {
    var prng: std.Random.DefaultPrng = .init(11);
    const random = prng.random();
    var spheres: [24]Sphere = undefined;
    for ([_]bool{ true, false }) |perspective| for (0..4) |_| {
        randomSpheres(random, &spheres);
        const grid = if (perspective) perspectiveGrid(&spheres) else orthographicGrid(&spheres);
        var cells: [cell_count]Cell = undefined;
        var indices: std.ArrayList(u32) = .empty;
        defer indices.deinit(std.testing.allocator);
        var pairs: std.ArrayList([2]u32) = .empty;
        defer pairs.deinit(std.testing.allocator);
        try assign(std.testing.allocator, grid, &spheres, &cells, &indices, &pairs);
        for (spheres, 0..) |sphere, light| for (0..512) |_| {
            const direction: @Vector(3, f32) = .{ random.floatNorm(f32), random.floatNorm(f32), random.floatNorm(f32) };
            const length = @sqrt(@reduce(.Add, direction * direction));
            const point = @Vector(3, f32){ sphere.center.x, sphere.center.y, sphere.center.z } + direction * @as(@Vector(3, f32), @splat(sphere.radius * 0.999 * random.float(f32) / length));
            if (point[2] < grid.near or point[2] > grid.far) continue;
            const pixel = grid.project(point);
            const width: f32 = @floatFromInt(target.width);
            const height: f32 = @floatFromInt(target.height);
            if (pixel[0] < 0 or pixel[0] >= width or pixel[1] < 0 or pixel[1] >= height) continue;
            const cell = cells[grid.findCell(pixel, point[2])];
            try std.testing.expect(std.mem.indexOfScalar(u32, indices.items[cell.offset..][0..cell.count], @intCast(light)) != null);
        };
    };
}

test "a light behind the eye or past where the grid reaches is in no cluster, one across the near plane in the first slice" {
    const behind: Sphere = .{ .center = .{ .x = 0, .y = 0, .z = -5 }, .radius = 2 };
    const across: Sphere = .{ .center = .{ .x = 0, .y = 0, .z = 0.5 }, .radius = 1 };
    const spheres = [_]Sphere{ behind, across };
    const grid = perspectiveGrid(&spheres);
    var cells: [cell_count]Cell = undefined;
    var indices: std.ArrayList(u32) = .empty;
    defer indices.deinit(std.testing.allocator);
    var pairs: std.ArrayList([2]u32) = .empty;
    defer pairs.deinit(std.testing.allocator);
    try assign(std.testing.allocator, grid, &spheres, &cells, &indices, &pairs);
    try std.testing.expectEqual(null, std.mem.indexOfScalar(u32, indices.items, 0));
    // The view's center, at the near plane.
    const cell = cells[grid.findCell(.{ 640, 360 }, grid.near)];
    try std.testing.expect(std.mem.indexOfScalar(u32, indices.items[cell.offset..][0..cell.count], 1) != null);
    try std.testing.expectEqual(0, grid.findSlice(grid.near));
}
