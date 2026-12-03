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
    /// `half_height + radius` from its centre each way — what a character stands as.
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

/// A body's shape, in metres, relative to the body's position and turn.
///
/// Plain data, so it serializes in an authored scene by reflection: it is the `collider` of a `body`
/// component (`BodyDesc`).
///
/// **Its own dimensions, never the art's**: nothing about a mesh's drawn size changes it. An entity's
/// authored scale applies (`scaled`), and so does its turn: the collider turns with its body.
pub const Collider = struct {
    shape: Shape,
    /// Where the shape's centre sits relative to the body, in the body's turned frame.
    offset: Vec3f = .{ .x = 0, .y = 0, .z = 0 },
    /// The shape's turn relative to the body: a capsule lying down, a box set at an angle.
    rotation: Quat = .identity,
    /// Mass per cubic metre. Only a dynamic body has a mass; a static or kinematic one is immovable by
    /// its kind. Must be positive for a dynamic body.
    density: f32 = 1,
    /// Coulomb friction coefficient. A pair uses the geometric mean of its two, so ice stays ice
    /// whatever stands on it.
    friction: f32 = 0.6,
    /// Bounciness: 0 stops dead, 1 bounces back at the speed it arrived. A pair uses the larger of its
    /// two.
    restitution: f32 = 0,

    /// The shape's volume in cubic metres — what `density` is per. A mesh has none.
    pub fn volume(self: Collider) f32 {
        return switch (self.shape) {
            .sphere => |sphere| 4.0 / 3.0 * std.math.pi * cube(sphere.radius),
            .capsule => |capsule| std.math.pi * capsule.radius * capsule.radius * (2 * capsule.half_height + 4.0 / 3.0 * capsule.radius),
            .box => |box| box.size.x * box.size.y * box.size.z,
            .mesh => 0,
        };
    }

    /// The shape's moments of inertia about its centre per unit of mass, along its own axes — the
    /// principal ones, since every shape here is symmetric about them. Times the mass, what a dynamic
    /// body turns against about each axis, its centre the body's centre of mass. A mesh has none.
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
                // The cylinder's and the two hemispheres' shares of the mass, each about the centre: a
                // hemisphere's own centre is 3r/8 from its flat face, which is h from the capsule's,
                // and about its own centre across the axis it has 83/320 m r².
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

    /// The farthest the shape reaches from its centre: how far a point of it moves as it turns by one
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

        /// How far the box reaches along `direction`, a unit vector, from its centre.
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
