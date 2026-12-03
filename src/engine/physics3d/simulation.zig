//! A simulation of bodies in 3D: each a placed collider of a kind, behind a handle, carrying the app's
//! `User`; the broad phase over their fattened boxes, the narrow phase over the pairs, and the questions
//! an app asks of where things are — rays, shape casts, points and boxes. See `src/engine/CLAUDE.md`'s
//! `physics3d/` section.
//!
//! In metres and seconds, y up, turns about each world axis by the right hand's rule as `math.Quat`'s.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const core = @import("core");
const shapes = @import("shapes.zig");
const casts = @import("casts.zig");
const manifold_file = @import("narrow/manifold.zig");
const mesh_contacts = @import("mesh/contacts.zig");
const BroadPhase = @import("broad/BroadPhase.zig");
const BodyDesc = @import("BodyDesc.zig");
const Layers = @import("../physics_parts/Layers.zig");
const query_filter = @import("../physics_parts/query_filter.zig");

const Vec3f = math.Vec3f;
const Vector = math.Vector;
const Manifold = manifold_file.Manifold;

pub const BodyHandle = utils.SlotHandle(.body_3d);
pub const QueryFilter = query_filter.QueryFilter(BodyHandle);

/// Who moves a body.
pub const Kind = enum {
    /// Never moves: the level.
    static,
    /// Moved by the app — its `velocity`, `setTransform`, `moveAndSlide` — never pushed: a character, a
    /// moving platform. Infinitely heavy by its kind.
    kinematic,
    /// Moved by the step: what is pushed, falls and tumbles.
    dynamic,
};

pub fn Simulation(comptime User: type) type {
    return struct {
        const Self = @This();

        /// A body as it is added: a collider in place, and how it moves.
        pub const Body = struct {
            /// Already scaled by its entity's scale (`Collider.scaled`).
            collider: shapes.Collider,
            position: Vec3f,
            rotation: math.Quat = .identity,
            /// The scale a mesh shape is placed by; nothing else reads it.
            scale: Vec3f = .{ .x = 1, .y = 1, .z = 1 },
            /// A mesh shape's triangles, which must stay loaded while the body is.
            mesh: ?core.Assets.CollisionMesh = null,
            kind: Kind = .static,
            layer: Layers = .{ .bits = 1 },
            mask: Layers = .all,
            sensor: bool = false,
            /// Metres per second.
            velocity: Vec3f = .{ .x = 0, .y = 0, .z = 0 },
            /// Radians per second about each world axis.
            angular_velocity: Vec3f = .{ .x = 0, .y = 0, .z = 0 },
            gravity_scale: f32 = 1,
            linear_damping: f32 = 0,
            angular_damping: f32 = 0,
            fixed_rotation: bool = false,
            user: User,

            /// Where the body's collider is now.
            pub fn placed(self: *const Body) shapes.Placed {
                return shapes.Placed.place(self.collider, self.position, self.rotation, if (self.mesh) |mesh| .{ .mesh = mesh, .scale = self.scale } else null);
            }

            fn collidesWith(self: *const Body, other: *const Body) bool {
                return self.mask.overlaps(other.layer) and other.mask.overlaps(self.layer);
            }
        };

        const Entry = struct {
            body: Body,
            proxy: BroadPhase.Proxy,
        };

        const Bodies = utils.SlotMap(.body_3d, Entry);

        pub const Contact = struct {
            a: BodyHandle,
            b: BodyHandle,
            users: [2]User,
            /// From `a` toward `b`.
            normal: Vec3f,
            points: utils.BoundedArray(Manifold.Point, 4),
            /// Cleared between `predictContacts` and the solve by a caller with a rule of its own.
            enabled: bool = true,

            /// Whether the two overlap, rather than only being near: some point of positive depth.
            pub fn isTouching(self: Contact) bool {
                for (self.points.constSlice()) |point| if (point.depth > 0) return true;
                return false;
            }

            /// The other body's user, or `null` when `user` is neither.
            pub fn other(self: Contact, user: User) ?User {
                if (std.meta.eql(self.users[0], user)) return self.users[1];
                if (std.meta.eql(self.users[1], user)) return self.users[0];
                return null;
            }
        };

        /// What `add` refuses: a static body that turns, a mesh on a body that moves or with no
        /// triangles given, and — until the solver — a dynamic body.
        pub const AddError = std.mem.Allocator.Error || error{ TurningStaticBody, MovingMeshBody, CollisionMeshMissing, DynamicBodiesUnsupported };

        allocator: std.mem.Allocator,
        bodies: Bodies,
        broad: BroadPhase = .{},
        gravity: Vec3f = .{ .x = 0, .y = -9.8, .z = 0 },
        /// How near two bodies report a contact before they touch, so a step closes the gap exactly.
        speculative_margin: f32 = 0.02,
        /// How much a body's box is fattened by in the broad phase: moving within it costs nothing.
        fat_margin: f32 = 0.1,
        // Kept for their capacity between steps.
        pairs: std.ArrayList(BroadPhase.Pair) = .empty,
        contacts: std.ArrayList(Contact) = .empty,
        /// Each pair's bodies, by the broad phase's numbering: the slot index.
        handles: std.ArrayList(?BodyHandle) = .empty,

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator, .bodies = .init(allocator) };
        }

        pub fn deinit(self: *Self) void {
            self.bodies.deinit();
            self.broad.deinit(self.allocator);
            self.pairs.deinit(self.allocator);
            self.contacts.deinit(self.allocator);
            self.handles.deinit(self.allocator);
        }

        pub fn add(self: *Self, body: Body) AddError!BodyHandle {
            switch (body.collider.shape) {
                .mesh => {
                    if (body.kind != .static) return error.MovingMeshBody;
                    if (body.mesh == null) return error.CollisionMeshMissing;
                },
                else => {},
            }
            if (body.kind == .static and Vector.length(body.angular_velocity) != 0) return error.TurningStaticBody;
            if (body.kind == .dynamic) return error.DynamicBodiesUnsupported;
            const handle = try self.bodies.create(.{ .body = body, .proxy = undefined });
            errdefer self.bodies.destroy(handle);
            const entry = self.bodies.get(handle).?;
            const box = self.fatBox(&entry.body, 0);
            entry.proxy = try self.broad.add(self.allocator, handle.index, box, if (body.kind == .static) .static else .moving);
            try self.handles.ensureTotalCapacity(self.allocator, handle.index + 1);
            while (self.handles.items.len <= handle.index) self.handles.appendAssumeCapacity(null);
            self.handles.items[handle.index] = handle;
            return handle;
        }

        /// The body an entity's `desc` makes, placed by its entity's world `placement`, its scale applied
        /// once. A mesh shape needs its loaded triangles, `mesh`.
        pub fn addFromDesc(self: *Self, desc: BodyDesc, placement: math.Transform3D, user: User, mesh: ?core.Assets.CollisionMesh) AddError!BodyHandle {
            var body: Body = .{
                .collider = desc.collider.scaled(placement.scale),
                .position = placement.position,
                .rotation = placement.rotation,
                .scale = placement.scale,
                .mesh = mesh,
                .user = user,
            };
            inline for (comptime std.meta.fieldNames(BodyDesc)) |name| {
                if (comptime std.mem.eql(u8, name, "collider")) continue;
                @field(body, name) = @field(desc, name);
            }
            return self.add(body);
        }

        pub fn remove(self: *Self, handle: BodyHandle) void {
            const entry = self.bodies.get(handle) orelse return;
            self.broad.remove(entry.proxy);
            self.handles.items[handle.index] = null;
            self.bodies.destroy(handle);
        }

        pub fn get(self: *Self, handle: BodyHandle) ?*Body {
            const entry = self.bodies.get(handle) orelse return null;
            return &entry.body;
        }

        pub fn count(self: *const Self) u32 {
            return self.bodies.count();
        }

        /// Puts the body at `transform`'s position and turn, never its scale, which was applied when it
        /// was made.
        pub fn setTransform(self: *Self, handle: BodyHandle, transform: math.Transform3D) void {
            const entry = self.bodies.get(handle) orelse return;
            entry.body.position = transform.position;
            entry.body.rotation = transform.rotation;
            self.refreshProxy(entry, 0);
        }

        /// The box the broad phase holds a body by: its own, swept as far as it moves within `horizon`
        /// seconds, and the speculative margin.
        fn fatBox(self: *const Self, body: *const Body, horizon: f32) math.AABB3f {
            const bounds = body.placed().bounds();
            const travel = Vector.mulScalar(body.velocity, horizon);
            const turning = Vector.length(body.angular_velocity) * horizon * body.collider.maxExtent();
            return bounds.merge(.{ .min = Vector.add(bounds.min, travel), .max = Vector.add(bounds.max, travel) }).expand(self.speculative_margin + turning);
        }

        fn refreshProxy(self: *Self, entry: *Entry, horizon: f32) void {
            if (entry.body.kind == .static) return;
            const tight = self.fatBox(&entry.body, horizon);
            self.broad.move(entry.proxy, tight, tight.expand(self.fat_margin));
        }

        /// Every pair of bodies that overlap now, sensors included; touching is not overlapping. Sorted
        /// by the bodies' handles; valid until the next call.
        pub fn findContacts(self: *Self) std.mem.Allocator.Error![]Contact {
            return self.detect(0, 0);
        }

        /// Every pair that overlaps or will come within reach in `dt`: speculative contacts, of negative
        /// depth, beside the touching ones. Sensors report overlaps only. Valid until the next call.
        pub fn predictContacts(self: *Self, dt: f32) std.mem.Allocator.Error![]Contact {
            return self.detect(dt, self.speculative_margin);
        }

        fn detect(self: *Self, dt: f32, margin: f32) std.mem.Allocator.Error![]Contact {
            var entries = self.bodies.iterator();
            while (entries.next()) |entry| self.refreshProxy(entry.value, dt);
            try self.broad.findPairs(self.allocator, &self.pairs);
            self.contacts.clearRetainingCapacity();
            for (self.pairs.items) |pair| {
                const a_handle = self.handles.items[pair.a].?;
                const b_handle = self.handles.items[pair.b].?;
                const a = &self.bodies.get(a_handle).?.body;
                const b = &self.bodies.get(b_handle).?.body;
                if (!a.collidesWith(b)) continue;
                const sensing = a.sensor or b.sensor;
                // How far apart two bodies may be and still be reported: what each moves in the step.
                const reach = if (sensing) 0 else margin + Vector.length(Vector.sub(a.velocity, b.velocity)) * dt;
                try self.collidePair(a_handle, a, b_handle, b, reach);
            }
            return self.contacts.items;
        }

        fn collidePair(self: *Self, a_handle: BodyHandle, a: *const Body, b_handle: BodyHandle, b: *const Body, reach: f32) !void {
            const placed_a = a.placed();
            const placed_b = b.placed();
            const users: [2]User = .{ a.user, b.user };
            switch (placed_a) {
                .mesh => |mesh| for (mesh_contacts.collideMesh(placed_b, mesh, reach).constSlice()) |met| {
                    try self.contacts.append(self.allocator, .{ .a = a_handle, .b = b_handle, .users = users, .normal = Vector.mulScalar(met.normal, -1), .points = met.points });
                },
                else => switch (placed_b) {
                    .mesh => |mesh| for (mesh_contacts.collideMesh(placed_a, mesh, reach).constSlice()) |met| {
                        try self.contacts.append(self.allocator, .{ .a = a_handle, .b = b_handle, .users = users, .normal = met.normal, .points = met.points });
                    },
                    else => if (manifold_file.collide(placed_a, placed_b, reach)) |met| {
                        try self.contacts.append(self.allocator, .{ .a = a_handle, .b = b_handle, .users = users, .normal = met.normal, .points = met.points });
                    },
                },
            }
        }

        /// One step of `dt` seconds: each kinematic body moved and turned by its velocities, and the
        /// contacts that step's motion makes, as `predictContacts` reports them. Valid until the next
        /// call.
        pub fn step(self: *Self, dt: f32) std.mem.Allocator.Error![]Contact {
            const contacts = try self.predictContacts(dt);
            var entries = self.bodies.iterator();
            while (entries.next()) |entry| {
                const body = &entry.value.body;
                if (body.kind != .kinematic) continue;
                body.position = Vector.add(body.position, Vector.mulScalar(body.velocity, dt));
                if (!body.fixed_rotation) body.rotation = body.rotation.integrate(body.angular_velocity, dt);
            }
            return contacts;
        }

        pub const RayHit = struct {
            body: BodyHandle,
            user: User,
            point: Vec3f,
            /// Out of the body's surface, toward where the ray came from.
            normal: Vec3f,
            fraction: f32,
        };

        /// The body the broad phase numbers `index`, and its entry.
        fn bodyAt(self: *const Self, index: u32) struct { BodyHandle, *const Entry } {
            const handle = self.handles.items[index].?;
            return .{ handle, self.bodies.get(handle).? };
        }

        /// Where a ray from `origin` along `translation` first meets a body the filter admits: of two at
        /// one fraction, the lower handle. Through the broad phase's trees, nearer hits cutting the search.
        pub fn castRay(self: *const Self, origin: Vec3f, translation: Vec3f, filter: QueryFilter) ?RayHit {
            const Nearest = struct {
                simulation: *const Self,
                origin: Vec3f,
                translation: Vec3f,
                filter: QueryFilter,
                best: ?RayHit = null,

                fn visit(nearest: *@This(), index: u32, limit: f32) f32 {
                    const handle, const entry = nearest.simulation.bodyAt(index);
                    const body = &entry.body;
                    if (!nearest.filter.admits(handle, body.layer, body.sensor)) return limit;
                    const hit = casts.castPoint(nearest.origin, nearest.translation, body.placed()) orelse return limit;
                    if (hit.fraction > limit) return limit;
                    if (nearest.best == null or hit.fraction < nearest.best.?.fraction or (hit.fraction == nearest.best.?.fraction and handle.index < nearest.best.?.body.index)) {
                        nearest.best = .{ .body = handle, .user = body.user, .point = Vector.add(nearest.origin, Vector.mulScalar(nearest.translation, hit.fraction)), .normal = hit.normal, .fraction = hit.fraction };
                    }
                    return hit.fraction;
                }
            };
            var nearest: Nearest = .{ .simulation = self, .origin = origin, .translation = translation, .filter = filter };
            const ray: math.Ray3f = .{ .origin = origin, .direction = translation };
            self.broad.static.castRay(ray, 1, &nearest, Nearest.visit);
            const limit = if (nearest.best) |best| best.fraction else 1;
            self.broad.moving.castRay(ray, limit, &nearest, Nearest.visit);
            return nearest.best;
        }

        /// Every body whose broad phase box meets `box` and the filter admits, in handle order. Into
        /// `found`, cleared first.
        fn gatherNear(self: *const Self, allocator: std.mem.Allocator, box: math.AABB3f, filter: QueryFilter, found: *std.ArrayList(BodyHandle)) std.mem.Allocator.Error!void {
            found.clearRetainingCapacity();
            const Gather = struct {
                simulation: *const Self,
                allocator: std.mem.Allocator,
                filter: QueryFilter,
                found: *std.ArrayList(BodyHandle),
                failed: bool = false,

                fn visit(gather: *@This(), index: u32) bool {
                    const handle, const entry = gather.simulation.bodyAt(index);
                    if (!gather.filter.admits(handle, entry.body.layer, entry.body.sensor)) return true;
                    gather.found.append(gather.allocator, handle) catch {
                        gather.failed = true;
                        return false;
                    };
                    return true;
                }
            };
            var gather: Gather = .{ .simulation = self, .allocator = allocator, .filter = filter, .found = found };
            self.broad.static.query(box, &gather, Gather.visit);
            if (!gather.failed) self.broad.moving.query(box, &gather, Gather.visit);
            if (gather.failed) return error.OutOfMemory;
            std.mem.sort(BodyHandle, found.items, {}, struct {
                fn lessThan(_: void, a: BodyHandle, b: BodyHandle) bool {
                    return a.index < b.index;
                }
            }.lessThan);
        }

        /// Every body the ray meets, nearest first, a tie in handle order. Into `hits`, cleared first.
        pub fn castRayAll(self: *const Self, allocator: std.mem.Allocator, origin: Vec3f, translation: Vec3f, filter: QueryFilter, hits: *std.ArrayList(RayHit)) std.mem.Allocator.Error!void {
            hits.clearRetainingCapacity();
            var near: std.ArrayList(BodyHandle) = .empty;
            defer near.deinit(allocator);
            try self.gatherNear(allocator, math.AABB3f.empty.extend(origin).extend(Vector.add(origin, translation)), filter, &near);
            for (near.items) |handle| {
                const body = &self.bodies.get(handle).?.body;
                const hit = casts.castPoint(origin, translation, body.placed()) orelse continue;
                try hits.append(allocator, .{ .body = handle, .user = body.user, .point = Vector.add(origin, Vector.mulScalar(translation, hit.fraction)), .normal = hit.normal, .fraction = hit.fraction });
            }
            // Stable, so a tie keeps handle order.
            std.mem.sort(RayHit, hits.items, {}, struct {
                fn lessThan(_: void, a: RayHit, b: RayHit) bool {
                    return a.fraction < b.fraction;
                }
            }.lessThan);
        }

        pub const ShapeHit = struct {
            body: BodyHandle,
            user: User,
            /// Where the shape's position is when it meets the body.
            position: Vec3f,
            normal: Vec3f,
            fraction: f32,
        };

        /// Where `collider` — a sphere, a capsule or a box, unscaled — at `placement`'s position and turn
        /// first meets a body the filter admits, moving by `translation`.
        pub fn castShape(self: *const Self, collider: shapes.Collider, placement: math.Transform3D, translation: Vec3f, filter: QueryFilter) ?ShapeHit {
            const mover = shapes.Placed.place(collider, placement.position, placement.rotation, null);
            return self.castPlaced(mover, placement.position, translation, filter, null);
        }

        /// Where the body `handle` first meets another it collides with — its layer and mask both ways,
        /// never itself — moving by `translation`.
        pub fn castBody(self: *const Self, handle: BodyHandle, translation: Vec3f, filter: QueryFilter) error{StaleBodyHandle}!?ShapeHit {
            const entry = self.bodies.get(handle) orelse return error.StaleBodyHandle;
            var own = filter;
            own.exclude = handle;
            return self.castPlaced(entry.body.placed(), entry.body.position, translation, own, &entry.body);
        }

        fn castPlaced(self: *const Self, mover: shapes.Placed, position: Vec3f, translation: Vec3f, filter: QueryFilter, as_body: ?*const Body) ?ShapeHit {
            const start = mover.bounds();
            const sweep = start.merge(.{ .min = Vector.add(start.min, translation), .max = Vector.add(start.max, translation) });
            const Nearest = struct {
                simulation: *const Self,
                mover: shapes.Placed,
                position: Vec3f,
                translation: Vec3f,
                filter: QueryFilter,
                as_body: ?*const Body,
                best: ?ShapeHit = null,

                fn visit(nearest: *@This(), index: u32) bool {
                    const handle, const entry = nearest.simulation.bodyAt(index);
                    const body = &entry.body;
                    if (!nearest.filter.admits(handle, body.layer, body.sensor)) return true;
                    if (nearest.as_body) |own| if (!own.collidesWith(body)) return true;
                    const hit = casts.cast(nearest.mover, nearest.translation, body.placed()) orelse return true;
                    if (nearest.best == null or hit.fraction < nearest.best.?.fraction or (hit.fraction == nearest.best.?.fraction and handle.index < nearest.best.?.body.index)) {
                        nearest.best = .{ .body = handle, .user = body.user, .position = Vector.add(nearest.position, Vector.mulScalar(nearest.translation, hit.fraction)), .normal = hit.normal, .fraction = hit.fraction };
                    }
                    return true;
                }
            };
            var nearest: Nearest = .{ .simulation = self, .mover = mover, .position = position, .translation = translation, .filter = filter, .as_body = as_body };
            self.broad.static.query(sweep, &nearest, Nearest.visit);
            self.broad.moving.query(sweep, &nearest, Nearest.visit);
            return nearest.best;
        }

        /// Every body the filter admits whose solid holds `point`, in handle order — a mesh, a surface,
        /// holds none. Into `hits`, cleared first.
        pub fn queryPoint(self: *const Self, allocator: std.mem.Allocator, point: Vec3f, filter: QueryFilter, hits: *std.ArrayList(BodyHandle)) std.mem.Allocator.Error!void {
            try self.gatherNear(allocator, .{ .min = point, .max = point }, filter, hits);
            var kept: usize = 0;
            for (hits.items) |handle| {
                const placed = self.bodies.get(handle).?.body.placed();
                if (placed == .mesh) continue;
                // A cast of no length meets only what it starts inside.
                if (casts.castPoint(point, .{ .x = 0, .y = 0, .z = 0 }, placed) == null) continue;
                hits.items[kept] = handle;
                kept += 1;
            }
            hits.shrinkRetainingCapacity(kept);
        }

        /// Every body the filter admits whose bounds overlap `box`, in handle order: by bounds alone.
        pub fn queryBox(self: *const Self, allocator: std.mem.Allocator, box: math.AABB3f, filter: QueryFilter, hits: *std.ArrayList(BodyHandle)) std.mem.Allocator.Error!void {
            try self.gatherNear(allocator, box, filter, hits);
            var kept: usize = 0;
            for (hits.items) |handle| {
                if (!self.bodies.get(handle).?.body.placed().bounds().overlaps(box)) continue;
                hits.items[kept] = handle;
                kept += 1;
            }
            hits.shrinkRetainingCapacity(kept);
        }
    };
}
