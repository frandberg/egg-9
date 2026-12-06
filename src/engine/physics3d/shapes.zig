//! Collider shapes in 3D: the authored description, its mass, and the world-space form the narrow phase
//! works on.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");

const Vec3f = math.Vec3f;
const Quat = math.Quat;
const Vector = math.Vector;

/// What a collider is, in its own frame. The three convex shapes are solid; a mesh is the surface of a
/// baked collision mesh — a level's floors, walls and ramps — and only a static body may have one: a
/// triangle surface has no inside to give it a mass.
pub const Shape = union(enum) {
    sphere: Sphere,
    capsule: Capsule,
    box: Box,
    mesh: Mesh,

    pub const Sphere = struct {
        radius: f32 = 0.5,
    };

    /// Along its own +y: a cylinder `2 · half_height` long between two hemispheres, so it reaches
    /// `half_height + radius` from its center each way — what a character stands as.
    pub const Capsule = struct {
        radius: f32 = 0.5,
        half_height: f32 = 0.5,
    };

    pub const Box = struct {
        size: Vec3f = .{ .x = 1, .y = 1, .z = 1 },
    };

    /// The triangles of a baked collision mesh (`asset.CollisionMeshLayout`), in the collider's frame
    /// as the baker placed them.
    pub const Mesh = struct {
        mesh: asset.CollisionMeshHandle,
    };
};

/// A body's shape, in meters, relative to the body's position and turn.
///
/// Plain data, so it serializes in an authored scene by reflection: it is the `collider` of a `body`
/// component (`BodyDesc`).
///
/// **Its own dimensions, never the art's**: nothing about a mesh's drawn size changes it. An entity's
/// authored scale applies (`scaled`), and so does its turn: the collider turns with its body.
pub const Collider = struct {
    shape: Shape,
    /// Where the shape's center sits relative to the body, in the body's turned frame.
    offset: Vec3f = .{ .x = 0, .y = 0, .z = 0 },
    /// The shape's turn relative to the body: a capsule lying down, a box set at an angle.
    rotation: Quat = .identity,
    /// Mass per cubic meter. Only a dynamic body has a mass; a static or kinematic one is immovable by
    /// its kind. Must be positive for a dynamic body.
    density: f32 = 1,
    /// Coulomb friction coefficient. A pair uses the geometric mean of its two, so ice stays ice
    /// whatever stands on it.
    friction: f32 = 0.6,
    /// Bounciness: 0 stops dead, 1 bounces back at the speed it arrived. A pair uses the larger of its
    /// two.
    restitution: f32 = 0,

    /// The shape's volume in cubic meters — what `density` is per. A mesh has none.
    pub fn volume(self: Collider) f32 {
        return switch (self.shape) {
            .sphere => |sphere| 4.0 / 3.0 * std.math.pi * cube(sphere.radius),
            .capsule => |capsule| std.math.pi * capsule.radius * capsule.radius * (2 * capsule.half_height + 4.0 / 3.0 * capsule.radius),
            .box => |box| box.size.x * box.size.y * box.size.z,
            .mesh => 0,
        };
    }

    /// The shape's moments of inertia about its center per unit of mass, along its own axes — the
    /// principal ones, since every shape here is symmetric about them. Times the mass, what a dynamic
    /// body turns against about each axis, its center the body's center of mass. A mesh has none.
    pub fn inertiaPerMass(self: Collider) Vec3f {
        return switch (self.shape) {
            .sphere => |sphere| blk: {
                const moment = 0.4 * sphere.radius * sphere.radius;
                break :blk .{ .x = moment, .y = moment, .z = moment };
            },
            .box => |box| .{
                .x = (box.size.y * box.size.y + box.size.z * box.size.z) / 12,
                .y = (box.size.x * box.size.x + box.size.z * box.size.z) / 12,
                .z = (box.size.x * box.size.x + box.size.y * box.size.y) / 12,
            },
            .capsule => |capsule| blk: {
                // The cylinder's and the two hemispheres' shares of the mass, each about the center: a
                // hemisphere's own center is 3r/8 from its flat face, which is h from the capsule's,
                // and about its own center across the axis it has 83/320 m r².
                const r = capsule.radius;
                const h = capsule.half_height;
                const cylinder = 2 * h;
                const sphere = 4.0 / 3.0 * r;
                const total = cylinder + sphere;
                const along = (cylinder * r * r / 2 + sphere * 0.4 * r * r) / total;
                const across = (cylinder * (r * r / 4 + h * h / 3) + sphere * (0.4 * r * r + h * h + 0.75 * h * r)) / total;
                break :blk .{ .x = across, .y = along, .z = across };
            },
            .mesh => .{ .x = 0, .y = 0, .z = 0 },
        };
    }

    /// The farthest the shape reaches from its center: how far a point of it moves as it turns by one
    /// radian, at most. A mesh's is its baked bounds' half diagonal, which `Placed` knows.
    pub fn maxExtent(self: Collider) f32 {
        return switch (self.shape) {
            .sphere => |sphere| sphere.radius,
            .capsule => |capsule| capsule.half_height + capsule.radius,
            .box => |box| Vector.length(box.size) / 2,
            .mesh => 0,
        };
    }

    /// Half the shape's smallest width: the longest step a body may take without passing through
    /// something thin. A mesh, which never moves, has none.
    pub fn minExtent(self: Collider) f32 {
        return switch (self.shape) {
            .sphere => |sphere| sphere.radius,
            .capsule => |capsule| capsule.radius,
            .box => |box| @min(box.size.x, box.size.y, box.size.z) / 2,
            .mesh => 0,
        };
    }

    /// This collider on an entity scaled by `scale`, per axis of the body's frame. The offset scales
    /// *with sign*, so a mirrored entity's collider sits on the mirrored side. A shape takes the stretch
    /// along each of its own axes — exact for a collider square to the body, the nearest it can be for
    /// one turned off its axes, which a stretch would shear: a box per axis, a capsule's radius by the
    /// larger across its axis and its length along it, a sphere by its largest. A mesh is placed by
    /// the scale itself, exactly (`Placed.place`), and is returned as it is.
    pub fn scaled(self: Collider, scale: Vec3f) Collider {
        var result = self;
        result.offset = .{ .x = self.offset.x * scale.x, .y = self.offset.y * scale.y, .z = self.offset.z * scale.z };
        var stretch: [3]f32 = undefined;
        inline for (.{ Vec3f{ .x = 1, .y = 0, .z = 0 }, Vec3f{ .x = 0, .y = 1, .z = 0 }, Vec3f{ .x = 0, .y = 0, .z = 1 } }, 0..) |axis, at| {
            const turned = self.rotation.rotate(axis);
            stretch[at] = Vector.length(Vec3f{ .x = turned.x * scale.x, .y = turned.y * scale.y, .z = turned.z * scale.z });
        }
        result.shape = switch (self.shape) {
            .sphere => |sphere| .{ .sphere = .{ .radius = sphere.radius * @max(stretch[0], stretch[1], stretch[2]) } },
            .capsule => |capsule| .{ .capsule = .{ .radius = capsule.radius * @max(stretch[0], stretch[2]), .half_height = capsule.half_height * stretch[1] } },
            .box => |box| .{ .box = .{ .size = .{ .x = box.size.x * stretch[0], .y = box.size.y * stretch[1], .z = box.size.z * stretch[2] } } },
            .mesh => self.shape,
        };
        return result;
    }
};

fn cube(value: f32) f32 {
    return value * value * value;
}

/// A collider in world space, what the narrow phase and the queries work on: each convex shape by its
/// core and its radius — a point, a segment or a box — and a mesh by its triangles and the placement
/// that carries them into the world. Resolved once per body per step, so the turns are paid once.
pub const Placed = union(enum) {
    sphere: Sphere,
    capsule: Capsule,
    box: Box,
    mesh: Mesh,

    pub const Sphere = struct {
        center: Vec3f,
        radius: f32,
    };

    /// The segment from `a` to `b`, and everything within `radius` of it.
    pub const Capsule = struct {
        a: Vec3f,
        b: Vec3f,
        radius: f32,
    };

    pub const Box = struct {
        center: Vec3f,
        /// Its own +x, +y and +z in the world, unit length.
        axes: [3]Vec3f,
        half_extents: Vec3f,

        /// How far the box reaches along `direction`, a unit vector, from its center.
        pub fn reachAlong(self: Box, direction: Vec3f) f32 {
            return @abs(Vector.dot(self.axes[0], direction)) * self.half_extents.x +
                @abs(Vector.dot(self.axes[1], direction)) * self.half_extents.y +
                @abs(Vector.dot(self.axes[2], direction)) * self.half_extents.z;
        }

        /// The point of the box farthest along `direction`: a corner, or on a face or an edge square to
        /// `direction` its lowest-numbered corner.
        pub fn support(self: Box, direction: Vec3f) Vec3f {
            var point = self.center;
            inline for (0..3) |axis| {
                const half = switch (axis) {
                    0 => self.half_extents.x,
                    1 => self.half_extents.y,
                    else => self.half_extents.z,
                };
                const side: f32 = if (Vector.dot(self.axes[axis], direction) < 0) -half else half;
                point = Vector.add(point, Vector.mulScalar(self.axes[axis], side));
            }
            return point;
        }

        /// The edge along the box's own axis `axis` farthest along `direction`, from its end at the
        /// axis's negative to the one at its positive.
        pub fn supportEdge(self: Box, axis: usize, direction: Vec3f) [2]Vec3f {
            const halves = [3]f32{ self.half_extents.x, self.half_extents.y, self.half_extents.z };
            var middle = self.center;
            for (0..3) |other| {
                if (other == axis) continue;
                const side: f32 = if (Vector.dot(self.axes[other], direction) < 0) -halves[other] else halves[other];
                middle = Vector.add(middle, Vector.mulScalar(self.axes[other], side));
            }
            const reach = Vector.mulScalar(self.axes[axis], halves[axis]);
            return .{ Vector.sub(middle, reach), Vector.add(middle, reach) };
        }

        /// The eight corners, by their bits: bit 0 along +x, bit 1 along +y, bit 2 along +z.
        pub fn corners(self: Box) [8]Vec3f {
            var all: [8]Vec3f = undefined;
            for (&all, 0..) |*corner, bits| {
                var point = self.center;
                inline for (0..3) |axis| {
                    const half = switch (axis) {
                        0 => self.half_extents.x,
                        1 => self.half_extents.y,
                        else => self.half_extents.z,
                    };
                    const side: f32 = if (bits & (1 << axis) != 0) half else -half;
                    point = Vector.add(point, Vector.mulScalar(self.axes[axis], side));
                }
                corner.* = point;
            }
            return all;
        }
    };

    /// A collision mesh and where it is: its triangles carried by `placement` from the mesh's frame —
    /// exactly, under any turn, stretch or mirror, as an affine map carries a triangle.
    pub const Mesh = struct {
        mesh: core.Assets.CollisionMesh,
        /// The mesh's frame into the world, affine.
        placement: math.Mat4f,
        /// The world into the mesh's frame: what carries a query to the tree.
        inverse: math.Mat4f,
        /// Whether `placement` mirrors, which turns each triangle's outside in.
        mirrored: bool,
    };

    /// `collider` on a body at `position`, turned by `rotation`, its collider already `scaled` by the
    /// body's scale. A mesh shape needs its `mesh` and that `scale`, which places it exactly.
    pub fn place(collider: Collider, position: Vec3f, rotation: Quat, mesh: ?MeshSource) Placed {
        const turn = rotation.mul(collider.rotation);
        const center = Vector.add(position, rotation.rotate(collider.offset));
        return switch (collider.shape) {
            .sphere => |sphere| .{ .sphere = .{ .center = center, .radius = sphere.radius } },
            .capsule => |capsule| blk: {
                const reach = Vector.mulScalar(turn.rotate(.{ .x = 0, .y = 1, .z = 0 }), capsule.half_height);
                break :blk .{ .capsule = .{ .a = Vector.sub(center, reach), .b = Vector.add(center, reach), .radius = capsule.radius } };
            },
            .box => |box| .{ .box = .{
                .center = center,
                .axes = .{ turn.rotate(.{ .x = 1, .y = 0, .z = 0 }), turn.rotate(.{ .x = 0, .y = 1, .z = 0 }), turn.rotate(.{ .x = 0, .y = 0, .z = 1 }) },
                .half_extents = Vector.mulScalar(box.size, 0.5),
            } },
            .mesh => blk: {
                const source = mesh.?;
                // A triangle's corner `v` lies at `position + rotation · (scale · (offset + turn · v))`:
                // the collider's turn, then the body's scale, turn and position — the order an entity's
                // transform composes in — with the offset, which `scaled` carried already, at `center`.
                const body: math.Transform3D = .{ .position = center, .rotation = rotation, .scale = source.scale };
                const local: math.Transform3D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = collider.rotation };
                const placement = math.Matrix.mulMat(body.mat4(), local.mat4());
                const mirrored = source.scale.x * source.scale.y * source.scale.z < 0;
                break :blk .{ .mesh = .{
                    .mesh = source.mesh,
                    .placement = placement,
                    .inverse = math.Matrix.mulMat(local.inverseMat4(), body.inverseMat4()),
                    .mirrored = mirrored,
                } };
            },
        };
    }

    /// A line from its first point to its second.
    pub const Segment = [2]Vec3f;

    /// The most triangles a mesh is outlined by: a mesh of more is outlined by its bounds. A scanned
    /// level's millions of edges, built and drawn every frame, would take the frame and draw a solid mass.
    pub const outline_mesh_triangles = 50_000;

    /// The shape's wire outline appended to `segments`: a sphere's three great circles; a capsule's
    /// rings at its ends, the four lines between them and its caps' arcs; a box's twelve edges; a mesh's
    /// triangles' edges, or for a mesh of more than `outline_mesh_triangles` its bounds' twelve, carried
    /// by its placement. A circle has `sides` segments. What a debug view and an editor draw, so each
    /// traces what the narrow phase tests.
    pub fn outline(self: Placed, allocator: std.mem.Allocator, segments: *std.ArrayList(Segment), sides: u8) std.mem.Allocator.Error!void {
        switch (self) {
            .sphere => |sphere| {
                const axes = [3]Vec3f{ .{ .x = 1, .y = 0, .z = 0 }, .{ .x = 0, .y = 1, .z = 0 }, .{ .x = 0, .y = 0, .z = 1 } };
                for (0..3) |at| try appendArc(allocator, segments, sphere.center, axes[at], axes[(at + 1) % 3], sphere.radius, std.math.tau, sides);
            },
            .capsule => |capsule| {
                const along = Vector.sub(capsule.b, capsule.a);
                const axis = if (Vector.length(along) > 1e-6) Vector.normalize(along) else Vec3f{ .x = 0, .y = 1, .z = 0 };
                const other: Vec3f = if (@abs(axis.x) < 0.9) .{ .x = 1, .y = 0, .z = 0 } else .{ .x = 0, .y = 1, .z = 0 };
                const first = Vector.normalize(Vector.cross3(axis, other));
                const second = Vector.cross3(axis, first);
                try appendArc(allocator, segments, capsule.a, first, second, capsule.radius, std.math.tau, sides);
                try appendArc(allocator, segments, capsule.b, first, second, capsule.radius, std.math.tau, sides);
                for ([4]Vec3f{ first, second, Vector.mulScalar(first, -1), Vector.mulScalar(second, -1) }) |side| {
                    const offset = Vector.mulScalar(side, capsule.radius);
                    try segments.append(allocator, .{ Vector.add(capsule.a, offset), Vector.add(capsule.b, offset) });
                }
                // Each cap: half circles over its end, in the two planes through the axis.
                for ([2]Vec3f{ first, second }) |across| {
                    try appendArc(allocator, segments, capsule.b, across, axis, capsule.radius, std.math.pi, sides / 2);
                    try appendArc(allocator, segments, capsule.a, across, Vector.mulScalar(axis, -1), capsule.radius, std.math.pi, sides / 2);
                }
            },
            .box => |box| {
                const all = box.corners();
                // Corners by their bits: an edge joins two that differ in one bit.
                for (0..8) |from| for (0..3) |bit| {
                    const to = from | (@as(usize, 1) << @intCast(bit));
                    if (to != from) try segments.append(allocator, .{ all[from], all[to] });
                };
            },
            .mesh => |mesh| {
                const parts = mesh.mesh.parts;
                if (parts.triangles.len > outline_mesh_triangles) {
                    const box = mesh.mesh.layout.bounds;
                    var all: [8]Vec3f = undefined;
                    for (&all, 0..) |*corner, bits| corner.* = math.Matrix.mulVecAffine(mesh.placement, Vec3f{
                        .x = if (bits & 1 != 0) box.max[0] else box.min[0],
                        .y = if (bits & 2 != 0) box.max[1] else box.min[1],
                        .z = if (bits & 4 != 0) box.max[2] else box.min[2],
                    });
                    try segments.ensureUnusedCapacity(allocator, 12);
                    for (0..8) |from| for (0..3) |bit| {
                        const to = from | (@as(usize, 1) << @intCast(bit));
                        if (to != from) segments.appendAssumeCapacity(.{ all[from], all[to] });
                    };
                    return;
                }
                try segments.ensureUnusedCapacity(allocator, parts.triangles.len * 3);
                for (parts.triangles) |triangle| {
                    var placed: [3]Vec3f = undefined;
                    for (&placed, triangle) |*corner, at| {
                        const position = parts.positions[at];
                        corner.* = math.Matrix.mulVecAffine(mesh.placement, Vec3f{ .x = position[0], .y = position[1], .z = position[2] });
                    }
                    for (0..3) |edge| segments.appendAssumeCapacity(.{ placed[edge], placed[(edge + 1) % 3] });
                }
            },
        }
    }

    /// The arc round `center` of `radius` in the plane of the unit `first` and `second`, square to each
    /// other, from along `first` through `angle` toward `second`, in `sides` segments.
    fn appendArc(allocator: std.mem.Allocator, segments: *std.ArrayList(Segment), center: Vec3f, first: Vec3f, second: Vec3f, radius: f32, angle: f32, sides: u8) !void {
        const count = @max(sides, 2);
        const pointAt = struct {
            fn at(c: Vec3f, u: Vec3f, v: Vec3f, r: f32, turn: f32) Vec3f {
                return Vector.add(c, Vector.add(Vector.mulScalar(u, r * @cos(turn)), Vector.mulScalar(v, r * @sin(turn))));
            }
        }.at;
        var previous = pointAt(center, first, second, radius, 0);
        for (1..count + 1) |step| {
            const next = pointAt(center, first, second, radius, angle * @as(f32, @floatFromInt(step)) / @as(f32, @floatFromInt(count)));
            try segments.append(allocator, .{ previous, next });
            previous = next;
        }
    }

    /// The box round the placed shape, tight.
    pub fn bounds(self: Placed) math.AABB3f {
        return switch (self) {
            .sphere => |sphere| (math.AABB3f{ .min = sphere.center, .max = sphere.center }).expand(sphere.radius),
            .capsule => |capsule| math.AABB3f.empty.extend(capsule.a).extend(capsule.b).expand(capsule.radius),
            .box => |box| blk: {
                const reach: Vec3f = .{
                    .x = box.reachAlong(.{ .x = 1, .y = 0, .z = 0 }),
                    .y = box.reachAlong(.{ .x = 0, .y = 1, .z = 0 }),
                    .z = box.reachAlong(.{ .x = 0, .y = 0, .z = 1 }),
                };
                break :blk .{ .min = Vector.sub(box.center, reach), .max = Vector.add(box.center, reach) };
            },
            .mesh => |mesh| (math.AABB3f{
                .min = .{ .x = mesh.mesh.layout.bounds.min[0], .y = mesh.mesh.layout.bounds.min[1], .z = mesh.mesh.layout.bounds.min[2] },
                .max = .{ .x = mesh.mesh.layout.bounds.max[0], .y = mesh.mesh.layout.bounds.max[1], .z = mesh.mesh.layout.bounds.max[2] },
            }).placed(mesh.placement),
        };
    }
};

/// What a mesh shape is placed from beside its collider: the loaded triangles and the body's scale.
pub const MeshSource = struct {
    mesh: core.Assets.CollisionMesh,
    scale: Vec3f,
};

const testing = std.testing;

fn expectVec(expected: Vec3f, actual: Vec3f, tolerance: f32) !void {
    try testing.expectApproxEqAbs(expected.x, actual.x, tolerance);
    try testing.expectApproxEqAbs(expected.y, actual.y, tolerance);
    try testing.expectApproxEqAbs(expected.z, actual.z, tolerance);
}

/// `inside`'s volume and its inertia per mass about the origin along each axis, by summing a fine grid
/// of points over `half`-sized box round it: what a closed form must agree with.
fn integrate(comptime inside: fn (Vec3f) bool, half: Vec3f) struct { volume: f32, inertia: Vec3f } {
    const steps = 96;
    var count: f64 = 0;
    var sums: [3]f64 = .{ 0, 0, 0 };
    const cell: Vec3f = .{ .x = 2 * half.x / steps, .y = 2 * half.y / steps, .z = 2 * half.z / steps };
    for (0..steps) |i| for (0..steps) |j| for (0..steps) |k| {
        const point: Vec3f = .{
            .x = -half.x + (@as(f32, @floatFromInt(i)) + 0.5) * cell.x,
            .y = -half.y + (@as(f32, @floatFromInt(j)) + 0.5) * cell.y,
            .z = -half.z + (@as(f32, @floatFromInt(k)) + 0.5) * cell.z,
        };
        if (!inside(point)) continue;
        count += 1;
        sums[0] += point.y * point.y + point.z * point.z;
        sums[1] += point.x * point.x + point.z * point.z;
        sums[2] += point.x * point.x + point.y * point.y;
    };
    return .{
        .volume = @floatCast(count * cell.x * cell.y * cell.z),
        .inertia = .{ .x = @floatCast(sums[0] / count), .y = @floatCast(sums[1] / count), .z = @floatCast(sums[2] / count) },
    };
}

test "a capsule's volume and inertia agree with summing its points" {
    // r = 0.4, h = 0.7: the closed forms against a grid over the capsule, well within the grid's error.
    const collider: Collider = .{ .shape = .{ .capsule = .{ .radius = 0.4, .half_height = 0.7 } } };
    const summed = integrate(struct {
        fn inside(p: Vec3f) bool {
            const along = std.math.clamp(p.y, -0.7, 0.7);
            const dy = p.y - along;
            return p.x * p.x + dy * dy + p.z * p.z <= 0.4 * 0.4;
        }
    }.inside, .{ .x = 0.4, .y = 1.1, .z = 0.4 });
    try testing.expectApproxEqRel(summed.volume, collider.volume(), 2e-3);
    try expectVec(summed.inertia, collider.inertiaPerMass(), 2e-3);
}

test "a box's and a sphere's inertia are their closed forms, a box's against its points too" {
    const box: Collider = .{ .shape = .{ .box = .{ .size = .{ .x = 1, .y = 2, .z = 3 } } } };
    try testing.expectEqual(@as(f32, 6), box.volume());
    // (2² + 3²)/12, (1² + 3²)/12, (1² + 2²)/12.
    try expectVec(.{ .x = 13.0 / 12.0, .y = 10.0 / 12.0, .z = 5.0 / 12.0 }, box.inertiaPerMass(), 1e-6);
    const summed = integrate(struct {
        fn inside(_: Vec3f) bool {
            return true;
        }
    }.inside, .{ .x = 0.5, .y = 1, .z = 1.5 });
    try expectVec(summed.inertia, box.inertiaPerMass(), 2e-3);
    const sphere: Collider = .{ .shape = .{ .sphere = .{ .radius = 2 } } };
    // 2/5 r², and 4/3 π r³.
    try expectVec(.{ .x = 1.6, .y = 1.6, .z = 1.6 }, sphere.inertiaPerMass(), 1e-6);
    try testing.expectApproxEqRel(@as(f32, 32.0 / 3.0 * std.math.pi), sphere.volume(), 1e-6);
}

test "a scale stretches each shape along its own axes, and its offset with sign" {
    // A box turned a quarter about z, so its own x lies along the body's y.
    const turned: Collider = .{
        .shape = .{ .box = .{ .size = .{ .x = 1, .y = 2, .z = 3 } } },
        .offset = .{ .x = 1, .y = 1, .z = 1 },
        .rotation = Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.pi / 2.0),
    };
    const scaled = turned.scaled(.{ .x = 2, .y = -3, .z = 0.5 });
    try expectVec(.{ .x = 2, .y = -3, .z = 0.5 }, scaled.offset, 1e-6);
    // Its x stretched as the body's y (3), its y as the body's x (2), its z by 0.5.
    try expectVec(.{ .x = 3, .y = 4, .z = 1.5 }, scaled.shape.box.size, 1e-5);
    // A capsule square to the body: its radius by the larger across it, its length along it.
    const capsule = (Collider{ .shape = .{ .capsule = .{ .radius = 0.5, .half_height = 1 } } }).scaled(.{ .x = 2, .y = 3, .z = -4 });
    try testing.expectApproxEqAbs(@as(f32, 2), capsule.shape.capsule.radius, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 3), capsule.shape.capsule.half_height, 1e-6);
    const sphere = (Collider{ .shape = .{ .sphere = .{ .radius = 1 } } }).scaled(.{ .x = 1, .y = -5, .z = 2 });
    try testing.expectApproxEqAbs(@as(f32, 5), sphere.shape.sphere.radius, 1e-6);
}

test "a placed shape sits at its offset, turned with its body, and its bounds are tight" {
    const rotation = Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0);
    const position: Vec3f = .{ .x = 10, .y = 0, .z = 0 };
    // A quarter turn about y sends +x to -z: the offset (1, 0, 0) lands at (10, 0, -1).
    const box = Placed.place(.{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 4, .z = 6 } } }, .offset = .{ .x = 1, .y = 0, .z = 0 } }, position, rotation, null);
    try expectVec(.{ .x = 10, .y = 0, .z = -1 }, box.box.center, 1e-5);
    try expectVec(.{ .x = 0, .y = 0, .z = -1 }, box.box.axes[0], 1e-5);
    // Its x half-extent (1) now along z, its z half-extent (3) along x.
    const bounds = box.bounds();
    try expectVec(.{ .x = 7, .y = -2, .z = -2 }, bounds.min, 1e-5);
    try expectVec(.{ .x = 13, .y = 2, .z = 0 }, bounds.max, 1e-5);
    for (box.box.corners()) |corner| try testing.expect(bounds.expand(1e-5).contains(corner));
    // The collider's own turn comes first, then the body's: a quarter about z sends the box's x to +y,
    // which the body's quarter about y leaves where it is. The other way round it would end on -z.
    const both = Placed.place(.{
        .shape = .{ .box = .{} },
        .rotation = Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.pi / 2.0),
    }, position, rotation, null);
    try expectVec(.{ .x = 0, .y = 1, .z = 0 }, both.box.axes[0], 1e-5);

    // A capsule laid along x by its own turn: its ends 1 either side, its bounds a radius round them.
    const lying = Placed.place(.{
        .shape = .{ .capsule = .{ .radius = 0.5, .half_height = 1 } },
        .rotation = Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.pi / 2.0),
    }, .{ .x = 0, .y = 0, .z = 0 }, .identity, null);
    try testing.expectApproxEqAbs(@as(f32, 0), lying.capsule.a.y, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 2), @abs(lying.capsule.a.x - lying.capsule.b.x), 1e-6);
    try expectVec(.{ .x = -1.5, .y = -0.5, .z = -0.5 }, lying.bounds().min, 1e-5);
}

test "a box's support is the corner farthest along a direction" {
    const box = Placed.place(.{ .shape = .{ .box = .{} } }, .{ .x = 0, .y = 0, .z = 0 }, Quat.fromAxisAngle(.{ .x = 1, .y = 2, .z = 3 }, 0.8), null).box;
    var prng: std.Random.DefaultPrng = .init(2);
    const random = prng.random();
    for (0..100) |_| {
        const direction = Vector.normalize(Vec3f{ .x = random.float(f32) - 0.5, .y = random.float(f32) - 0.5, .z = random.float(f32) - 0.5 });
        var best = -std.math.inf(f32);
        for (box.corners()) |corner| best = @max(best, Vector.dot(corner, direction));
        try testing.expectApproxEqAbs(best, Vector.dot(box.support(direction), direction), 1e-5);
        try testing.expectApproxEqAbs(best, box.reachAlong(direction), 1e-5);
    }
}

test "a mesh is placed exactly under a turn, a stretch and a mirror, and carried back by its inverse" {
    const layout: asset.CollisionMeshLayout = .{ .buffer = "slab.bin", .vertex_count = 3, .triangle_count = 1, .node_count = 1, .bounds = .{ .min = .{ 0, 0, 0 }, .max = .{ 1, 0, 1 } } };
    const parts: asset.CollisionMeshLayout.Parts = .{
        .positions = &.{ .{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 0, 0, 1 } },
        .triangles = &.{.{ 0, 2, 1 }},
        .nodes = &.{.{ .min = .{ 0, 0, 0 }, .max = .{ 1, 0, 1 }, .first = 0, .count = 1 }},
        .edges = &.{0b111},
    };
    const collider: Collider = .{
        .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_000000000001) } },
        .offset = .{ .x = 0, .y = 1, .z = 0 },
        .rotation = Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.pi / 2.0),
    };
    const scale: Vec3f = .{ .x = -2, .y = 3, .z = 1 };
    const rotation = Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 0.6);
    const position: Vec3f = .{ .x = 4, .y = 5, .z = 6 };
    const placed = Placed.place(collider.scaled(scale), position, rotation, .{ .mesh = .{ .parts = parts, .layout = &layout }, .scale = scale }).mesh;
    try testing.expect(placed.mirrored);
    for (parts.positions) |corner_bits| {
        const corner: Vec3f = .{ .x = corner_bits[0], .y = corner_bits[1], .z = corner_bits[2] };
        // By hand: the collider's turn, then its offset, then the body's scale, turn and position.
        const local = Vector.add(collider.offset, collider.rotation.rotate(corner));
        const expected = Vector.add(position, rotation.rotate(.{ .x = local.x * scale.x, .y = local.y * scale.y, .z = local.z * scale.z }));
        const world = math.Matrix.mulVecAffine(placed.placement, corner);
        try expectVec(expected, world, 1e-5);
        try expectVec(corner, math.Matrix.mulVecAffine(placed.inverse, world), 1e-5);
        try testing.expect(Placed.bounds(.{ .mesh = placed }).expand(1e-5).contains(world));
    }
}

test "every outline lies on its shape's surface, a box's being its twelve edges, a mesh's its triangles'" {
    const closest = @import("narrow/closest.zig");
    const turn = Quat.fromAxisAngle(.{ .x = 1, .y = 2, .z = 0.5 }, 0.9);
    const colliders = [_]Collider{
        .{ .shape = .{ .sphere = .{ .radius = 0.7 } } },
        .{ .shape = .{ .capsule = .{ .radius = 0.3, .half_height = 0.8 } } },
        .{ .shape = .{ .box = .{ .size = .{ .x = 1, .y = 2, .z = 0.5 } } } },
    };
    for (colliders) |collider| {
        const placed = Placed.place(collider, .{ .x = 3, .y = -1, .z = 2 }, turn, null);
        var segments: std.ArrayList(Placed.Segment) = .empty;
        defer segments.deinit(testing.allocator);
        try placed.outline(testing.allocator, &segments, 24);
        try testing.expect(segments.items.len > 0);
        for (segments.items) |segment| for (segment) |point| {
            const off: f32 = switch (placed) {
                .sphere => |sphere| @abs(Vector.length(Vector.sub(point, sphere.center)) - sphere.radius),
                .capsule => |capsule| @abs(Vector.length(Vector.sub(point, closest.closestOnSegment(point, capsule.a, capsule.b).point)) - capsule.radius),
                // On a box's surface: on it, and at its half extent along some axis.
                .box => |box| blk: {
                    const local = Vector.sub(point, box.center);
                    const halves = [3]f32{ box.half_extents.x, box.half_extents.y, box.half_extents.z };
                    var nearest = std.math.inf(f32);
                    for (0..3) |axis| nearest = @min(nearest, @abs(@abs(Vector.dot(local, box.axes[axis])) - halves[axis]));
                    break :blk nearest + Vector.length(Vector.sub(closest.closestOnBox(point, box), point));
                },
                .mesh => unreachable,
            };
            try testing.expect(off < 1e-4);
        };
        if (placed == .box) {
            try testing.expectEqual(@as(usize, 12), segments.items.len);
            for (segments.items) |segment| {
                const length = Vector.length(Vector.sub(segment[1], segment[0]));
                try testing.expect(@abs(length - 1) < 1e-4 or @abs(length - 2) < 1e-4 or @abs(length - 0.5) < 1e-4);
            }
        }
    }

    // A mesh's: each triangle's three edges, where its placement carries them.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const fixtures = @import("fixtures.zig");
    const positions = [_][3]f32{ .{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 0, 0, 1 } };
    const parts = try fixtures.buildTree(arena.allocator(), try arena.allocator().dupe([3]f32, &positions), try arena.allocator().dupe([3]u32, &.{.{ 0, 1, 2 }}), null);
    const mesh = try fixtures.loaded(arena.allocator(), parts);
    const placed = Placed.place(.{ .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_000000000001) } } }, .{ .x = 5, .y = 0, .z = 0 }, .identity, .{ .mesh = mesh, .scale = .{ .x = 2, .y = 1, .z = 1 } });
    var segments: std.ArrayList(Placed.Segment) = .empty;
    defer segments.deinit(testing.allocator);
    try placed.outline(testing.allocator, &segments, 24);
    try testing.expectEqual(@as(usize, 3), segments.items.len);
    try expectVec(.{ .x = 5, .y = 0, .z = 0 }, segments.items[0][0], 1e-6);
    try expectVec(.{ .x = 7, .y = 0, .z = 0 }, segments.items[0][1], 1e-6);
    try expectVec(.{ .x = 5, .y = 0, .z = 1 }, segments.items[1][1], 1e-6);
}

test "a mesh of more triangles than an outline draws is outlined by its bounds, carried by its placement" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const fixtures = @import("fixtures.zig");
    // A grid of 160 by 160 corners over the square from 0 to 1 at y 0 to 0.5: 2 · 159² triangles.
    const side = 160;
    const positions = try arena.allocator().alloc([3]f32, side * side);
    for (positions, 0..) |*position, at| {
        const x: f32 = @as(f32, @floatFromInt(at % side)) / (side - 1);
        const z: f32 = @as(f32, @floatFromInt(at / side)) / (side - 1);
        position.* = .{ x, 0.5 * x * z, z };
    }
    const triangles = try arena.allocator().alloc([3]u32, 2 * (side - 1) * (side - 1));
    for (0..side - 1) |row| for (0..side - 1) |column| {
        const corner: u32 = @intCast(row * side + column);
        const at = 2 * (row * (side - 1) + column);
        triangles[at] = .{ corner, corner + side, corner + 1 };
        triangles[at + 1] = .{ corner + 1, corner + side, corner + side + 1 };
    };
    try testing.expect(triangles.len > Placed.outline_mesh_triangles);
    const parts = try fixtures.buildTree(arena.allocator(), positions, triangles, null);
    const mesh = try fixtures.loaded(arena.allocator(), parts);
    const placed = Placed.place(.{ .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_000000000001) } } }, .{ .x = 5, .y = 0, .z = 0 }, .identity, .{ .mesh = mesh, .scale = .{ .x = 2, .y = 1, .z = 1 } });
    var segments: std.ArrayList(Placed.Segment) = .empty;
    defer segments.deinit(testing.allocator);
    try placed.outline(testing.allocator, &segments, 24);
    // Its bounds' twelve edges: x from 5 to 7 (twice the unit, from 5), y from 0 to 0.5, z from 0 to 1.
    try testing.expectEqual(@as(usize, 12), segments.items.len);
    for (segments.items) |segment| {
        for (segment) |point| {
            try testing.expect(@abs(point.x - 5) < 1e-5 or @abs(point.x - 7) < 1e-5);
            try testing.expect(@abs(point.y) < 1e-5 or @abs(point.y - 0.5) < 1e-5);
            try testing.expect(@abs(point.z) < 1e-5 or @abs(point.z - 1) < 1e-5);
        }
        const length = Vector.length(Vector.sub(segment[1], segment[0]));
        try testing.expect(@abs(length - 2) < 1e-5 or @abs(length - 0.5) < 1e-5 or @abs(length - 1) < 1e-5);
    }
}
