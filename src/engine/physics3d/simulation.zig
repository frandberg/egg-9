//! A simulation of bodies in 3D: each a placed collider of a kind, behind a handle, carrying the app's
//! `User`; the broad phase over their fattened boxes, the narrow phase over the pairs, and the questions
//! an app asks of where things are — rays, shape casts, points and boxes. See `src/engine/CLAUDE.md`'s
//! `physics3d/` section.
//!
//! In meters and seconds, y up, turns about each world axis by the right hand's rule as `math.Quat`'s.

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
const DebugDrawer = @import("DebugDrawer.zig");
const debug_draw = @import("debug_draw.zig");
const query_filter = @import("../physics_parts/query_filter.zig");
const isSameUser = @import("../physics_parts/user.zig").isSameUser;

const Vec3f = math.Vec3f;
const Vector = math.Vector;
const Manifold = manifold_file.Manifold;

/// A body's identity in a `Simulation`. Its own tag, so a body handle and an app's entity handle
/// (`SlotHandle(.entity)`) cannot be passed for one another, nor a 2D body's for a 3D one's.
pub const BodyHandle = utils.SlotHandle(.body_3d);
/// Which bodies a simulation's queries and casts may find, by this simulation's handles.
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

/// A 3D physics simulation: bodies with shapes, the contacts between them, the step that moves them,
/// and the queries that find them. `src/engine/CLAUDE.md`'s `physics3d/` section has the design.
///
/// **The simulation keeps its own copy of each body's place and shape**, and the app writes places in
/// (`setTransform`) from whatever owns them. `User` is what comes back with a contact or a hit —
/// usually the app's entity handle — so the app needs no reverse map.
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
            /// Meters per second.
            velocity: Vec3f = .{ .x = 0, .y = 0, .z = 0 },
            /// Radians per second about each world axis.
            angular_velocity: Vec3f = .{ .x = 0, .y = 0, .z = 0 },
            gravity_scale: f32 = 1,
            linear_damping: f32 = 0,
            angular_damping: f32 = 0,
            fixed_rotation: bool = false,
            /// What the next step pushes a dynamic body by — `applyForce`, `applyTorque` — then clears:
            /// newtons, and newton-meters about each world axis.
            force: Vec3f = .{ .x = 0, .y = 0, .z = 0 },
            torque: Vec3f = .{ .x = 0, .y = 0, .z = 0 },
            /// Asleep: a dynamic body at rest with everything it touches, which the step neither moves
            /// nor tests until something wakes it (`wake`). Set by the step; true when added starts it
            /// asleep, alone.
            asleep: bool = false,
            user: User,

            /// Where the body's collider is now.
            pub fn placed(self: *const Body) shapes.Placed {
                return shapes.Placed.place(self.collider, self.position, self.rotation, if (self.mesh) |mesh| .{ .mesh = mesh, .scale = self.scale } else null);
            }

            /// Where it turns about, and what `velocity` is the speed of: its collider's center.
            pub fn centerOfMass(self: *const Body) Vec3f {
                return Vector.add(self.position, self.rotation.rotate(self.collider.offset));
            }

            /// One over its mass, its density times its volume; 0 for a body that is not dynamic, which
            /// nothing pushes.
            pub fn inverseMass(self: *const Body) f32 {
                if (self.kind != .dynamic) return 0;
                return 1 / (self.collider.density * self.collider.volume());
            }

            /// The inverse of its inertia about its center of mass, in the world: the collider's moments
            /// along its own axes, turned as the body and the collider turn it (`R·I⁻¹·Rᵀ`). Zero for a
            /// body that is not dynamic, or keeps a fixed rotation.
            pub fn inverseInertia(self: *const Body) math.Mat3f {
                if (self.kind != .dynamic or self.fixed_rotation) return std.mem.zeroes(math.Mat3f);
                const mass = self.collider.density * self.collider.volume();
                const per_mass = self.collider.inertiaPerMass();
                const moments = [3]f32{ per_mass.x * mass, per_mass.y * mass, per_mass.z * mass };
                const turn = self.rotation.mul(self.collider.rotation).mat3();
                var scaled = turn;
                for (&scaled, moments) |*column, moment| column.* *= @splat(1 / moment);
                return math.Matrix.mulMat(scaled, math.Matrix.transpose(turn));
            }

            /// How fast the point `anchor` from its center of mass moves, spin included.
            pub fn velocityAt(self: *const Body, anchor: Vec3f) Vec3f {
                return Vector.add(self.velocity, Vector.cross3(self.angular_velocity, anchor));
            }

            fn collidesWith(self: *const Body, other: *const Body) bool {
                return self.mask.overlaps(other.layer) and other.mask.overlaps(self.layer);
            }
        };

        const Entry = struct {
            body: Body,
            proxy: BroadPhase.Proxy,
            /// How long it has moved slower than the sleep speeds, in seconds.
            still_for: f32 = 0,
            /// Asleep, the island it fell asleep with: the slot index its island was found under, which
            /// waking one of them wakes all of.
            island: u32 = 0,
        };

        const Bodies = utils.SlotMap(.body_3d, Entry);

        /// Two bodies that touch, or are about to within a step (`isTouching` tells them apart), with `a`
        /// the lower handle index.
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
                if (isSameUser(User, self.users[0], user)) return self.users[1];
                if (isSameUser(User, self.users[1], user)) return self.users[0];
                return null;
            }
        };

        /// What `add` refuses: a static body that turns, a mesh on a body that moves or with no
        /// triangles given, and a dynamic body with no mass — a density of zero or less.
        pub const AddError = std.mem.Allocator.Error || error{ StaticBodyTurning, MeshBodyMoving, CollisionMeshMissing, DynamicBodyMassless };

        allocator: std.mem.Allocator,
        bodies: Bodies,
        broad: BroadPhase = .{},
        gravity: Vec3f = .{ .x = 0, .y = -9.8, .z = 0 },
        /// How near two bodies report a contact before they touch, so a step closes the gap exactly.
        speculative_margin: f32 = 0.02,
        /// How much a body's box is fattened by in the broad phase: moving within it costs nothing.
        fat_margin: f32 = 0.1,
        /// **The accuracy knob.** Each step is this many sub-steps, each integrating and solving every
        /// contact again; detection runs once a step. More hold stacks firmer.
        substeps: u32 = 4,
        /// Solver passes per sub-step: about one per link a push carries along a chain of contacts.
        solver_iterations: u32 = 2,
        /// Penetration the solver leaves alone, so a resting body keeps its contact and its friction.
        slop: f32 = 0.005,
        /// How much of a penetration beyond `slop` each sub-step pushes out: soft, so a deep overlap
        /// resolves over a few sub-steps.
        push_rate: f32 = 0.2,
        /// The fastest a penetration is pushed out, in meters a second.
        max_push_speed: f32 = 3,
        /// The slowest approach that bounces, in meters a second: anything slower lands dead whatever its
        /// restitution, so a body settling does not hop for ever.
        restitution_threshold: f32 = 0.5,
        /// How long every body of an island must move slower than the sleep speeds before it sleeps, in
        /// seconds; infinite never sleeps.
        sleep_after: f32 = 0.5,
        /// The speeds below which a body counts as still: meters and radians a second.
        sleep_linear_speed: f32 = 0.05,
        sleep_angular_speed: f32 = 0.05,
        // Kept for their capacity between steps.
        pairs: std.ArrayList(BroadPhase.Pair) = .empty,
        contacts: std.ArrayList(Contact) = .empty,
        /// Each pair's bodies, by the broad phase's numbering: the slot index.
        handles: std.ArrayList(?BodyHandle) = .empty,
        /// What a slide found near the mover, and what it met.
        near: std.ArrayList(BodyHandle) = .empty,
        slide_hits: std.ArrayList(SlideHit) = .empty,
        /// `solve`'s per-contact working state.
        solver: std.ArrayList(SolverContact) = .empty,
        /// What each point of the last step's contacts pushed with, by its bodies and its features' id,
        /// which the next step starts from (`Kept`); and the map the step being solved fills, swapped
        /// in after it.
        kept: std.AutoHashMapUnmanaged(KeptKey, Kept) = .empty,
        keeping: std.AutoHashMapUnmanaged(KeptKey, Kept) = .empty,
        /// The islands of a step, by slot index (`fellAsleep`): each slot's parent, and what each
        /// island's root has found of it.
        island_parents: std.ArrayList(u32) = .empty,
        island_still: std.ArrayList(f32) = .empty,

        /// A point of a contact across steps: its two bodies and the features that made it
        /// (`Manifold.Point.id`), the same while they keep touching the same way.
        const KeptKey = struct { a: BodyHandle, b: BodyHandle, id: u32 };

        /// What a point pushed with at the end of a step's sub-steps — the push holding the contact, before
        /// restitution's bounce — as a rate, newtons rather than newton-seconds, so a step of another
        /// length or another count of sub-steps starts from the same push. Its contact's friction rides with
        /// each of its points: along the surface as a vector in the world, which a turned normal's
        /// tangents take their share of, and its twist about the normal.
        const Kept = struct {
            normal: f32,
            friction: Vec3f,
            twist: f32,
        };

        const SolverContact = struct {
            a: *Body,
            b: *Body,
            /// The bodies' handles, which with each point's id name what is kept across steps.
            handles: [2]BodyHandle,
            normal: Vec3f,
            /// Two directions along the surface, square to each other and to the normal.
            tangents: [2]Vec3f,
            friction: f32,
            restitution: f32,
            /// Each body's, at detection, kept through the step.
            inverse_mass_a: f32,
            inverse_mass_b: f32,
            inverse_inertia_a: math.Mat3f,
            inverse_inertia_b: math.Mat3f,
            /// Each body's center of mass and turn at detection, which its points' anchors are carried
            /// from.
            a_center: Vec3f,
            b_center: Vec3f,
            a_rotation: math.Quat,
            b_rotation: math.Quat,
            points: utils.BoundedArray(SolverPoint, 4),
            /// Friction's, solved once for the contact at the middle of its points — the patch — not at
            /// each point: from each body's center of mass to it at detection, the mass the pair moves
            /// with there along each tangent and in a twist about the normal, how far the points lie
            /// from it on average, which bounds the twist, and what is accumulated over the step.
            patch_a: Vec3f,
            patch_b: Vec3f,
            tangent_mass: [2]f32,
            twist_mass: f32,
            twist_radius: f32,
            tangent_impulse: [2]f32 = .{ 0, 0 },
            twist_impulse: f32 = 0,
            /// How far `b` has moved from `a` since detection, center against center, and each body's
            /// turn since: what every point's separation is measured from, worked out once a pass.
            moved: Vec3f = .{ .x = 0, .y = 0, .z = 0 },
            turn_a: math.Quat = .identity,
            turn_b: math.Quat = .identity,

            /// `moved` and the turns as the bodies are now.
            fn refresh(c: *SolverContact) void {
                c.moved = Vector.sub(Vector.sub(c.b.centerOfMass(), c.b_center), Vector.sub(c.a.centerOfMass(), c.a_center));
                c.turn_a = c.a.rotation.mul(c.a_rotation.conjugate());
                c.turn_b = c.b.rotation.mul(c.b_rotation.conjugate());
            }

            /// The separation at `point` as of the last `refresh`: the anchors carried with their bodies,
            /// moved and turned since detection, measured along the normal from the detected separation
            /// (Box2D v3's anchors) — exact while nothing turns, close while a step's turn is small.
            fn currentSeparation(c: SolverContact, point: SolverPoint) f32 {
                const turned_a = Vector.sub(c.turn_a.rotate(point.anchor_a), point.anchor_a);
                const turned_b = Vector.sub(c.turn_b.rotate(point.anchor_b), point.anchor_b);
                return point.separation + Vector.dot(Vector.add(c.moved, Vector.sub(turned_b, turned_a)), c.normal);
            }

            /// How fast `b` moves away from `a` at `point`.
            fn relativeVelocity(c: SolverContact, point: SolverPoint) Vec3f {
                return c.relativeVelocityAt(point.anchor_a, point.anchor_b);
            }

            /// How fast `b` moves away from `a` where `anchor_a` and `anchor_b` meet.
            fn relativeVelocityAt(c: SolverContact, anchor_a: Vec3f, anchor_b: Vec3f) Vec3f {
                return Vector.sub(c.b.velocityAt(anchor_b), c.a.velocityAt(anchor_a));
            }

            /// `impulse` at `point`, from `a` into `b`.
            fn applyImpulse(c: *SolverContact, point: SolverPoint, impulse: Vec3f) void {
                c.applyImpulseAt(point.anchor_a, point.anchor_b, impulse);
            }

            /// `impulse` where `anchor_a` and `anchor_b` meet, from `a` into `b`: each body's velocity by
            /// its mass, and its spin by its inertia and the lever its anchor gives.
            fn applyImpulseAt(c: *SolverContact, anchor_a: Vec3f, anchor_b: Vec3f, impulse: Vec3f) void {
                c.a.velocity = Vector.sub(c.a.velocity, Vector.mulScalar(impulse, c.inverse_mass_a));
                c.a.angular_velocity = Vector.sub(c.a.angular_velocity, math.Matrix.mulVec(c.inverse_inertia_a, Vector.cross3(anchor_a, impulse)));
                c.b.velocity = Vector.add(c.b.velocity, Vector.mulScalar(impulse, c.inverse_mass_b));
                c.b.angular_velocity = Vector.add(c.b.angular_velocity, math.Matrix.mulVec(c.inverse_inertia_b, Vector.cross3(anchor_b, impulse)));
            }

            /// A twist of `impulse` about the normal, from `a` into `b`: each body's spin alone.
            fn applyTwist(c: *SolverContact, impulse: f32) void {
                const turn = Vector.mulScalar(c.normal, impulse);
                c.a.angular_velocity = Vector.sub(c.a.angular_velocity, math.Matrix.mulVec(c.inverse_inertia_a, turn));
                c.b.angular_velocity = Vector.add(c.b.angular_velocity, math.Matrix.mulVec(c.inverse_inertia_b, turn));
            }

            /// The mass the pair moves with at a point along unit `direction`: one over both inverse
            /// masses and what each body's inertia gives back against the turn a push there makes. 0 for
            /// a pair that cannot move there.
            fn massAlong(c: SolverContact, anchor_a: Vec3f, anchor_b: Vec3f, direction: Vec3f) f32 {
                const lever_a = Vector.cross3(anchor_a, direction);
                const lever_b = Vector.cross3(anchor_b, direction);
                const inverse = c.inverse_mass_a + c.inverse_mass_b +
                    Vector.dot(lever_a, math.Matrix.mulVec(c.inverse_inertia_a, lever_a)) +
                    Vector.dot(lever_b, math.Matrix.mulVec(c.inverse_inertia_b, lever_b));
                return if (inverse > 0) 1 / inverse else 0;
            }
        };

        /// One point of a contact, as the solver works it.
        const SolverPoint = struct {
            /// The features that made it (`Manifold.Point.id`).
            id: u32,
            /// From each body's center of mass to the point at detection, in the world.
            anchor_a: Vec3f,
            anchor_b: Vec3f,
            /// The detected gap here: positive apart (speculative), negative overlapping.
            separation: f32,
            normal_mass: f32,
            /// The fastest the pair approached here during the step, as each sub-step starts: the speed
            /// it hit at, which restitution bounces.
            approach: f32,
            /// Accumulated over the step, so each sub-step starts from the last one's answer.
            normal_impulse: f32 = 0,
            /// The largest `normal_impulse` reached: whether the point pushed at all.
            max_normal_impulse: f32 = 0,
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator, .bodies = .init(allocator) };
        }

        pub fn deinit(self: *Self) void {
            self.bodies.deinit();
            self.broad.deinit(self.allocator);
            self.pairs.deinit(self.allocator);
            self.contacts.deinit(self.allocator);
            self.handles.deinit(self.allocator);
            self.near.deinit(self.allocator);
            self.slide_hits.deinit(self.allocator);
            self.solver.deinit(self.allocator);
            self.kept.deinit(self.allocator);
            self.keeping.deinit(self.allocator);
            self.island_parents.deinit(self.allocator);
            self.island_still.deinit(self.allocator);
        }

        pub fn add(self: *Self, body: Body) AddError!BodyHandle {
            switch (body.collider.shape) {
                .mesh => {
                    if (body.kind != .static) return error.MeshBodyMoving;
                    if (body.mesh == null) return error.CollisionMeshMissing;
                },
                else => {},
            }
            if (body.kind == .static and Vector.length(body.angular_velocity) != 0) return error.StaticBodyTurning;
            if (body.kind == .dynamic and !(body.collider.density > 0)) return error.DynamicBodyMassless;
            const handle = try self.bodies.create(.{ .body = body, .proxy = undefined });
            errdefer self.bodies.destroy(handle);
            const entry = self.bodies.get(handle).?;
            if (entry.body.kind != .dynamic) entry.body.asleep = false;
            entry.island = handle.index;
            const box = self.fatBox(&entry.body, 0);
            entry.proxy = try self.broad.add(self.allocator, handle.index, box, if (body.kind == .static or entry.body.asleep) .static else .moving);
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

        /// The body gone, and whatever slept on it, or with it, woken: what it held up may fall.
        pub fn remove(self: *Self, handle: BodyHandle) void {
            const entry = self.bodies.get(handle) orelse return;
            // Its own island among them: its box meets itself.
            self.wakeTouching(entry.body.placed().bounds().expand(self.speculative_margin));
            self.broad.remove(entry.proxy);
            self.handles.items[handle.index] = null;
            self.bodies.destroy(handle);
        }

        /// The body a handle names, or `null` once it is removed.
        pub fn get(self: *Self, handle: BodyHandle) ?*Body {
            const entry = self.bodies.get(handle) orelse return null;
            return &entry.body;
        }

        /// `get` through a `*const Simulation`.
        pub fn constGet(self: *const Self, handle: BodyHandle) ?*const Body {
            const entry = self.bodies.get(handle) orelse return null;
            return &entry.body;
        }

        pub fn count(self: *const Self) u32 {
            return self.bodies.count();
        }

        /// Puts the body at `transform`'s position and turn, never its scale, which was applied when it
        /// was made. A body put somewhere else is woken, with its island; put where it is, nothing.
        pub fn setTransform(self: *Self, handle: BodyHandle, transform: math.Transform3D) void {
            const entry = self.bodies.get(handle) orelse return;
            if (Vector.eql(entry.body.position, transform.position) and std.meta.eql(entry.body.rotation, transform.rotation)) return;
            entry.body.position = transform.position;
            entry.body.rotation = transform.rotation;
            self.wake(handle);
            self.refreshProxy(entry, 0);
        }

        /// The body woken, with every body it slept with, and its stillness forgotten: what a push the
        /// step cannot see — a velocity set by hand on an awake body about to sleep — calls for. A
        /// force, an impulse, `setTransform`, `moveAndSlide`'s push and a velocity given a sleeping
        /// body wake it already. Nothing for a removed body.
        pub fn wake(self: *Self, handle: BodyHandle) void {
            const entry = self.bodies.get(handle) orelse return;
            if (entry.body.asleep) self.wakeIsland(entry.island);
            entry.still_for = 0;
        }

        /// Every body asleep with the island `island` woken, back among the moving.
        fn wakeIsland(self: *Self, island: u32) void {
            var entries = self.bodies.iterator();
            while (entries.next()) |found| {
                const entry = found.value;
                if (!entry.body.asleep or entry.island != island) continue;
                entry.body.asleep = false;
                entry.still_for = 0;
                self.broad.remove(entry.proxy);
                // The leaf just freed is the one taken back, so the tree has room.
                entry.proxy = self.broad.add(self.allocator, found.handle.index, self.fatBox(&entry.body, 0), .moving) catch unreachable;
            }
        }

        /// Every sleeping body whose box meets `box` woken.
        fn wakeTouching(self: *Self, box: math.AABB3f) void {
            var entries = self.bodies.iterator();
            while (entries.next()) |found| {
                const entry = found.value;
                if (entry.body.asleep and entry.body.placed().bounds().overlaps(box)) self.wakeIsland(entry.island);
            }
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
            if (entry.body.kind == .static or entry.body.asleep) return;
            const tight = self.fatBox(&entry.body, horizon);
            self.broad.move(entry.proxy, tight, tight.expand(self.fat_margin));
        }

        /// Every pair of bodies that overlap now, sensors included; touching is not overlapping. Sorted
        /// by the bodies' handles; valid until the next call.
        pub fn findContacts(self: *Self) std.mem.Allocator.Error![]Contact {
            return self.detect(0, 0, false);
        }

        /// Every pair that overlaps or will come within reach in `dt`: speculative contacts, of negative
        /// depth, beside the touching ones. Sensors report overlaps only. A sleeping body something
        /// moving now meets is woken, with its island, and its contacts are among these. Valid until
        /// the next call.
        pub fn predictContacts(self: *Self, dt: f32) std.mem.Allocator.Error![]Contact {
            // A sleeping body given a velocity or a push by hand since the last step wakes.
            var entries = self.bodies.iterator();
            while (entries.next()) |found| {
                const body = &found.value.body;
                if (!body.asleep) continue;
                const zero: Vec3f = .{ .x = 0, .y = 0, .z = 0 };
                if (!Vector.eql(body.velocity, zero) or !Vector.eql(body.angular_velocity, zero) or !Vector.eql(body.force, zero) or !Vector.eql(body.torque, zero)) self.wakeIsland(found.value.island);
            }
            return self.detect(dt, self.speculative_margin, true);
        }

        fn detect(self: *Self, dt: f32, margin: f32, waking: bool) std.mem.Allocator.Error![]Contact {
            var entries = self.bodies.iterator();
            while (entries.next()) |entry| self.refreshProxy(entry.value, dt);
            // Again once anything woke: its island's own pairs, which no tree held while it slept, are found
            // in the same step, so it does not sink a step's fall into what it rested on.
            detection: while (true) {
                try self.broad.findPairs(self.allocator, &self.pairs);
                self.contacts.clearRetainingCapacity();
                var woke = false;
                for (self.pairs.items) |pair| {
                    const a_handle = self.handles.items[pair.a].?;
                    const b_handle = self.handles.items[pair.b].?;
                    const a = &self.bodies.get(a_handle).?.body;
                    const b = &self.bodies.get(b_handle).?.body;
                    if (!a.collidesWith(b)) continue;
                    const sensing = a.sensor or b.sensor;
                    // How far apart two bodies may be and still be reported: what each moves in the step,
                    // its farthest point carried round by its spin too.
                    const turning = Vector.length(a.angular_velocity) * a.collider.maxExtent() + Vector.length(b.angular_velocity) * b.collider.maxExtent();
                    const reach = if (sensing) 0 else margin + (Vector.length(Vector.sub(a.velocity, b.velocity)) + turning) * dt;
                    const before = self.contacts.items.len;
                    try self.collidePair(a_handle, a, b_handle, b, reach);
                    // A sleeping body met by one that moves: a dynamic body awake, or a kinematic one
                    // with a speed. Not by a still one — a character standing on a crate leaves it be.
                    if (!waking or sensing or self.contacts.items.len == before) continue;
                    for ([2]*Body{ a, b }, [2]*Body{ b, a }, [2]BodyHandle{ a_handle, b_handle }) |sleeper, other, handle| {
                        if (!sleeper.asleep or !isMoving(other.*)) continue;
                        self.wakeIsland(self.bodies.get(handle).?.island);
                        woke = true;
                    }
                }
                if (!woke) break :detection;
                entries = self.bodies.iterator();
                while (entries.next()) |entry| self.refreshProxy(entry.value, dt);
            }
            return self.contacts.items;
        }

        /// Whether `body` moves of itself and so wakes what it meets: awake and dynamic, or kinematic
        /// with a speed.
        fn isMoving(body: Body) bool {
            return switch (body.kind) {
                .static => false,
                .dynamic => !body.asleep,
                .kinematic => Vector.length(body.velocity) > 0 or Vector.length(body.angular_velocity) > 0,
            };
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
                    else => if (manifold_file.measureSeparation(placed_a, placed_b, reach)) |met| {
                        try self.contacts.append(self.allocator, .{ .a = a_handle, .b = b_handle, .users = users, .normal = met.normal, .points = met.points });
                    },
                },
            }
        }

        /// Advance the simulation by `dt` seconds: `predictContacts`, then `solve`. Returns this step's
        /// contacts — sensors and speculative pairs included; `Contact.isTouching` tells the overlaps
        /// apart — valid until the next call.
        pub fn step(self: *Self, dt: f32) std.mem.Allocator.Error![]Contact {
            const contacts = try self.predictContacts(dt);
            try self.solve(contacts, dt);
            return contacts;
        }

        /// Move the bodies through `dt` in `substeps` sub-steps, honoring `contacts` — 2D's scheme
        /// (`physics2d.Simulation.solve`) in three dimensions. Each sub-step of `h`: gravity, forces and
        /// damping into dynamic bodies' velocities; the impulses the last sub-step settled on applied
        /// again (warm starting); `solver_iterations` passes of sequential impulses — a speculative
        /// point closing its gap and no more, a penetrating one pushed out softly, friction along two
        /// directions held inside its cone; positions and turns integrated, kinematic bodies by their
        /// velocities too; and a relax pass without the push-out, so correcting an overlap leaves no
        /// bounce. Then restitution against the speed each point hit at, and static contacts' remaining
        /// penetration removed (static wins). Contacts with a static body are solved after the rest in
        /// every pass.
        ///
        /// Skips sensors, disabled contacts and pairs with nothing dynamic. Within each group contacts
        /// keep the order given, so the same simulation gives bit-identical results.
        pub fn solve(self: *Self, contacts: []Contact, dt: f32) std.mem.Allocator.Error!void {
            const substeps = @max(self.substeps, 1);
            const h = dt / @as(f32, @floatFromInt(substeps));
            self.solver.clearRetainingCapacity();
            try self.solver.ensureTotalCapacity(self.allocator, contacts.len);
            for ([_]bool{ false, true }) |static_group| for (contacts) |*contact| {
                if (!contact.enabled) continue;
                const a = self.get(contact.a) orelse continue;
                const b = self.get(contact.b) orelse continue;
                if ((a.kind == .static or b.kind == .static) != static_group) continue;
                if (a.sensor or b.sensor) continue;
                // A sleeping body is still this step — whatever moves that meets it woke it — and the one
                // touching it, a kinematic body standing still, is too.
                if (a.asleep or b.asleep) continue;
                const inverse_a = a.inverseMass();
                const inverse_b = b.inverseMass();
                if (inverse_a + inverse_b == 0) continue;
                var c: SolverContact = .{
                    .a = a,
                    .b = b,
                    .handles = .{ contact.a, contact.b },
                    .normal = contact.normal,
                    .tangents = findTangents(contact.normal),
                    .friction = @sqrt(a.collider.friction * b.collider.friction),
                    .restitution = @max(a.collider.restitution, b.collider.restitution),
                    .inverse_mass_a = inverse_a,
                    .inverse_mass_b = inverse_b,
                    .inverse_inertia_a = a.inverseInertia(),
                    .inverse_inertia_b = b.inverseInertia(),
                    .a_center = a.centerOfMass(),
                    .b_center = b.centerOfMass(),
                    .a_rotation = a.rotation,
                    .b_rotation = b.rotation,
                    .points = .{},
                    .patch_a = undefined,
                    .patch_b = undefined,
                    .tangent_mass = undefined,
                    .twist_mass = undefined,
                    .twist_radius = 0,
                };
                var patch: Vec3f = .{ .x = 0, .y = 0, .z = 0 };
                for (contact.points.constSlice()) |point| {
                    const anchor_a = Vector.sub(point.position, c.a_center);
                    const anchor_b = Vector.sub(point.position, c.b_center);
                    var solver_point: SolverPoint = .{
                        .id = point.id,
                        .anchor_a = anchor_a,
                        .anchor_b = anchor_b,
                        .separation = -point.depth,
                        .normal_mass = c.massAlong(anchor_a, anchor_b, c.normal),
                        .approach = 0,
                    };
                    solver_point.approach = Vector.dot(c.relativeVelocity(solver_point), c.normal);
                    c.points.append(solver_point) catch unreachable;
                    patch = Vector.add(patch, point.position);
                }
                patch = Vector.mulScalar(patch, 1 / @as(f32, @floatFromInt(contact.points.len)));
                for (contact.points.constSlice()) |point| c.twist_radius += Vector.length(Vector.sub(point.position, patch));
                c.twist_radius /= @floatFromInt(contact.points.len);
                c.patch_a = Vector.sub(patch, c.a_center);
                c.patch_b = Vector.sub(patch, c.b_center);
                c.tangent_mass = .{ c.massAlong(c.patch_a, c.patch_b, c.tangents[0]), c.massAlong(c.patch_a, c.patch_b, c.tangents[1]) };
                const twist_inverse = Vector.dot(c.normal, math.Matrix.mulVec(c.inverse_inertia_a, c.normal)) + Vector.dot(c.normal, math.Matrix.mulVec(c.inverse_inertia_b, c.normal));
                c.twist_mass = if (twist_inverse > 0) 1 / twist_inverse else 0;
                // Each point starts from what it pushed with last step, its contact's friction from the
                // first point found, turned onto this step's tangents.
                var friction_found = false;
                for (c.points.slice()) |*point| {
                    const kept = self.kept.get(.{ .a = contact.a, .b = contact.b, .id = point.id }) orelse continue;
                    point.normal_impulse = kept.normal * h;
                    if (friction_found) continue;
                    friction_found = true;
                    c.tangent_impulse = .{ Vector.dot(kept.friction, c.tangents[0]) * h, Vector.dot(kept.friction, c.tangents[1]) * h };
                    c.twist_impulse = kept.twist * h;
                }
                self.solver.appendAssumeCapacity(c);
            };

            for (0..substeps) |_| {
                // How fast each point approaches as the sub-step starts, before its gravity: a body at
                // rest, stopped by the last sub-step, reads nothing.
                for (self.solver.items) |*c| {
                    for (c.points.slice()) |*point| point.approach = @min(point.approach, Vector.dot(c.relativeVelocity(point.*), c.normal));
                }

                var entries = self.bodies.iterator();
                while (entries.next()) |entry| {
                    const body = &entry.value.body;
                    if (body.kind != .dynamic or body.asleep) continue;
                    const pushed = Vector.mulScalar(body.force, body.inverseMass());
                    const accelerated = Vector.add(Vector.mulScalar(self.gravity, body.gravity_scale), pushed);
                    body.velocity = Vector.mulScalar(Vector.add(body.velocity, Vector.mulScalar(accelerated, h)), 1 / (1 + body.linear_damping * h));
                    const spun = math.Matrix.mulVec(body.inverseInertia(), Vector.mulScalar(body.torque, h));
                    body.angular_velocity = Vector.mulScalar(Vector.add(body.angular_velocity, spun), 1 / (1 + body.angular_damping * h));
                }

                for (self.solver.items) |*c| {
                    for (c.points.constSlice()) |point| c.applyImpulse(point, Vector.mulScalar(c.normal, point.normal_impulse));
                    c.applyImpulseAt(c.patch_a, c.patch_b, Vector.add(Vector.mulScalar(c.tangents[0], c.tangent_impulse[0]), Vector.mulScalar(c.tangents[1], c.tangent_impulse[1])));
                    c.applyTwist(c.twist_impulse);
                }

                for (0..@max(self.solver_iterations, 1)) |_| self.solveContacts(h, true);

                // Every body that moves, about its center of mass, which moves by its velocity.
                entries = self.bodies.iterator();
                while (entries.next()) |entry| {
                    const body = &entry.value.body;
                    if (body.kind == .static or body.asleep) continue;
                    const center = Vector.add(body.centerOfMass(), Vector.mulScalar(body.velocity, h));
                    if (!body.fixed_rotation) body.rotation = body.rotation.integrate(body.angular_velocity, h);
                    body.position = Vector.sub(center, body.rotation.rotate(body.collider.offset));
                }

                self.solveContacts(h, false);
            }

            // What each point pushed with, kept for the next step: this step's contacts alone, so a
            // contact that ended — or a body removed — keeps nothing.
            self.keeping.clearRetainingCapacity();
            try self.keeping.ensureTotalCapacity(self.allocator, @intCast(self.solver.items.len * 4));
            for (self.solver.items) |*c| {
                const friction = Vector.add(Vector.mulScalar(c.tangents[0], c.tangent_impulse[0] / h), Vector.mulScalar(c.tangents[1], c.tangent_impulse[1] / h));
                for (c.points.constSlice()) |point| {
                    self.keeping.putAssumeCapacity(.{ .a = c.handles[0], .b = c.handles[1], .id = point.id }, .{ .normal = point.normal_impulse / h, .friction = friction, .twist = c.twist_impulse / h });
                }
            }
            std.mem.swap(std.AutoHashMapUnmanaged(KeptKey, Kept), &self.kept, &self.keeping);

            var entries = self.bodies.iterator();
            while (entries.next()) |entry| {
                entry.value.body.force = .{ .x = 0, .y = 0, .z = 0 };
                entry.value.body.torque = .{ .x = 0, .y = 0, .z = 0 };
            }

            // Restitution at the end, against the speed each point hit at, for every point that pushed:
            // bouncing inside the sub-steps would bounce again off the last sub-step's bounce. Several
            // passes, so a face's four points are bounced alike and it leaves without a spin.
            for (0..restitution_passes) |_| for (self.solver.items) |*c| {
                if (c.restitution == 0) continue;
                for (c.points.slice()) |*point| {
                    if (!(point.max_normal_impulse > 0 and point.approach < -self.restitution_threshold)) continue;
                    const normal_speed = Vector.dot(c.relativeVelocity(point.*), c.normal);
                    const total = @max(point.normal_impulse + (-c.restitution * point.approach - normal_speed) * point.normal_mass, 0);
                    c.applyImpulse(point.*, Vector.mulScalar(c.normal, total - point.normal_impulse));
                    point.normal_impulse = total;
                }
            };

            // Static wins, for positions: what penetration beyond `slop` is left in a static contact
            // — the tail of the list — removed at its deepest point by moving the bodies along the
            // normal, so a body squeezed into the level by a kinematic one never ends inside it.
            for (self.solver.items) |*c| {
                if (c.a.kind != .static and c.b.kind != .static) continue;
                c.refresh();
                var deepest: f32 = std.math.inf(f32);
                for (c.points.constSlice()) |point| deepest = @min(deepest, c.currentSeparation(point));
                const penetration = -deepest - self.slop;
                if (penetration <= 0) continue;
                const push = penetration / (c.inverse_mass_a + c.inverse_mass_b);
                c.a.position = Vector.sub(c.a.position, Vector.mulScalar(c.normal, push * c.inverse_mass_a));
                c.b.position = Vector.add(c.b.position, Vector.mulScalar(c.normal, push * c.inverse_mass_b));
            }

            try self.fallAsleep(dt);
        }

        /// The islands of this step — dynamic bodies joined by the contacts just solved — and each one
        /// whose every body has been still for `sleep_after` put to sleep: its bodies stopped, and moved
        /// to the broad phase's static tree, where they pair with nothing but what moves.
        fn fallAsleep(self: *Self, dt: f32) std.mem.Allocator.Error!void {
            if (!(self.sleep_after < std.math.inf(f32))) return;
            const slots = self.handles.items.len;
            try self.island_parents.resize(self.allocator, slots);
            try self.island_still.resize(self.allocator, slots);
            for (self.island_parents.items, 0..) |*parent, index| parent.* = @intCast(index);
            var entries = self.bodies.iterator();
            while (entries.next()) |found| {
                const entry = found.value;
                const body = &entry.body;
                if (body.kind != .dynamic or body.asleep) continue;
                const still = Vector.length(body.velocity) < self.sleep_linear_speed and Vector.length(body.angular_velocity) < self.sleep_angular_speed;
                entry.still_for = if (still) entry.still_for + dt else 0;
            }
            for (self.solver.items) |c| {
                if (c.a.kind == .dynamic and c.b.kind == .dynamic) self.joinIslands(c.handles[0].index, c.handles[1].index);
            }
            // Each island's least stillness, at its root; one touching a moving kinematic body none.
            @memset(self.island_still.items, std.math.inf(f32));
            entries = self.bodies.iterator();
            while (entries.next()) |found| {
                if (found.value.body.kind != .dynamic or found.value.body.asleep) continue;
                const root = self.findIsland(found.handle.index);
                self.island_still.items[root] = @min(self.island_still.items[root], found.value.still_for);
            }
            for (self.solver.items) |c| {
                for ([2]*Body{ c.a, c.b }, [2]*Body{ c.b, c.a }, c.handles) |body, other, handle| {
                    if (body.kind == .dynamic and other.kind == .kinematic and isMoving(other.*)) self.island_still.items[self.findIsland(handle.index)] = 0;
                }
            }
            entries = self.bodies.iterator();
            while (entries.next()) |found| {
                const entry = found.value;
                if (entry.body.kind != .dynamic or entry.body.asleep) continue;
                const root = self.findIsland(found.handle.index);
                if (self.island_still.items[root] < self.sleep_after) continue;
                entry.body.asleep = true;
                entry.body.velocity = .{ .x = 0, .y = 0, .z = 0 };
                entry.body.angular_velocity = .{ .x = 0, .y = 0, .z = 0 };
                entry.island = root;
                self.broad.remove(entry.proxy);
                // The leaf just freed is the one taken back, so the tree has room.
                entry.proxy = self.broad.add(self.allocator, found.handle.index, self.fatBox(&entry.body, 0), .static) catch unreachable;
            }
        }

        fn findIsland(self: *Self, index: u32) u32 {
            var at = index;
            while (self.island_parents.items[at] != at) {
                // Halving the path as it is walked keeps the next search short.
                self.island_parents.items[at] = self.island_parents.items[self.island_parents.items[at]];
                at = self.island_parents.items[at];
            }
            return at;
        }

        /// The islands of `a` and `b` one, under the lower root — so an island's root is the same
        /// whichever order its contacts came in.
        fn joinIslands(self: *Self, a: u32, b: u32) void {
            const root_a = self.findIsland(a);
            const root_b = self.findIsland(b);
            if (root_a == root_b) return;
            self.island_parents.items[@max(root_a, root_b)] = @min(root_a, root_b);
        }

        /// One pass of sequential impulses over every contact for a sub-step of `h`: each point's
        /// normal, then its friction. `bias` adds the soft push-out; the relax pass runs without it.
        fn solveContacts(self: *Self, h: f32, bias: bool) void {
            for (self.solver.items) |*c| {
                c.refresh();
                for (c.points.slice()) |*point| {
                    const s = c.currentSeparation(point.*);
                    // The slowest the pair may approach (negative), or the speed it must separate at.
                    const target = if (s > 0)
                        -s / h
                    else if (bias)
                        @min(self.push_rate * @max(-s - self.slop, 0) / h, self.max_push_speed)
                    else
                        0;
                    // The total clamped at zero, not each change: a later pass may take back what an
                    // earlier one over-applied, but a contact never pulls.
                    const normal_speed = Vector.dot(c.relativeVelocity(point.*), c.normal);
                    const total = @max(point.normal_impulse + (target - normal_speed) * point.normal_mass, 0);
                    c.applyImpulse(point.*, Vector.mulScalar(c.normal, total - point.normal_impulse));
                    point.normal_impulse = total;
                    point.max_normal_impulse = @max(point.max_normal_impulse, total);
                }
                // Friction at the patch: along the surface, the two directions' total held inside the
                // circle the contact's whole normal impulse allows (Coulomb's cone), and a twist about the
                // normal held within it at the points' mean distance — one answer for the contact, so a
                // face meets the floor's friction evenly, not corner by corner.
                var pressed: f32 = 0;
                for (c.points.constSlice()) |point| pressed += point.normal_impulse;
                const limit = c.friction * pressed;
                const speed = c.relativeVelocityAt(c.patch_a, c.patch_b);
                var wanted: [2]f32 = undefined;
                for (&wanted, c.tangents, c.tangent_impulse, c.tangent_mass) |*want, tangent, held, mass| {
                    want.* = held - Vector.dot(speed, tangent) * mass;
                }
                const length = @sqrt(wanted[0] * wanted[0] + wanted[1] * wanted[1]);
                if (length > limit) {
                    const kept = if (length > 0) limit / length else 0;
                    wanted = .{ wanted[0] * kept, wanted[1] * kept };
                }
                c.applyImpulseAt(c.patch_a, c.patch_b, Vector.add(
                    Vector.mulScalar(c.tangents[0], wanted[0] - c.tangent_impulse[0]),
                    Vector.mulScalar(c.tangents[1], wanted[1] - c.tangent_impulse[1]),
                ));
                c.tangent_impulse = wanted;
                const spin = Vector.dot(Vector.sub(c.b.angular_velocity, c.a.angular_velocity), c.normal);
                const twist_limit = limit * c.twist_radius;
                const twist = std.math.clamp(c.twist_impulse - spin * c.twist_mass, -twist_limit, twist_limit);
                c.applyTwist(twist - c.twist_impulse);
                c.twist_impulse = twist;
            }
        }

        /// Restitution's passes over the contacts: enough for a face's four points to come out of them
        /// bounced evenly.
        const restitution_passes = 4;

        /// Two directions along a surface whose normal is `normal`, square to it and to each other —
        /// the same two for the same normal.
        fn findTangents(normal: Vec3f) [2]Vec3f {
            const other: Vec3f = if (@abs(normal.x) < 0.57) .{ .x = 1, .y = 0, .z = 0 } else .{ .x = 0, .y = 1, .z = 0 };
            const first = Vector.normalize(Vector.cross3(normal, other));
            return .{ first, Vector.cross3(normal, first) };
        }

        /// Push a dynamic body by `force` through the next step — at the world point `at`, or its center
        /// of mass for `null`, where off the center it also turns it by the torque that gives. Forces add
        /// up until the step applies them, then are cleared: call it each frame for a steady push.
        /// Nothing for another kind, or a removed body.
        pub fn applyForce(self: *Self, handle: BodyHandle, force: Vec3f, at: ?Vec3f) void {
            const body = self.get(handle) orelse return;
            if (body.kind != .dynamic) return;
            self.wake(handle);
            body.force = Vector.add(body.force, force);
            if (at) |point| body.torque = Vector.add(body.torque, Vector.cross3(Vector.sub(point, body.centerOfMass()), force));
        }

        /// Turn a dynamic body by `torque` through the next step, added up with `applyForce`'s.
        pub fn applyTorque(self: *Self, handle: BodyHandle, torque: Vec3f) void {
            const body = self.get(handle) orelse return;
            if (body.kind != .dynamic) return;
            self.wake(handle);
            body.torque = Vector.add(body.torque, torque);
        }

        /// Change a dynamic body's velocity at once by `impulse` over its mass — at the world point `at`,
        /// or its center of mass for `null`, where off the center it also changes its spin by its inertia
        /// and the lever: a hit, a kick. Nothing for another kind, or a removed body.
        pub fn applyLinearImpulse(self: *Self, handle: BodyHandle, impulse: Vec3f, at: ?Vec3f) void {
            const body = self.get(handle) orelse return;
            if (body.kind == .dynamic) self.wake(handle);
            body.velocity = Vector.add(body.velocity, Vector.mulScalar(impulse, body.inverseMass()));
            if (at) |point| body.angular_velocity = Vector.add(body.angular_velocity, math.Matrix.mulVec(body.inverseInertia(), Vector.cross3(Vector.sub(point, body.centerOfMass()), impulse)));
        }

        /// Change a dynamic body's spin at once by `impulse` over its inertia.
        pub fn applyAngularImpulse(self: *Self, handle: BodyHandle, impulse: Vec3f) void {
            const body = self.get(handle) orelse return;
            if (body.kind == .dynamic) self.wake(handle);
            body.angular_velocity = Vector.add(body.angular_velocity, math.Matrix.mulVec(body.inverseInertia(), impulse));
        }

        /// Draw the simulation as it stands, and the touching `contacts` the last step returned, through
        /// `drawer` — the interface physics declares for it, which whoever owns a renderer fills. See
        /// `debug_draw.zig`.
        pub fn drawDebug(self: *const Self, contacts: []const Contact, drawer: DebugDrawer, style: debug_draw.DebugStyle) DebugDrawer.Error!void {
            try debug_draw.draw(User, self, contacts, drawer, style);
        }

        pub const SlideOptions = struct {
            /// Which way is up, unit length: what a floor faces and a step rises along.
            up: Vec3f = .{ .x = 0, .y = 1, .z = 0 },
            /// The steepest surface still a floor, in radians from `up`.
            floor_max_angle: f32 = std.math.pi / 4.0,
            /// The highest ledge stepped up onto while walking, in meters: a stair. 0 steps onto
            /// nothing.
            step_height: f32 = 0,
            /// How far below the mover a floor may be and still be stood on while not moving up: what
            /// keeps a walker on a ramp or stairs going down. 0 snaps to nothing.
            snap_distance: f32 = 0,
            /// The layers it collides with, beside its own mask.
            mask: Layers = .all,
        };

        /// One body a `moveAndSlide` ran into.
        pub const SlideHit = struct {
            body: BodyHandle,
            user: User,
            /// Out of the surface, toward the mover.
            normal: Vec3f,
        };

        /// What `moveAndSlide` reports.
        pub const Slide = struct {
            /// What is left of the velocity given: what every surface it pressed into took away.
            velocity: Vec3f,
            /// How far it moved.
            moved: Vec3f,
            on_floor: bool = false,
            on_wall: bool = false,
            on_ceiling: bool = false,
            /// The floor's own velocity, to ride a moving platform by.
            floor_velocity: Vec3f = .{ .x = 0, .y = 0, .z = 0 },
            /// Every surface it met, in the order met; valid until the next call.
            hits: []const SlideHit,
        };

        /// What `moveAndSlide` refuses: a handle to no body, and a body that is not kinematic.
        pub const SlideError = std.mem.Allocator.Error || error{ BodyHandleStale, BodyNotKinematic };

        /// Moves the kinematic body `handle` by `velocity` for `dt` seconds, sliding along what it meets
        /// rather than stopping — the character controller. The motion is cut into steps no longer than
        /// half the body's thinnest, so nothing thin is passed through; after each the body is pushed out
        /// of whatever it overlaps, along the narrow phase's normal, and the part of the motion and of the
        /// velocity going into the surface is taken away. A wall met while walking is stepped up onto
        /// when no higher than `step_height`; walking down, the body stays on a floor within
        /// `snap_distance`. The body's own velocity is left at zero, so `step` does not move it again.
        pub fn moveAndSlide(self: *Self, handle: BodyHandle, velocity: Vec3f, dt: f32, options: SlideOptions) SlideError!Slide {
            const entry = self.bodies.get(handle) orelse return error.BodyHandleStale;
            const body = &entry.body;
            if (body.kind != .kinematic) return error.BodyNotKinematic;
            self.slide_hits.clearRetainingCapacity();
            const start = body.position;
            const floor_cos = @cos(options.floor_max_angle);
            var slide: Slide = .{ .velocity = velocity, .moved = .{ .x = 0, .y = 0, .z = 0 }, .hits = &.{} };
            var remaining = Vector.mulScalar(velocity, dt);
            const longest = @max(body.collider.minExtent() * 0.5, 1e-4);
            const steps: u32 = @max(1, @as(u32, @intFromFloat(@ceil(Vector.length(remaining) / longest))));
            for (0..steps) |index| {
                // What is left, spread over the steps left, so motion a slide took away is not given back.
                var motion = Vector.mulScalar(remaining, 1 / @as(f32, @floatFromInt(steps - index)));
                remaining = Vector.sub(remaining, motion);
                if (options.step_height > 0) if (self.stepUp(handle, body, motion, options, floor_cos)) |climbed| {
                    body.position = climbed;
                    // The walk is made; what was left of the step was the climb.
                    motion = Vector.mulScalar(options.up, @min(Vector.dot(motion, options.up), 0));
                };
                body.position = Vector.add(body.position, motion);
                try self.pushOut(handle, body, velocity, &remaining, &slide, options, floor_cos);
            }
            if (options.snap_distance > 0 and !slide.on_floor and Vector.dot(velocity, options.up) <= 0) {
                const down = Vector.mulScalar(options.up, -options.snap_distance);
                if (self.sweepBody(handle, body, body.position, down, options)) |hit| {
                    if (Vector.dot(hit.normal, options.up) >= floor_cos) {
                        body.position = Vector.add(body.position, Vector.mulScalar(down, hit.fraction));
                        slide.on_floor = true;
                        slide.floor_velocity = self.bodies.get(hit.body).?.body.velocity;
                    }
                }
            }
            self.refreshProxy(entry, 0);
            slide.moved = Vector.sub(body.position, start);
            slide.hits = self.slide_hits.items;
            body.velocity = .{ .x = 0, .y = 0, .z = 0 };
            return slide;
        }

        /// The body pushed out of everything it overlaps that it collides with, each surface's share of
        /// the motion left and of the velocity taken away, and each recorded.
        fn pushOut(self: *Self, handle: BodyHandle, body: *Body, velocity: Vec3f, remaining: *Vec3f, slide: *Slide, options: SlideOptions, floor_cos: f32) !void {
            self.near.clearRetainingCapacity();
            try self.gatherNear(self.allocator, body.placed().bounds(), .{ .mask = options.mask, .exclude = handle }, &self.near);
            for (self.near.items) |other_handle| {
                const other = &self.bodies.get(other_handle).?.body;
                if (!body.collidesWith(other)) continue;
                var found: mesh_contacts.Manifolds = .{};
                const mine = body.placed();
                switch (other.placed()) {
                    .mesh => |mesh| found = mesh_contacts.collideMesh(mine, mesh, 0),
                    else => |theirs| if (manifold_file.measureSeparation(mine, theirs, 0)) |met| found.append(met) catch unreachable,
                }
                for (found.constSlice()) |met| {
                    const depth = met.deepest();
                    if (!(depth > 0)) continue;
                    // The normal runs from the mover toward the other: back along it, out.
                    const surface = Vector.mulScalar(met.normal, -1);
                    body.position = Vector.add(body.position, Vector.mulScalar(surface, depth));
                    const facing = Vector.dot(surface, options.up);
                    // Walked or jumped into from the side or below, a dynamic body is handed the mover's
                    // speed along the normal for the next step to move it by — never its position, and
                    // never when it is stood on — and takes none of the mover's speed away: position
                    // alone holds the mover back (`src/engine/CLAUDE.md`, `moveAndSlide`).
                    const pushing = other.kind == .dynamic and facing < floor_cos;
                    if (pushing) {
                        const along = Vector.dot(velocity, met.normal);
                        const theirs = Vector.dot(other.velocity, met.normal);
                        if (along > theirs) {
                            self.wake(other_handle);
                            other.velocity = Vector.add(other.velocity, Vector.mulScalar(met.normal, along - theirs));
                        }
                    } else {
                        const into_motion = Vector.dot(remaining.*, surface);
                        if (into_motion < 0) remaining.* = Vector.sub(remaining.*, Vector.mulScalar(surface, into_motion));
                        const into_velocity = Vector.dot(slide.velocity, surface);
                        if (into_velocity < 0) slide.velocity = Vector.sub(slide.velocity, Vector.mulScalar(surface, into_velocity));
                    }
                    if (facing >= floor_cos) {
                        slide.on_floor = true;
                        slide.floor_velocity = other.velocity;
                    } else if (facing <= -floor_cos) {
                        slide.on_ceiling = true;
                    } else {
                        slide.on_wall = true;
                    }
                    try self.slide_hits.append(self.allocator, .{ .body = other_handle, .user = other.user, .normal = surface });
                }
            }
        }

        /// Where the body, at `from`, first meets something it collides with moving by `motion`.
        fn sweepBody(self: *const Self, handle: BodyHandle, body: *const Body, from: Vec3f, motion: Vec3f, options: SlideOptions) ?ShapeHit {
            const mover = shapes.Placed.place(body.collider, from, body.rotation, null);
            return self.castPlaced(mover, from, motion, .{ .mask = options.mask, .exclude = handle }, body);
        }

        /// Where the body ends up if the wall `motion`'s level part runs into is a ledge no higher than
        /// the step height: up, across as far as it would have gone, and down onto a floor. `null` when
        /// nothing blocks, what blocks is no wall, or the step goes no further.
        fn stepUp(self: *const Self, handle: BodyHandle, body: *const Body, motion: Vec3f, options: SlideOptions, floor_cos: f32) ?Vec3f {
            const level = Vector.sub(motion, Vector.mulScalar(options.up, Vector.dot(motion, options.up)));
            if (Vector.length(level) < 1e-6) return null;
            // From a centimeter up, so the floor stood on is not what blocks.
            const skin = Vector.mulScalar(options.up, 0.01);
            const blocked = self.sweepBody(handle, body, Vector.add(body.position, skin), level, options) orelse return null;
            if (@abs(Vector.dot(blocked.normal, options.up)) >= floor_cos) return null;
            const rise = Vector.mulScalar(options.up, options.step_height);
            const lifted = if (self.sweepBody(handle, body, body.position, rise, options)) |ceiling| Vector.mulScalar(rise, ceiling.fraction) else rise;
            const raised = Vector.add(body.position, lifted);
            // Forward until its middle is past the wall's face — a quarter of its thinnest beyond it — or a
            // round bottom only reaches the ledge's lip: a stair is stepped onto, not crept over.
            const distance = Vector.length(level);
            const thinnest = body.collider.minExtent();
            const forward = Vector.mulScalar(level, @max(distance, blocked.fraction * distance + 1.25 * thinnest) / distance);
            const across = if (self.sweepBody(handle, body, raised, forward, options)) |hit| hit.fraction else 1;
            if (across * Vector.length(forward) <= blocked.fraction * distance + 1e-4) return null;
            const over = Vector.add(raised, Vector.mulScalar(forward, across));
            const fall = Vector.mulScalar(options.up, -(Vector.length(lifted) + 1e-3));
            const landed = self.sweepBody(handle, body, over, fall, options) orelse return null;
            const standing = Vector.add(over, Vector.mulScalar(fall, landed.fraction));
            // A floor under its middle, not a lip its edge rests on: a ray straight down finds it.
            const below = Vector.mulScalar(options.up, -(body.collider.maxExtent() + 0.01));
            const under = self.castRay(standing, below, .{ .mask = options.mask, .exclude = handle }) orelse return null;
            if (Vector.dot(under.normal, options.up) < floor_cos) return null;
            return standing;
        }

        /// Where a ray meets a body (`castRay`, `castRayAll`).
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

        /// Append to `found` every body whose broad phase box meets `box` and the filter admits, in handle
        /// order.
        fn gatherNear(self: *const Self, allocator: std.mem.Allocator, box: math.AABB3f, filter: QueryFilter, found: *std.ArrayList(BodyHandle)) std.mem.Allocator.Error!void {
            const first = found.items.len;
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
            std.mem.sort(BodyHandle, found.items[first..], {}, struct {
                fn lessThan(_: void, a: BodyHandle, b: BodyHandle) bool {
                    return a.index < b.index;
                }
            }.lessThan);
        }

        /// Append to `hits` every body the ray meets, nearest first — a tie in handle order — of those
        /// `filter` admits: what a piercing shot passes through. `allocator` is the one `hits` was
        /// built with.
        pub fn castRayAll(self: *const Self, allocator: std.mem.Allocator, origin: Vec3f, translation: Vec3f, filter: QueryFilter, hits: *std.ArrayList(RayHit)) std.mem.Allocator.Error!void {
            const first = hits.items.len;
            var near: std.ArrayList(BodyHandle) = .empty;
            defer near.deinit(allocator);
            try self.gatherNear(allocator, math.AABB3f.empty.extend(origin).extend(Vector.add(origin, translation)), filter, &near);
            for (near.items) |handle| {
                const body = &self.bodies.get(handle).?.body;
                const hit = casts.castPoint(origin, translation, body.placed()) orelse continue;
                try hits.append(allocator, .{ .body = handle, .user = body.user, .point = Vector.add(origin, Vector.mulScalar(translation, hit.fraction)), .normal = hit.normal, .fraction = hit.fraction });
            }
            // Stable, so a tie keeps handle order.
            std.mem.sort(RayHit, hits.items[first..], {}, struct {
                fn lessThan(_: void, a: RayHit, b: RayHit) bool {
                    return a.fraction < b.fraction;
                }
            }.lessThan);
        }

        /// Where a cast shape meets a body (`castShape`, `castBody`).
        pub const ShapeHit = struct {
            body: BodyHandle,
            user: User,
            /// Where the shape's position is when it meets the body.
            position: Vec3f,
            normal: Vec3f,
            fraction: f32,
        };

        /// The first body `collider` — a sphere, a capsule or a box, as it is: `Collider.scaled` scales
        /// one — at `position` turned by `rotation` meets when moved by `translation`, of those `filter`
        /// admits: whether something fits through a gap, where a thrown thing lands. A body the shape
        /// starts overlapping is met at 0, along the way out.
        pub fn castShape(self: *const Self, collider: shapes.Collider, position: Vec3f, rotation: math.Quat, translation: Vec3f, filter: QueryFilter) ?ShapeHit {
            const mover = shapes.Placed.place(collider, position, rotation, null);
            return self.castPlaced(mover, position, translation, filter, null);
        }

        /// Where the body `handle` first meets another it collides with — its layer and mask both ways,
        /// never itself — moving by `translation`.
        pub fn castBody(self: *const Self, handle: BodyHandle, translation: Vec3f, filter: QueryFilter) error{BodyHandleStale}!?ShapeHit {
            const entry = self.bodies.get(handle) orelse return error.BodyHandleStale;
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

        /// Append to `hits` every body the filter admits whose solid holds `point`, in handle order — a
        /// mesh, a surface, holds none. `allocator` is the one `hits` was built with.
        pub fn queryPoint(self: *const Self, allocator: std.mem.Allocator, point: Vec3f, filter: QueryFilter, hits: *std.ArrayList(BodyHandle)) std.mem.Allocator.Error!void {
            const first = hits.items.len;
            try self.gatherNear(allocator, .{ .min = point, .max = point }, filter, hits);
            var kept: usize = first;
            for (hits.items[first..]) |handle| {
                const placed = self.bodies.get(handle).?.body.placed();
                if (placed == .mesh) continue;
                // A cast of no length meets only what it starts inside.
                if (casts.castPoint(point, .{ .x = 0, .y = 0, .z = 0 }, placed) == null) continue;
                hits.items[kept] = handle;
                kept += 1;
            }
            hits.shrinkRetainingCapacity(kept);
        }

        /// Append to `hits` every body the filter admits whose bounds overlap `box`, in handle order: by
        /// bounds alone. `allocator` is the one `hits` was built with.
        pub fn queryAabb(self: *const Self, allocator: std.mem.Allocator, box: math.AABB3f, filter: QueryFilter, hits: *std.ArrayList(BodyHandle)) std.mem.Allocator.Error!void {
            const first = hits.items.len;
            try self.gatherNear(allocator, box, filter, hits);
            var kept: usize = first;
            for (hits.items[first..]) |handle| {
                if (!self.bodies.get(handle).?.body.placed().bounds().overlaps(box)) continue;
                hits.items[kept] = handle;
                kept += 1;
            }
            hits.shrinkRetainingCapacity(kept);
        }
    };
}
