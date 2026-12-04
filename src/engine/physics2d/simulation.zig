const std = @import("std");
const math = @import("math");
const shapes = @import("shapes.zig");
const Layers = @import("../physics_parts/Layers.zig");
const narrow = @import("narrow.zig");
const broad = @import("broad.zig");
const casts = @import("casts.zig");
const query_filter = @import("../physics_parts/query_filter.zig");
const isSameUser = @import("../physics_parts/user.zig").isSameUser;
const utils = @import("utils");

const Vec2f = math.Vec2f;
const Vector = math.Vector;
const sub = math.Vector.sub;
const dot = math.Vector.dot;
const scale = math.Vector.mulScalar;
const cross = math.Vector.cross;

/// Who moves a body.
pub const Kind = enum {
    /// Never moves. The level.
    static,
    /// Moved only as the app says, never by contacts: its mass is infinite by kind, so it pushes
    /// dynamic bodies and is never pushed. Two ways to move one:
    /// - **set its `velocity`**, and `step` moves it — a moving platform, a door. The solver knows
    ///   where it is going, so what it carries or shoves moves with it. Its `angular_velocity` turns it
    ///   the same way — a saw;
    /// - **move it yourself** — `Simulation.moveAndSlide` for a character, or `setTransform` to teleport.
    ///   `moveAndSlide` leaves `velocity` at zero, since the motion has already happened.
    /// A player is usually this, because physically correct motion feels wrong to play; the game owns
    /// its movement and asks the simulation what is in the way.
    kinematic,
    /// Moved by `Simulation.step`: gravity, velocity, and contacts pushing it out. Crates, debris.
    dynamic,
};

/// The authored part of a body — an entity's `body` component. See `BodyDesc.zig`.
const BodyDesc = @import("BodyDesc.zig");
const debug_draw = @import("debug_draw.zig");
const DebugDrawer = @import("DebugDrawer.zig");

/// A body's identity in a `Simulation`. Its own tag, so a body handle and an app's entity handle
/// (`SlotHandle(.entity)`) cannot be passed for one another, nor a 3D body's for a 2D one's.
pub const BodyHandle = utils.SlotHandle(.body_2d);
/// Which bodies a simulation's queries and casts may find, by this simulation's handles.
pub const QueryFilter = query_filter.QueryFilter(BodyHandle);

/// A 2D physics simulation: bodies with shapes, the contacts between them, and the step that moves them.
/// Positions and sizes are world units, y up; angles are radians, counterclockwise; times are seconds.
///
/// **One call by default, two phases when the caller needs a say.** `step(dt)` is `predictContacts`,
/// then `solve`. A caller with a rule of its own — a door that lets one team through, a platform
/// that ignores a body for a moment — calls the phases itself and clears `Contact.enabled` on the
/// contacts it wants ignored before `solve`. The common rules are data instead: `Kind`, `sensor`,
/// `one_way` and the layer masks.
///
/// **Bodies turn.** A dynamic body turns about its center of mass — its collider's center — by its
/// `angular_velocity`, which contacts, forces and impulses applied off that center change against its
/// inertia; `fixed_rotation` keeps one upright. A kinematic body turns by its `angular_velocity` as the
/// app's instruction, and what stands on it is carried round, since a contact measures each body's
/// velocity where they meet.
///
/// **The simulation keeps its own copy of each body's position and shape**, and the app writes positions
/// in (`setTransform`) each frame from whatever owns them. `User` is what comes back with a contact
/// or a hit — usually the app's entity handle — so the app needs no reverse map.
pub fn Simulation(comptime User: type) type {
    return struct {
        const Self = @This();

        pub const Body = struct {
            collider: shapes.Collider,
            position: Vec2f,
            /// Radians, counterclockwise. Turns a box collider and the collider's offset.
            rotation: f32 = 0,
            /// Which layers this body is on.
            layer: Layers = .{ .bits = 1 },
            /// Which layers this body collides with. Two bodies collide only when each one's mask has
            /// a bit of the other's layer — symmetric, so neither body's settings can force a contact
            /// on the other.
            mask: Layers = .all,
            /// Who moves it. Static by default, which is all a simulation used only for detection needs.
            kind: Kind = .static,
            /// World units per second: what `step` will move the body's center of mass by — its
            /// collider's center. Integrated with gravity and contacts for a dynamic body, as-is for a
            /// kinematic one. `moveAndSlide` zeroes it — see there.
            velocity: Vec2f = .{ .x = 0, .y = 0 },
            /// Multiplies `Simulation.gravity` for this body. 0 floats.
            gravity_scale: f32 = 1,
            /// Fraction of velocity lost per second, applied as `1 / (1 + damping·dt)` so it is stable
            /// at any step.
            linear_damping: f32 = 0,
            /// Radians per second, counterclockwise, about the center of mass: what `step` turns the body
            /// by. A kinematic body's is the app's instruction; a dynamic body's is changed by contacts,
            /// torques and impulses applied off its center.
            angular_velocity: f32 = 0,
            /// Fraction of angular velocity lost per second, applied as `linear_damping` is.
            angular_damping: f32 = 0,
            /// Never turned: contacts, forces and its `angular_velocity` leave its rotation as it is —
            /// a character, a crate that must stay upright. A dynamic body's only.
            fixed_rotation: bool = false,
            /// What `applyForce` and `applyTorque` have added since the last step, applied through the
            /// next and then cleared: world units·mass per second squared, and the same times a world
            /// unit.
            force: Vec2f = .{ .x = 0, .y = 0 },
            torque: f32 = 0,
            /// Reports contacts but is never pushed and never pushes. Pickups, triggers, hazards.
            sensor: bool = false,
            /// Blocks only from its top side — local +y, so it turns with the body — and only what is
            /// arriving from above. A platform a player jumps up through and lands on.
            one_way: bool = false,
            user: User,

            fn inverseMass(self: Body) f32 {
                if (self.kind != .dynamic) return 0;
                const mass = self.collider.density * self.collider.area();
                return if (mass > 0) 1 / mass else 0;
            }

            /// One over its moment of inertia about its center of mass: 0 for a body that is not turned
            /// by what touches it — static, kinematic, or `fixed_rotation`.
            fn inverseInertia(self: Body) f32 {
                if (self.kind != .dynamic or self.fixed_rotation) return 0;
                const inertia = self.collider.density * self.collider.area() * self.collider.inertiaPerMass();
                return if (inertia > 0) 1 / inertia else 0;
            }

            /// Its center of mass in the world: the collider's center, offset from `position` in the
            /// body's turned frame. What it turns about.
            fn centerOfMass(self: Body) Vec2f {
                // Most colliders sit on their body: no turn to work out.
                if (self.collider.offset.x == 0 and self.collider.offset.y == 0) return self.position;
                return Vector.add(self.position, math.rotate(self.collider.offset, self.rotation));
            }

            /// How fast the point `anchor` from its center of mass moves: its velocity plus its spin
            /// carrying that point round.
            fn velocityAt(self: Body, anchor: Vec2f) Vec2f {
                return .{ .x = self.velocity.x - self.angular_velocity * anchor.y, .y = self.velocity.y + self.angular_velocity * anchor.x };
            }

            /// How far any point of it can travel in `horizon` seconds: its speed, and its spin carrying
            /// its farthest point round — what a speculative contact and its bounds must reach.
            fn reachWithin(self: Body, horizon: f32) f32 {
                return (Vector.length(self.velocity) + @abs(self.angular_velocity) * self.collider.maxExtent()) * horizon;
            }

            /// Local +y in the world: the side a one-way body blocks from.
            fn up(self: Body) Vec2f {
                return math.rotate(.{ .x = 0, .y = 1 }, self.rotation);
            }

            /// Its collider where it is: what the narrow phase, the queries, the casts and the debug
            /// view test.
            pub fn placed(self: Body) shapes.Placed {
                return .place(self.collider, self.position, self.rotation);
            }

            /// Whether this body and `other` collide by their layers: each one's mask has a bit of the
            /// other's layer — symmetric, so neither's settings can force a contact on the other.
            /// `within` narrows this body's mask further, for a move that asks to be blocked by less.
            fn collidesWith(self: Body, other: Body, within: Layers) bool {
                return other.layer.overlaps(.{ .bits = self.mask.bits & within.bits }) and self.layer.overlaps(other.mask);
            }

            /// Whether a surface of this one-way body facing along unit `normal` is its top: within
            /// about 45° of its up (`one_way_cos`), the only side it blocks from.
            fn isTopFace(self: Body, normal: Vec2f) bool {
                return dot(normal, self.up()) >= one_way_cos;
            }
        };

        const Bodies = utils.SlotMap(.body_2d, Body);

        /// Two bodies that overlap, with `a` the lower handle index.
        pub const Contact = struct {
            a: BodyHandle,
            b: BodyHandle,
            /// `a`'s and `b`'s `user` values, copied, so an app handling a contact need not look the
            /// bodies back up.
            users: [2]User,
            /// Unit vector from `a` toward `b`.
            normal: Vec2f,
            /// How far apart they must move along `normal` to separate. From `findContacts` always
            /// positive — touching is not a contact. From `predictContacts` it may be zero or negative:
            /// the gap of a speculative contact.
            depth: f32,
            /// Where they meet, in the world, each with its own depth: one for a circle, up to two for
            /// two boxes face to face (`Manifold`). Where a spark goes, and where a push lands off a
            /// body's center.
            points: @FieldType(narrow.Manifold, "points"),
            /// Cleared by the caller between `predictContacts` and `solve` to have this contact
            /// ignored. `solve` clears it too, on a one-way contact it lets through, so the caller can
            /// see which.
            enabled: bool = true,

            /// Whether the pair actually overlaps, rather than being a speculative contact — close
            /// enough that it could meet within the step. An app reacting to touches filters on this.
            pub fn isTouching(self: Contact) bool {
                return self.depth > 0;
            }

            /// The other side of a contact `user` is one side of, or `null` for a contact not
            /// involving it: what an app asks of every contact to learn what its player touched.
            pub fn other(self: Contact, user: User) ?User {
                if (isSameUser(User, self.users[0], user)) return self.users[1];
                if (isSameUser(User, self.users[1], user)) return self.users[0];
                return null;
            }
        };

        /// What `moveAndSlide` reports.
        pub const Slide = struct {
            /// The velocity left after sliding: the part into anything that blocked has been removed,
            /// so a player landing gets its downward speed zeroed for free.
            velocity: Vec2f,
            /// How far the body actually moved.
            moved: Vec2f,
            /// Blocked by a surface facing up within `SlideOptions.floor_max_angle`.
            on_floor: bool = false,
            on_wall: bool = false,
            on_ceiling: bool = false,
            /// The velocity of the floor stood on, for riding a moving platform. Zero when not
            /// `on_floor`.
            floor_velocity: Vec2f = .{ .x = 0, .y = 0 },
            /// Everything that blocked, valid until the next `moveAndSlide`. One entry per body per
            /// sub-step it blocked in.
            hits: []const SlideHit,
        };

        /// One body a `moveAndSlide` ran into.
        pub const SlideHit = struct {
            body: BodyHandle,
            user: User,
            /// The surface's normal, pointing out of it toward the moving body.
            normal: Vec2f,
        };

        pub const SlideOptions = struct {
            /// How steep a surface may be and still count as floor, in radians from straight up.
            floor_max_angle: f32 = std.math.pi / 4.0,
            /// Fall through one-way bodies this move — a player pressing down to drop off a platform.
            pass_one_way: bool = false,
            /// Which layers block the move. The body's own `mask` is also applied.
            mask: Layers = .all,
        };

        allocator: std.mem.Allocator,
        bodies: Bodies,
        /// World units per second squared. Down, at a rate that reads as Earth when a unit is a meter;
        /// an app whose unit is a tile will want its own.
        gravity: Vec2f = .{ .x = 0, .y = -9.8 },
        /// **The accuracy knob.** `solve` splits each step into this many sub-steps, each integrating
        /// and solving every contact again. More holds tall stacks firmer and resolves fast chains more
        /// exactly; cost is the constraint work times this, while detection still runs once a step.
        substeps: u32 = 4,
        /// Solver passes per sub-step, the second accuracy knob. A chain of contacts needs about one
        /// pass per link to carry an answer from one end to the other, more when masses differ — a
        /// heavy box landing on a light ball resting on the floor: one pass pushes the ball down and
        /// barely slows the box, the floor then stops the ball, and the box keeps most of its speed,
        /// sinking into the ball. Two is the least that holds that case. Sub-steps and passes multiply.
        solver_iterations: u32 = 2,
        /// Penetration the solver leaves alone, so a resting body keeps a contact (and its friction)
        /// rather than being pushed clear and falling back every step — the jitter this exists to stop.
        slop: f32 = 0.005,
        /// How much of a penetration beyond `slop` each sub-step pushes out, as a fraction. Soft, so a
        /// deep overlap is resolved over a few sub-steps rather than with one violent shove.
        push_rate: f32 = 0.2,
        /// The fastest a penetration is pushed out, in world units per second — the cap that stops a
        /// body found deep inside another from leaving at an absurd speed.
        max_push_speed: f32 = 3,
        /// The slowest approach that bounces, in world units per second: anything slower lands dead
        /// whatever its restitution, so a body settling does not hop for ever. Scales with the speeds a world sees; Box2D's is 1 m/s.
        restitution_threshold: f32 = 0.5,
        /// Extra reach for speculative contacts beyond what bodies can close in a step, so two bodies
        /// resting exactly touching — gap zero, no overlap — are still constrained.
        speculative_margin: f32 = 0.02,
        /// Per-query scratch, kept for its capacity. Parallel: entry `i` of each describes one body.
        placed: std.ArrayList(shapes.Placed) = .empty,
        bounds: std.ArrayList(math.AABB2f) = .empty,
        /// Each static box's internal faces — flush against another static box — found from this
        /// query's static pairs. See `markInternalFaces`.
        internal: std.ArrayList(narrow.Faces) = .empty,
        handles: std.ArrayList(BodyHandle) = .empty,
        /// The broad phase, which carries its sort order between calls; see `broad.SweepAndPrune`.
        broad_phase: broad.SweepAndPrune = .{},
        pairs: std.ArrayList(broad.Pair) = .empty,
        contacts: std.ArrayList(Contact) = .empty,
        /// `solve`'s per-contact working state, and `moveAndSlide`'s hits. Scratch, like the above.
        solver: std.ArrayList(SolverContact) = .empty,
        hits: std.ArrayList(SlideHit) = .empty,

        const SolverContact = struct {
            a: *Body,
            b: *Body,
            normal: Vec2f,
            friction: f32,
            restitution: f32,
            /// Each body's, worked out once when the contact is built.
            inverse_mass_a: f32,
            inverse_mass_b: f32,
            inverse_inertia_a: f32,
            inverse_inertia_b: f32,
            /// Each body's center of mass and rotation when the contact was detected, which its points'
            /// anchors are carried from.
            a_center: Vec2f,
            b_center: Vec2f,
            a_rotation: f32,
            b_rotation: f32,
            points: utils.BoundedArray(SolverPoint, 2),
            /// How far `b` has moved from `a` since detection, center against center, and each body's
            /// turn since as its cosine and sine: what every point's separation is measured from,
            /// worked out once per pass over the contacts (`refresh`) rather than once per point.
            moved: Vec2f = .{ .x = 0, .y = 0 },
            turn_a: Vec2f = .{ .x = 1, .y = 0 },
            turn_b: Vec2f = .{ .x = 1, .y = 0 },
            /// For two points, how a push at each moves the pair along the normal at both — the
            /// matrix both normal impulses are solved against together (`solveBlock`); `null` for one
            /// point, or two so close together that the matrix tells them apart badly.
            block: ?Block = null,

            /// `[k11 k12; k12 k22]`: the relative normal speed at each point a unit impulse at either
            /// gives — the inverse of the points' joint mass.
            const Block = struct {
                k11: f32,
                k12: f32,
                k22: f32,
            };

            /// `moved` and the turns as the bodies are now. Before each pass over the contacts: the
            /// bodies move only between passes.
            fn refresh(c: *SolverContact) void {
                c.moved = sub(sub(c.b.centerOfMass(), c.b_center), sub(c.a.centerOfMass(), c.a_center));
                const turn_a = c.a.rotation - c.a_rotation;
                const turn_b = c.b.rotation - c.b_rotation;
                c.turn_a = .{ .x = @cos(turn_a), .y = @sin(turn_a) };
                c.turn_b = .{ .x = @cos(turn_b), .y = @sin(turn_b) };
            }

            /// The separation at `point` as of the last `refresh`: the anchors carried with their
            /// bodies — moved and turned since detection — measured along the normal, from the detected
            /// separation. No re-detection between sub-steps; exact while nothing turns, and close while
            /// the turn within a step is small (Box2D v3's anchors).
            fn currentSeparation(c: SolverContact, point: SolverPoint) f32 {
                const anchor_a = turnBy(point.anchor_a, c.turn_a);
                const anchor_b = turnBy(point.anchor_b, c.turn_b);
                const turned = sub(sub(anchor_b, point.anchor_b), sub(anchor_a, point.anchor_a));
                return point.separation + dot(Vector.add(c.moved, turned), c.normal);
            }

            /// `v` turned by the angle whose cosine and sine `turn` holds.
            fn turnBy(v: Vec2f, turn: Vec2f) Vec2f {
                return .{ .x = v.x * turn.x - v.y * turn.y, .y = v.x * turn.y + v.y * turn.x };
            }

            /// How fast `b` moves away from `a` at `point`.
            fn relativeVelocity(c: SolverContact, point: SolverPoint) Vec2f {
                return sub(c.b.velocityAt(point.anchor_b), c.a.velocityAt(point.anchor_a));
            }

            /// `impulse` at `point`, from `a` into `b`: each body's velocity by its mass, and its spin by
            /// its inertia and the lever the point gives.
            fn applyImpulse(c: *SolverContact, point: SolverPoint, impulse: Vec2f) void {
                c.a.velocity = sub(c.a.velocity, scale(impulse, c.inverse_mass_a));
                c.a.angular_velocity -= c.inverse_inertia_a * cross(point.anchor_a, impulse);
                c.b.velocity = Vector.add(c.b.velocity, scale(impulse, c.inverse_mass_b));
                c.b.angular_velocity += c.inverse_inertia_b * cross(point.anchor_b, impulse);
            }

            /// The block of two points: each one's inverse mass along the normal, and what a push at one
            /// does at the other, through the bodies' masses and the turn it gives them. `null` when
            /// the two are so near that one push looks like the other (Box2D's condition bound), where
            /// solving them one at a time is the stable answer.
            fn findBlock(c: SolverContact) ?Block {
                if (c.points.len != 2) return null;
                const p1 = c.points.constSlice()[0];
                const p2 = c.points.constSlice()[1];
                const a1 = cross(p1.anchor_a, c.normal);
                const b1 = cross(p1.anchor_b, c.normal);
                const a2 = cross(p2.anchor_a, c.normal);
                const b2 = cross(p2.anchor_b, c.normal);
                const masses = c.inverse_mass_a + c.inverse_mass_b;
                const block: Block = .{
                    .k11 = masses + c.inverse_inertia_a * a1 * a1 + c.inverse_inertia_b * b1 * b1,
                    .k12 = masses + c.inverse_inertia_a * a1 * a2 + c.inverse_inertia_b * b1 * b2,
                    .k22 = masses + c.inverse_inertia_a * a2 * a2 + c.inverse_inertia_b * b2 * b2,
                };
                const determinant = block.k11 * block.k22 - block.k12 * block.k12;
                if (block.k11 * block.k11 >= max_block_condition * determinant) return null;
                return block;
            }

            /// Both points' normal impulses at once, each pair's total kept at zero or more and each
            /// point's speed at its `targets` or more where its impulse is zero: the four cases of
            /// that small complementarity problem, tried in turn — both pushing, either alone,
            /// neither — the first that holds taken (Box2D's block solver). Solving the two in turn
            /// instead lets the first always have its say first, and a stack leans the way it favors.
            fn solveBlock(c: *SolverContact, block: Block, targets: [2]f32) void {
                const points = c.points.slice();
                const accumulated = [2]f32{ points[0].normal_impulse, points[1].normal_impulse };
                const speed = [2]f32{
                    dot(c.relativeVelocity(points[0]), c.normal),
                    dot(c.relativeVelocity(points[1]), c.normal),
                };
                // What the speeds would be with no impulse at all, less the targets.
                const free = [2]f32{
                    speed[0] - targets[0] - (block.k11 * accumulated[0] + block.k12 * accumulated[1]),
                    speed[1] - targets[1] - (block.k12 * accumulated[0] + block.k22 * accumulated[1]),
                };
                const determinant = block.k11 * block.k22 - block.k12 * block.k12;
                const both = [2]f32{
                    -(block.k22 * free[0] - block.k12 * free[1]) / determinant,
                    -(block.k11 * free[1] - block.k12 * free[0]) / determinant,
                };
                const first = -free[0] / block.k11;
                const second = -free[1] / block.k22;
                const total: [2]f32 = if (both[0] >= 0 and both[1] >= 0)
                    both
                else if (first >= 0 and block.k12 * first + free[1] >= 0)
                    .{ first, 0 }
                else if (second >= 0 and block.k12 * second + free[0] >= 0)
                    .{ 0, second }
                else if (free[0] >= 0 and free[1] >= 0)
                    .{ 0, 0 }
                else
                    return;
                for (points, total, accumulated) |*point, now, before| {
                    c.applyImpulse(point.*, scale(c.normal, now - before));
                    point.normal_impulse = now;
                    point.max_normal_impulse = @max(point.max_normal_impulse, now);
                }
            }

            /// The mass the pair moves with at a point, along unit `direction`: one over both bodies'
            /// inverse masses plus each one's inverse inertia times the square of the lever the point
            /// gives along it. 0 for a pair that cannot move there.
            fn massAlong(c: SolverContact, anchor_a: Vec2f, anchor_b: Vec2f, direction: Vec2f) f32 {
                const lever_a = cross(anchor_a, direction);
                const lever_b = cross(anchor_b, direction);
                const inverse = c.inverse_mass_a + c.inverse_mass_b + c.inverse_inertia_a * lever_a * lever_a + c.inverse_inertia_b * lever_b * lever_b;
                return if (inverse > 0) 1 / inverse else 0;
            }
        };

        /// One point of a contact, as the solver works it.
        const SolverPoint = struct {
            /// From each body's center of mass to the point at detection, in the world: where its
            /// impulses act and its velocity is measured.
            anchor_a: Vec2f,
            anchor_b: Vec2f,
            /// The detected gap here: positive apart (speculative), negative overlapping. `-depth`.
            separation: f32,
            /// The mass the point moves with along the normal and along the surface: both bodies'
            /// masses, and their inertias against the turn a push there gives.
            normal_mass: f32,
            tangent_mass: f32,
            /// The fastest the pair approached here during the step — the most negative relative normal
            /// speed, at detection and as each sub-step starts: the speed it hit at, short of one
            /// sub-step's gravity, which restitution bounces. Not the speed at detection alone, a step before the hit,
            /// which misses that step's gravity and makes every bounce a little low.
            approach: f32,
            /// Accumulated over the whole step, so each sub-step starts from the last one's answer
            /// (warm starting) rather than from zero.
            normal_impulse: f32 = 0,
            tangent_impulse: f32 = 0,
            /// The largest `normal_impulse` reached during the step: whether the point pushed at all,
            /// which the relax pass can wind the final total back to zero after.
            max_normal_impulse: f32 = 0,
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator, .bodies = .init(allocator) };
        }

        pub fn deinit(self: *Self) void {
            self.bodies.deinit();
            self.placed.deinit(self.allocator);
            self.bounds.deinit(self.allocator);
            self.internal.deinit(self.allocator);
            self.handles.deinit(self.allocator);
            self.broad_phase.deinit(self.allocator);
            self.pairs.deinit(self.allocator);
            self.contacts.deinit(self.allocator);
            self.solver.deinit(self.allocator);
            self.hits.deinit(self.allocator);
        }

        /// What `add` and `addFromDesc` refuse: out of memory, a static body given an angular velocity,
        /// which never moves, and a dynamic body with no mass, which nothing could move.
        pub const AddError = std.mem.Allocator.Error || error{ StaticBodyTurning, DynamicBodyMassless };

        /// What `moveAndSlide` refuses: out of memory, a removed body, and one not kinematic.
        pub const SlideError = std.mem.Allocator.Error || error{ BodyHandleStale, BodyNotKinematic };

        pub fn add(self: *Self, body: Body) AddError!BodyHandle {
            if (body.kind == .static and body.angular_velocity != 0) return error.StaticBodyTurning;
            if (body.kind == .dynamic and !(body.collider.density > 0)) return error.DynamicBodyMassless;
            return self.bodies.create(body);
        }

        /// A body from its authored description, placed where its entity is and scaled as it is — the
        /// collider through `Collider.scaled`. The scale is applied here, once: a body keeps the shape
        /// it was made with, and `setTransform` moves and turns it without rescaling.
        /// Refused as `add` refuses.
        pub fn addFromDesc(self: *Self, desc: BodyDesc, position: Vec2f, rotation: f32, entity_scale: Vec2f, user: User) AddError!BodyHandle {
            var body: Body = .{ .collider = desc.collider, .position = position, .rotation = rotation, .user = user };
            inline for (@typeInfo(BodyDesc).@"struct".field_names) |name| @field(body, name) = @field(desc, name);
            body.collider = desc.collider.scaled(entity_scale);
            return self.add(body);
        }

        /// A stale handle is logged and ignored, like `SlotMap.destroy`: this is a cleanup path.
        pub fn remove(self: *Self, handle: BodyHandle) void {
            self.bodies.destroy(handle);
        }

        /// The body a handle names, or `null` once it is removed.
        pub fn get(self: *Self, handle: BodyHandle) ?*Body {
            return self.bodies.get(handle);
        }

        /// `get` through a `*const Simulation`.
        pub fn constGet(self: *const Self, handle: BodyHandle) ?*const Body {
            return self.bodies.get(handle);
        }

        /// Draw the simulation as it stands, and the touching `contacts` the last step returned, through
        /// `drawer` — the interface physics declares for it, which whoever owns a renderer fills. See
        /// `debug_draw.zig`.
        pub fn drawDebug(self: *const Self, contacts: []const Contact, drawer: DebugDrawer, style: debug_draw.DebugStyle) DebugDrawer.Error!void {
            try debug_draw.draw(User, self, contacts, drawer, style);
        }

        /// Every body, in handle-slot order — what a debug view draws, or a save of a running simulation
        /// walks.
        pub fn iterator(self: *const Self) BodyIterator {
            return self.bodies.constIterator();
        }

        pub const BodyIterator = Bodies.ConstIterator;

        pub fn count(self: *const Self) u32 {
            return self.bodies.count();
        }

        /// Move a body to where its owner now is. Takes a `Transform2D` because that is what an app's
        /// sprites already hold; only the position's xy and the rotation are used — a quad's scale is
        /// its drawn size, not the collider's, and the entity's own scale was applied when the body was
        /// made (`addFromDesc`).
        pub fn setTransform(self: *Self, handle: BodyHandle, transform: math.Transform2D) void {
            const body = self.get(handle) orelse return;
            body.position = .{ .x = transform.position.x, .y = transform.position.y };
            body.rotation = transform.rotation;
        }

        /// Push a dynamic body by `force` through the next step — at the world point `at`, or its center
        /// of mass for `null`, where off the center it also turns the body by the torque that gives.
        /// Forces add up until the step applies them, then are cleared: call it each frame for a steady
        /// push. Mass times world units per second squared. Nothing for another kind, or a removed body.
        pub fn applyForce(self: *Self, handle: BodyHandle, force: Vec2f, at: ?Vec2f) void {
            const body = self.get(handle) orelse return;
            if (body.kind != .dynamic) return;
            body.force = Vector.add(body.force, force);
            if (at) |point| body.torque += cross(sub(point, body.centerOfMass()), force);
        }

        /// Turn a dynamic body by `torque` through the next step, added up with `applyForce`'s.
        pub fn applyTorque(self: *Self, handle: BodyHandle, torque: f32) void {
            const body = self.get(handle) orelse return;
            if (body.kind != .dynamic) return;
            body.torque += torque;
        }

        /// Change a dynamic body's velocity at once by `impulse` over its mass — at the world point
        /// `at`, or its center of mass for `null`, where off the center it also changes its spin: a hit,
        /// a kick, an explosion's shove. Nothing for another kind, or a removed body.
        pub fn applyLinearImpulse(self: *Self, handle: BodyHandle, impulse: Vec2f, at: ?Vec2f) void {
            const body = self.get(handle) orelse return;
            body.velocity = Vector.add(body.velocity, scale(impulse, body.inverseMass()));
            if (at) |point| body.angular_velocity += body.inverseInertia() * cross(sub(point, body.centerOfMass()), impulse);
        }

        /// Change a dynamic body's spin at once by `impulse` over its inertia.
        pub fn applyAngularImpulse(self: *Self, handle: BodyHandle, impulse: f32) void {
            const body = self.get(handle) orelse return;
            body.angular_velocity += impulse * body.inverseInertia();
        }

        /// Every overlapping pair of bodies whose layers allow it, sorted by `(a, b)` handle index.
        /// Valid until the next call; the simulation reuses the storage. Detection only: overlaps, never
        /// near misses — what an app asking "what touches what" wants.
        ///
        /// Recomputed from scratch each call rather than tracked across calls, so there is no
        /// begin/stay/end bookkeeping to go stale when a body is moved by hand. An app that wants
        /// "started touching" events diffs two calls' results — the sort order is what makes that a
        /// linear merge.
        pub fn findContacts(self: *Self) std.mem.Allocator.Error![]Contact {
            return self.gatherContacts(0);
        }

        /// The contacts `solve` works on for a step of `dt`: every overlap, **plus every pair close
        /// enough to touch within the step** — a *speculative* contact, with a negative `depth` (the
        /// gap). Sensors report only true overlaps: a coin is collected when touched, not a step
        /// early. Same order and lifetime as `findContacts`.
        ///
        /// A speculative contact lets the solver close a gap exactly and no further within the step,
        /// so a push reaches the far end of a chain of touching crates in the same step, and a fast
        /// body does not pass through a thin wall between two steps.
        pub fn predictContacts(self: *Self, dt: f32) std.mem.Allocator.Error![]Contact {
            return self.gatherContacts(dt);
        }

        /// `horizon` 0 is plain detection; otherwise bounds and margins grow by how far each body can
        /// move in `horizon` seconds, plus `speculative_margin`.
        fn gatherContacts(self: *Self, horizon: f32) ![]Contact {
            try self.placeAll(horizon);
            try self.broad_phase.findPairs(self.allocator, self.bounds.items, &self.pairs);
            self.markInternalFaces();

            self.contacts.clearRetainingCapacity();
            for (self.pairs.items) |pair| {
                const a = self.bodies.get(self.handles.items[pair.a]).?;
                const b = self.bodies.get(self.handles.items[pair.b]).?;
                if (!a.collidesWith(b.*, .all)) continue;
                const margin: f32 = if (horizon == 0 or a.sensor or b.sensor)
                    0
                else
                    self.speculative_margin + a.reachWithin(horizon) + b.reachWithin(horizon);
                const manifold = narrow.measureSeparationCulled(
                    self.placed.items[pair.a],
                    self.placed.items[pair.b],
                    margin,
                    self.internal.items[pair.a],
                    self.internal.items[pair.b],
                ) orelse continue;
                if (margin == 0 and manifold.depth <= 0) continue;
                try self.contacts.append(self.allocator, .{
                    .a = self.handles.items[pair.a],
                    .b = self.handles.items[pair.b],
                    .users = .{ a.user, b.user },
                    .normal = manifold.normal,
                    .depth = manifold.depth,
                    .points = manifold.points,
                });
            }
            return self.contacts.items;
        }

        /// Mark the faces two static boxes share, so no contact comes through them — the side of the
        /// next tile that a body sliding over a seam would otherwise snag on (`src/engine/CLAUDE.md`,
        /// internal faces). A face is internal when another static box of the same orientation has the
        /// opposite face in the same plane and covers its whole span; the narrow phase then never
        /// reports a normal through it (`narrow.measureSeparationCulled`).
        ///
        /// Found from the static–static pairs the broad phase already reports — it is inclusive on
        /// touching edges, so flush neighbors are always a pair — so it needs no index of its own,
        /// and a static body moved by hand is re-examined on the next query with no dirty tracking.
        fn markInternalFaces(self: *Self) void {
            @memset(self.internal.items, 0);
            for (self.pairs.items) |pair| {
                const a = self.bodies.get(self.handles.items[pair.a]).?;
                const b = self.bodies.get(self.handles.items[pair.b]).?;
                if (a.kind != .static or b.kind != .static) continue;
                const placed_a = self.placed.items[pair.a];
                const placed_b = self.placed.items[pair.b];
                if (placed_a != .box or placed_b != .box) continue;
                self.internal.items[pair.a] |= coveredFaces(placed_a, placed_b, self.slop);
                self.internal.items[pair.b] |= coveredFaces(placed_b, placed_a, self.slop);
            }
        }

        /// The faces of `box_shape` that `neighbor` covers: same orientation, the opposite face in
        /// the same plane (within `tolerance`), and spanning at least the whole face.
        fn coveredFaces(box_shape: shapes.Placed, neighbor: shapes.Placed, tolerance: f32) narrow.Faces {
            const box = box_shape.box;
            const other = neighbor.box;
            // Same orientation, up to a quarter turn: each of `box`'s axes is parallel to one of
            // `other`'s.
            if (@abs(dot(box.axes[0], other.axes[0])) < 0.9999 and @abs(dot(box.axes[0], other.axes[1])) < 0.9999) return 0;
            const half = [2]f32{ box.half_extents.x, box.half_extents.y };
            const between = sub(other.center, box.center);
            var faces: narrow.Faces = 0;
            for (0..2) |axis_index| {
                const axis = box.axes[axis_index];
                const across = box.axes[1 - axis_index];
                const reach_along = other.reachAlong(axis);
                const reach_across = other.reachAlong(across);
                const along = dot(between, axis);
                if (@abs(@abs(along) - (half[axis_index] + reach_along)) > tolerance) continue;
                if (@abs(dot(between, across)) + half[1 - axis_index] > reach_across + tolerance) continue;
                faces |= @as(narrow.Faces, 1) << @intCast(axis_index * 2 + @intFromBool(along < 0));
            }
            return faces;
        }

        /// Advance the simulation by `dt` seconds: `predictContacts`, then `solve`. Returns this step's
        /// contacts — sensors, speculative pairs and one-way passes included; `Contact.isTouching`
        /// tells the overlaps apart — valid until the next call.
        pub fn step(self: *Self, dt: f32) std.mem.Allocator.Error![]Contact {
            const contacts = try self.predictContacts(dt);
            try self.solve(contacts, dt);
            return contacts;
        }

        /// Move dynamic bodies through `dt`, in `substeps` sub-steps, honoring `contacts`.
        ///
        /// Each sub-step of `h = dt / substeps`:
        /// 1. **gravity and damping** into velocity;
        /// 2. **warm start**: re-apply the impulses the last sub-step settled on, so a stack converges
        ///    across sub-steps instead of restarting from zero each time;
        /// 3. **solve** every contact (sequential impulses): a speculative contact may close its gap
        ///    and no more (`vₙ ≥ −s/h`); a penetrating one is pushed out softly, at `push_rate` of the
        ///    depth beyond `slop` per sub-step, capped at `max_push_speed`; friction is bounded by the
        ///    normal impulse (Coulomb);
        /// 4. **integrate positions**, semi-implicit Euler, dynamic bodies only;
        /// 5. **relax**: solve again without the push-out term, so pushing a body out of an overlap
        ///    moves it without leaving that speed in its velocity — otherwise every correction is a
        ///    small bounce, and resting piles jitter.
        ///
        /// Then: **restitution** against the speed each point hit at — the fastest it approached in the
        /// step — for every point that pushed, in a few passes, a face's two points together; and
        /// the **static wins** pass (below). The separation at every moment is the detected one plus how
        /// far the pair has moved apart along the normal — exact without rotation, so contacts are
        /// detected once per step however many sub-steps there are.
        ///
        /// **Static wins.** Contacts with a static body are solved *after* all the others, in every
        /// pass, so the static body's answer is the last word; and a final pass corrects static
        /// contacts' penetration *fully*, down to `slop`. A dynamic body squeezed between a kinematic
        /// body and a static one ends out of the static one — squeezed, never pushed through the floor.
        ///
        /// Skips sensors, disabled contacts and pairs with no dynamic body. A one-way contact the
        /// other body is not landing on is skipped and has `enabled` cleared, so the caller can tell.
        /// Within each group contacts keep the order given, so the same simulation gives bit-identical
        /// results.
        pub fn solve(self: *Self, contacts: []Contact, dt: f32) std.mem.Allocator.Error!void {
            self.solver.clearRetainingCapacity();
            try self.solver.ensureTotalCapacity(self.allocator, contacts.len);
            // Two passes over the contacts, so those with a static body land at the end — see above.
            for ([_]bool{ false, true }) |static_group| for (contacts) |*contact| {
                if (!contact.enabled) continue;
                const a = self.get(contact.a) orelse continue;
                const b = self.get(contact.b) orelse continue;
                if ((a.kind == .static or b.kind == .static) != static_group) continue;
                if (a.sensor or b.sensor) continue;
                const inverse_a = a.inverseMass();
                const inverse_b = b.inverseMass();
                if (inverse_a + inverse_b == 0) continue;
                if (!oneWayAllows(a.*, b.*, contact.normal, contact.depth, dt, self.slop)) {
                    contact.enabled = false;
                    continue;
                }
                var c: SolverContact = .{
                    .a = a,
                    .b = b,
                    .normal = contact.normal,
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
                };
                const tangent = Vec2f{ .x = -contact.normal.y, .y = contact.normal.x };
                for (contact.points.constSlice()) |point| {
                    const anchor_a = sub(point.position, c.a_center);
                    const anchor_b = sub(point.position, c.b_center);
                    var solver_point: SolverPoint = .{
                        .anchor_a = anchor_a,
                        .anchor_b = anchor_b,
                        .separation = -point.depth,
                        .normal_mass = c.massAlong(anchor_a, anchor_b, contact.normal),
                        .tangent_mass = c.massAlong(anchor_a, anchor_b, tangent),
                        .approach = 0,
                    };
                    solver_point.approach = dot(c.relativeVelocity(solver_point), contact.normal);
                    c.points.append(solver_point) catch unreachable;
                }
                c.block = c.findBlock();
                self.solver.appendAssumeCapacity(c);
            };

            const substeps = @max(self.substeps, 1);
            const h = dt / @as(f32, @floatFromInt(substeps));
            for (0..substeps) |_| {
                // How fast each point is approaching as the sub-step starts, before its gravity: the
                // sub-step a contact first closes in sees the speed it hits at, short of one sub-step's
                // gravity, while a body at rest — stopped by the last sub-step — reads nothing, however
                // strong the gravity or coarse the sub-steps.
                for (self.solver.items) |*c| {
                    for (c.points.slice()) |*point| point.approach = @min(point.approach, dot(c.relativeVelocity(point.*), c.normal));
                }

                var it = self.bodies.iterator();
                while (it.next()) |entry| {
                    const body = entry.value;
                    if (body.kind != .dynamic) continue;
                    const pushed = scale(body.force, body.inverseMass());
                    body.velocity = Vector.add(body.velocity, scale(Vector.add(scale(self.gravity, body.gravity_scale), pushed), h));
                    body.velocity = scale(body.velocity, 1 / (1 + body.linear_damping * h));
                    body.angular_velocity += body.torque * body.inverseInertia() * h;
                    body.angular_velocity *= 1 / (1 + body.angular_damping * h);
                }

                for (self.solver.items) |*c| {
                    const tangent = Vec2f{ .x = -c.normal.y, .y = c.normal.x };
                    for (c.points.constSlice()) |point| {
                        c.applyImpulse(point, Vector.add(scale(c.normal, point.normal_impulse), scale(tangent, point.tangent_impulse)));
                    }
                }

                for (0..@max(self.solver_iterations, 1)) |_| self.solveContacts(h, true);

                // Kinematic bodies too: their velocities are the app's instruction for this step. Each
                // turns about its center of mass, which moves by its velocity; a body that does not turn
                // moves its position by exactly that.
                it = self.bodies.iterator();
                while (it.next()) |entry| {
                    const body = entry.value;
                    if (body.kind == .static) continue;
                    const center = Vector.add(body.centerOfMass(), scale(body.velocity, h));
                    if (!body.fixed_rotation) body.rotation += body.angular_velocity * h;
                    body.position = sub(center, math.rotate(body.collider.offset, body.rotation));
                }

                self.solveContacts(h, false);
            }

            // Forces push through one step; an app pushing steadily applies them again each frame.
            var it = self.bodies.iterator();
            while (it.next()) |entry| {
                entry.value.force = .{ .x = 0, .y = 0 };
                entry.value.torque = 0;
            }

            // Restitution at the end, against the speed each point hit at: bouncing inside the
            // sub-steps would re-bounce off the speed the previous sub-step's bounce produced. Only off
            // a real approach and only where the contact pushed at some point in the step — a
            // speculative contact that never closed did not hit anything. Several passes, as the
            // contacts' are, so a face's points and a box landing across two tiles are bounced alike
            // and it leaves flat; in one, the first point's push spins it and robs the rest.
            for (0..restitution_passes) |_| for (self.solver.items) |*c| {
                if (c.restitution == 0) continue;
                for (c.points.slice()) |*point| {
                    if (!self.bounces(point.*)) continue;
                    const normal_speed = dot(c.relativeVelocity(point.*), c.normal);
                    const total = @max(point.normal_impulse + (-c.restitution * point.approach - normal_speed) * point.normal_mass, 0);
                    c.applyImpulse(point.*, scale(c.normal, total - point.normal_impulse));
                    point.normal_impulse = total;
                }
            };

            // Static wins, for positions: one last pass over the static contacts — the tail of the
            // list — removing *all* penetration beyond `slop` at the deepest point, by moving the
            // bodies along the normal. The soft push-out leaves some each step by design, and a
            // kinematic body pressing a dynamic one into a wall would otherwise leave part of its push
            // inside the wall every step.
            for (self.solver.items) |*c| {
                if (c.a.kind != .static and c.b.kind != .static) continue;
                c.refresh();
                var deepest: f32 = std.math.inf(f32);
                for (c.points.constSlice()) |point| deepest = @min(deepest, c.currentSeparation(point));
                const penetration = -deepest - self.slop;
                if (penetration <= 0) continue;
                const push = penetration / (c.inverse_mass_a + c.inverse_mass_b);
                c.a.position = sub(c.a.position, scale(c.normal, push * c.inverse_mass_a));
                c.b.position = Vector.add(c.b.position, scale(c.normal, push * c.inverse_mass_b));
            }
        }

        /// One pass of sequential impulses over every constraint, for a sub-step of `h`: each point's
        /// normal, then each point's friction. `bias` adds the soft push-out for penetration; the relax
        /// pass runs without it.
        fn solveContacts(self: *Self, h: f32, bias: bool) void {
            for (self.solver.items) |*c| {
                c.refresh();
                var targets: [2]f32 = undefined;
                for (c.points.constSlice(), 0..) |point, index| {
                    const s = c.currentSeparation(point);
                    // The slowest the pair may approach (negative) or the speed it must separate at.
                    targets[index] = if (s > 0)
                        -s / h
                    else if (bias)
                        @min(self.push_rate * @max(-s - self.slop, 0) / h, self.max_push_speed)
                    else
                        0;
                }
                if (c.block) |block| c.solveBlock(block, targets) else for (c.points.slice(), 0..) |*point, index| {
                    // Accumulate, and clamp the total — not each delta — at zero, so a later pass can
                    // take back what an earlier one over-applied, but contacts never pull.
                    const normal_speed = dot(c.relativeVelocity(point.*), c.normal);
                    const total = @max(point.normal_impulse + (targets[index] - normal_speed) * point.normal_mass, 0);
                    c.applyImpulse(point.*, scale(c.normal, total - point.normal_impulse));
                    point.normal_impulse = total;
                    point.max_normal_impulse = @max(point.max_normal_impulse, total);
                }

                // Friction along the surface, bounded by each point's normal impulse (Coulomb's cone).
                const tangent = Vec2f{ .x = -c.normal.y, .y = c.normal.x };
                for (c.points.slice()) |*point| {
                    const tangent_speed = dot(c.relativeVelocity(point.*), tangent);
                    const limit = c.friction * point.normal_impulse;
                    const friction = std.math.clamp(point.tangent_impulse - tangent_speed * point.tangent_mass, -limit, limit);
                    c.applyImpulse(point.*, scale(tangent, friction - point.tangent_impulse));
                    point.tangent_impulse = friction;
                }
            }
        }

        /// How badly two points may tell a push at one from a push at the other before they are solved one
        /// at a time instead of together: Box2D's bound on the block's condition number.
        const max_block_condition: f32 = 1000;

        /// Restitution's passes over the contacts: enough for a box's face, and a box across a tile
        /// seam — two contacts, four points — to come out of them bounced evenly.
        const restitution_passes = 4;

        /// Whether `point` bounces: it pushed during the step, off an approach faster than
        /// `restitution_threshold`.
        fn bounces(self: *const Self, point: SolverPoint) bool {
            return point.max_normal_impulse > 0 and point.approach < -self.restitution_threshold;
        }

        /// Whether a contact between `a` and `b` (normal from `a` to `b`) should block, given one-way
        /// bodies. Always true when neither is one-way. Otherwise the other body must be on the
        /// platform's top side, not moving up through it, and penetrating no deeper than this step's
        /// fall explains — a body that rose halfway through and then started falling is still
        /// *inside*, and snapping it up onto the top would be a teleport.
        fn oneWayAllows(a: Body, b: Body, normal: Vec2f, depth: f32, dt: f32, slop: f32) bool {
            if (!a.one_way and !b.one_way) return true;
            if (a.one_way and b.one_way) return false;
            const platform = if (a.one_way) a else b;
            const other = if (a.one_way) b else a;
            // From the platform toward the other body.
            const outward = if (a.one_way) normal else scale(normal, -1);
            if (!platform.isTopFace(outward)) return false;
            const rising = dot(sub(other.velocity, platform.velocity), platform.up());
            if (rising > 0) return false;
            return depth <= -rising * dt + one_way_tolerance_slops * slop;
        }

        /// How close to the platform's up a contact normal must be for a one-way body to block: about
        /// 45°, so a body clipping a platform's end from the side passes rather than being shoved up.
        const one_way_cos: f32 = 0.7;

        /// Penetration beyond this step's fall that a one-way body still treats as "arrived from
        /// above", in slops. A resting body sits about one slop deep and gravity adds a little each
        /// step; four leaves room for both without letting through anything that is truly inside.
        const one_way_tolerance_slops: f32 = 4;

        /// Move a body by `velocity · dt`, sliding along whatever blocks it — the character
        /// controller. Meant for kinematic bodies; a dynamic body is moved by `step`, and this is
        /// `error.BodyNotKinematic` for one.
        ///
        /// **Sub-stepped, then pushed out.** The motion is split into steps no longer than half the
        /// body's smallest extent, so nothing — however thin — can be stepped over: the body's center
        /// never crosses a surface within one sub-step. After each, it is pushed out of everything it
        /// overlaps along the contact normal, and the part of the remaining motion and velocity going
        /// into that surface is removed. That is the slide.
        ///
        /// **Dynamic bodies block like anything else, and are pushed only by velocity.** Walking or
        /// jumping into one from the side or below hands it the mover's speed along the contact
        /// normal; the next `step` moves it, and its contacts — the floor under a crate — can refuse
        /// what goes into them. Standing on one never pushes it. Sensors are ignored. One-way bodies
        /// block only from above, as in `solve`, unless `options.pass_one_way`.
        ///
        /// **Leaves the body's `velocity` at zero.** The motion has happened; a non-zero velocity would
        /// have `step` move the body a second time, and have the solver treat it as an infinite mass
        /// still traveling, driving whatever it just landed on into what is beneath. The mover's
        /// effect on dynamic bodies is the push hand-off above, and nothing else.
        ///
        /// Visits every body per sub-step: cheap for a level, not for a simulation of thousands.
        /// `error.BodyHandleStale` when `handle` names no body.
        pub fn moveAndSlide(self: *Self, handle: BodyHandle, velocity: Vec2f, dt: f32, options: SlideOptions) SlideError!Slide {
            const body = self.get(handle) orelse return error.BodyHandleStale;
            if (body.kind != .kinematic) return error.BodyNotKinematic;
            self.hits.clearRetainingCapacity();

            const start = body.position;
            var remaining = scale(velocity, dt);
            var out_velocity = velocity;
            var slide: Slide = .{ .velocity = velocity, .moved = .{ .x = 0, .y = 0 }, .hits = &.{} };
            const floor_cos = @cos(options.floor_max_angle);
            const max_step = @max(body.collider.minExtent() * 0.5, 1e-4);

            const total = @sqrt(dot(remaining, remaining));
            const steps: u32 = @max(1, @as(u32, @intFromFloat(@ceil(total / max_step))));
            for (0..steps) |index| {
                // What is left, spread over the steps left — so motion removed by a slide is not
                // re-added by later steps.
                const step_motion = scale(remaining, 1 / @as(f32, @floatFromInt(steps - index)));
                body.position = Vector.add(body.position, step_motion);
                remaining = sub(remaining, step_motion);

                var it = self.bodies.iterator();
                while (it.next()) |entry| {
                    if (entry.handle.index == handle.index) continue;
                    const other = entry.value;
                    if (other.sensor) continue;
                    if (!body.collidesWith(other.*, options.mask)) continue;
                    const mine = body.placed();
                    const theirs = other.placed();
                    // Normal from this body toward the other.
                    const manifold = narrow.collide(mine, theirs) orelse continue;
                    if (other.one_way) {
                        if (options.pass_one_way) continue;
                        const outward = scale(manifold.normal, -1);
                        if (!other.isTopFace(outward)) continue;
                        const falling = -dot(step_motion, other.up());
                        if (falling < 0 or manifold.depth > falling + one_way_tolerance_slops * self.slop) continue;
                    }

                    // Everything solid blocks, dynamic bodies included: the mover is pushed out, never
                    // the other body. A dynamic body is pushed only by velocity, below.
                    body.position = sub(body.position, scale(manifold.normal, manifold.depth));
                    const surface = scale(manifold.normal, -1);

                    // Walked or jumped into from the side or below: hand it the mover's speed along
                    // the normal for the next `step` to move it by — never its position, and never
                    // when standing on it (`src/engine/CLAUDE.md`, `moveAndSlide`).
                    const pushing = other.kind == .dynamic and surface.y < floor_cos;
                    if (pushing) {
                        const along = dot(velocity, manifold.normal);
                        const theirs_along = dot(other.velocity, manifold.normal);
                        if (along > theirs_along) other.velocity = Vector.add(other.velocity, scale(manifold.normal, along - theirs_along));
                    }
                    // Velocity is removed only by what cannot move: a body being pushed keeps the
                    // mover's speed into it, and position alone holds the mover back.
                    if (!pushing) {
                        const into_motion = dot(remaining, manifold.normal);
                        if (into_motion > 0) remaining = sub(remaining, scale(manifold.normal, into_motion));
                        const into_velocity = dot(out_velocity, manifold.normal);
                        if (into_velocity > 0) out_velocity = sub(out_velocity, scale(manifold.normal, into_velocity));
                    }

                    if (surface.y >= floor_cos) {
                        slide.on_floor = true;
                        slide.floor_velocity = other.velocity;
                    } else if (surface.y <= -floor_cos) {
                        slide.on_ceiling = true;
                    } else {
                        slide.on_wall = true;
                    }
                    try self.hits.append(self.allocator, .{ .body = entry.handle, .user = other.user, .normal = surface });
                }
            }

            slide.moved = sub(body.position, start);
            slide.velocity = out_velocity;
            slide.hits = self.hits.items;
            body.velocity = .{ .x = 0, .y = 0 };
            return slide;
        }

        /// Where a ray meets a body (`castRay`).
        pub const RayHit = struct {
            body: BodyHandle,
            user: User,
            /// Where it meets the body's surface.
            point: Vec2f,
            /// The surface's unit normal there, pointing back toward the ray's origin.
            normal: Vec2f,
            /// How far along the ray: 0 at its origin, 1 at the end of its translation.
            fraction: f32,
        };

        /// Where a cast shape meets a body (`castShape`, `castBody`).
        pub const ShapeHit = struct {
            body: BodyHandle,
            user: User,
            /// Where the shape's position is when it meets the body — as far as it can move.
            position: Vec2f,
            /// The surface's unit normal at the contact, pointing back toward the shape.
            normal: Vec2f,
            /// How far along the translation: 0 at its start, 1 at its end.
            fraction: f32,
        };

        /// The first body a ray from `origin` to `origin + translation` meets, of those `filter` admits:
        /// a line of sight, the ground below a foot, what a shot hits. A body the ray starts inside is
        /// met at 0, along its nearest way out. Two met at one fraction: the lower handle. A one-way
        /// body is met only on its top face, and never by a cast starting inside it — as for every
        /// cast here.
        pub fn castRay(self: *const Self, origin: Vec2f, translation: Vec2f, filter: QueryFilter) ?RayHit {
            const found = self.findFirstHit(.init(.fromPoint(origin), translation), filter, null) orelse return null;
            return makeRayHit(found, origin, translation);
        }

        /// Append to `hits` every body the ray meets, nearest first — ties in handle order — of those
        /// `filter` admits: what a piercing shot passes through. `allocator` is the one `hits` was
        /// built with.
        pub fn castRayAll(self: *const Self, allocator: std.mem.Allocator, origin: Vec2f, translation: Vec2f, filter: QueryFilter, hits: *std.ArrayList(RayHit)) std.mem.Allocator.Error!void {
            const first = hits.items.len;
            const ray = Sweep.init(.fromPoint(origin), translation);
            var it = self.bodies.constIterator();
            while (it.next()) |entry| {
                const found = castAgainst(ray, filter, null, entry) orelse continue;
                try hits.append(allocator, makeRayHit(found, origin, translation));
            }
            // Stable, so equal fractions keep the iterator's handle order.
            std.mem.sort(RayHit, hits.items[first..], {}, struct {
                fn nearer(_: void, a: RayHit, b: RayHit) bool {
                    return a.fraction < b.fraction;
                }
            }.nearer);
        }

        /// The first body `collider`, at `position` turned by `rotation`, meets when moved by
        /// `translation`, of those `filter` admits: whether something fits through a gap, where a
        /// thrown thing lands. Exact for motion without turning (`casts.zig`). A body the shape starts
        /// overlapping is met at 0, along the way out.
        pub fn castShape(self: *const Self, collider: shapes.Collider, position: Vec2f, rotation: f32, translation: Vec2f, filter: QueryFilter) ?ShapeHit {
            const found = self.findFirstHit(.init(shapes.Placed.place(collider, position, rotation), translation), filter, null) orelse return null;
            return makeShapeHit(found, position, translation);
        }

        /// `castShape` with a body's own shape from where it is, meeting only what the body collides
        /// with — its layer and mask both ways, as a contact needs — and never itself: how far it can
        /// move before something stops it, a character's look before it leaps. `error.BodyHandleStale`
        /// when `handle` names no body.
        pub fn castBody(self: *const Self, handle: BodyHandle, translation: Vec2f, filter: QueryFilter) error{BodyHandleStale}!?ShapeHit {
            const body = self.bodies.get(handle) orelse return error.BodyHandleStale;
            const mover = body.placed();
            const found = self.findFirstHit(.init(mover, translation), filter, .{ .handle = handle, .body = body.* }) orelse return null;
            return makeShapeHit(found, body.position, translation);
        }

        /// Append to `hits` every body whose bounds overlap `rect`, of those `filter` admits, in handle
        /// order. Bounds, not shapes: a coarse query, for a trigger area or "what is near".
        pub fn queryAabb(self: *const Self, allocator: std.mem.Allocator, rect: math.AABB2f, filter: QueryFilter, hits: *std.ArrayList(BodyHandle)) std.mem.Allocator.Error!void {
            var it = self.bodies.constIterator();
            while (it.next()) |entry| {
                const body = entry.value;
                if (!filter.admits(entry.handle, body.layer, body.sensor)) continue;
                const bounds = body.placed().bounds();
                if (!bounds.overlaps(rect)) continue;
                try hits.append(allocator, entry.handle);
            }
        }

        /// Append to `hits` every body containing `point`, of those `filter` admits, in handle order.
        /// What an editor's click-to-select or a game's mouse picking wants; ordering by depth is the
        /// caller's, since the simulation has no notion of draw order.
        /// `allocator` is the one `hits` was built with, which need not be the simulation's.
        pub fn queryPoint(self: *const Self, allocator: std.mem.Allocator, point: Vec2f, filter: QueryFilter, hits: *std.ArrayList(BodyHandle)) std.mem.Allocator.Error!void {
            var it = self.bodies.constIterator();
            while (it.next()) |entry| {
                const body = entry.value;
                if (!filter.admits(entry.handle, body.layer, body.sensor)) continue;
                if (!body.placed().containsPoint(point)) continue;
                try hits.append(allocator, entry.handle);
            }
        }

        /// The body a cast is made as, by `castBody`: itself excluded, and its layers applied.
        const Caster = struct { handle: BodyHandle, body: Body };

        const BodyCast = struct { handle: BodyHandle, user: User, cast: casts.Cast };

        /// A shape and its motion, with the box it covers on the way: what nothing outside of can be
        /// met, checked before the exact cast.
        const Sweep = struct {
            mover: shapes.Placed,
            translation: Vec2f,
            covered: math.AABB2f,

            fn init(mover: shapes.Placed, translation: Vec2f) Sweep {
                const start = mover.bounds();
                return .{ .mover = mover, .translation = translation, .covered = .{
                    .min = .{ .x = start.min.x + @min(translation.x, 0), .y = start.min.y + @min(translation.y, 0) },
                    .max = .{ .x = start.max.x + @max(translation.x, 0), .y = start.max.y + @max(translation.y, 0) },
                } };
            }
        };

        /// The earliest hit over every body, the lower handle on a tie. Every body, in handle order,
        /// behind a bounds check against the swept box (`src/engine/CLAUDE.md`, casts).
        fn findFirstHit(self: *const Self, sweep: Sweep, filter: QueryFilter, caster: ?Caster) ?BodyCast {
            var best: ?BodyCast = null;
            var it = self.bodies.constIterator();
            while (it.next()) |entry| {
                const found = castAgainst(sweep, filter, caster, entry) orelse continue;
                if (best == null or found.cast.fraction < best.?.cast.fraction) best = found;
            }
            return best;
        }

        /// A sweep cast against one body, if the filter and the caster's layers let it be met.
        fn castAgainst(sweep: Sweep, filter: QueryFilter, caster: ?Caster, entry: Bodies.ConstEntry) ?BodyCast {
            const mover = sweep.mover;
            const other = entry.value;
            if (!filter.admits(entry.handle, other.layer, other.sensor)) return null;
            if (caster) |as| {
                if (as.handle.eql(entry.handle)) return null;
                if (!as.body.collidesWith(other.*, .all)) return null;
            }
            const theirs = other.placed();
            if (!theirs.bounds().overlaps(sweep.covered)) return null;
            const hit = casts.cast(mover, sweep.translation, theirs) orelse return null;
            // A one-way body is met only from above, arriving at its top — `moveAndSlide`'s rule. Not
            // when starting inside it, which is a body on its way up through.
            if (other.one_way) {
                if (!other.isTopFace(hit.normal)) return null;
                if (narrow.collide(mover, theirs) != null) return null;
            }
            return .{ .handle = entry.handle, .user = other.user, .cast = hit };
        }

        fn makeRayHit(found: BodyCast, origin: Vec2f, translation: Vec2f) RayHit {
            return .{
                .body = found.handle,
                .user = found.user,
                .point = Vector.add(origin, scale(translation, found.cast.fraction)),
                .normal = found.cast.normal,
                .fraction = found.cast.fraction,
            };
        }

        fn makeShapeHit(found: BodyCast, position: Vec2f, translation: Vec2f) ShapeHit {
            return .{
                .body = found.handle,
                .user = found.user,
                .position = Vector.add(position, scale(translation, found.cast.fraction)),
                .normal = found.cast.normal,
                .fraction = found.cast.fraction,
            };
        }

        /// Resolve every live body to world space, once, into the parallel scratch lists. Slot order,
        /// which is handle-index order — what makes the broad phase's index pairs handle-ordered.
        fn placeAll(self: *Self, horizon: f32) !void {
            self.placed.clearRetainingCapacity();
            self.bounds.clearRetainingCapacity();
            self.handles.clearRetainingCapacity();
            const live = self.bodies.count();
            try self.internal.resize(self.allocator, live);
            try self.placed.ensureTotalCapacity(self.allocator, live);
            try self.bounds.ensureTotalCapacity(self.allocator, live);
            try self.handles.ensureTotalCapacity(self.allocator, live);

            var it = self.bodies.constIterator();
            while (it.next()) |entry| {
                const placed = entry.value.placed();
                self.placed.appendAssumeCapacity(placed);
                var bounds = placed.bounds();
                if (horizon > 0) {
                    // Wide enough to meet anything this body could reach within the step, so the
                    // broad phase hands the narrow phase every speculative pair.
                    const reach = self.speculative_margin + entry.value.reachWithin(horizon);
                    bounds.min = .{ .x = bounds.min.x - reach, .y = bounds.min.y - reach };
                    bounds.max = .{ .x = bounds.max.x + reach, .y = bounds.max.y + reach };
                }
                self.bounds.appendAssumeCapacity(bounds);
                self.handles.appendAssumeCapacity(entry.handle);
            }
        }
    };
}

const fixtures = @import("fixtures.zig");
const TestSimulation = fixtures.TestSimulation;

fn circleBody(x: f32, y: f32, radius: f32, user: u32) TestSimulation.Body {
    return fixtures.withUser(fixtures.circle(x, y, radius, .static), user);
}

test "overlapping bodies are reported once, lower handle first, with their users" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();

    const a = try simulation.add(circleBody(0, 0, 1, 10));
    _ = try simulation.add(circleBody(10, 0, 1, 20)); // far from both
    const c = try simulation.add(circleBody(1.5, 0, 1, 30));

    const contacts = try simulation.findContacts();
    try std.testing.expectEqual(@as(usize, 1), contacts.len);
    try std.testing.expect(contacts[0].a.eql(a));
    try std.testing.expect(contacts[0].b.eql(c));
    try std.testing.expectEqual([2]u32{ 10, 30 }, contacts[0].users);
    try std.testing.expectApproxEqAbs(@as(f32, 1), contacts[0].normal.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), contacts[0].depth, 1e-6);
}

test "a body from a description carries every authored field, and its placement and user" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();

    // Every field away from its default, so a field `addFromDesc` forgot shows up as the default.
    const desc = BodyDesc{
        .collider = .{ .shape = .{ .box = .{ .size = .{ .x = 4, .y = 1 } } } },
        .kind = .kinematic,
        .sensor = true,
        .one_way = true,
        .layer = .{ .bits = 4 },
        .mask = .{ .bits = 6 },
        .gravity_scale = 0.5,
        .linear_damping = 3,
        .angular_velocity = 2,
        .angular_damping = 0.5,
        .fixed_rotation = true,
    };
    const body = simulation.get(try simulation.addFromDesc(desc, .{ .x = 1, .y = -2 }, 0.25, .{ .x = 1, .y = 1 }, 77)).?;
    inline for (@typeInfo(BodyDesc).@"struct".field_names) |name| {
        try std.testing.expectEqualDeep(@field(desc, name), @field(body.*, name));
    }
    try std.testing.expectEqual(Vec2f{ .x = 1, .y = -2 }, body.position);
    try std.testing.expectEqual(@as(f32, 0.25), body.rotation);
    try std.testing.expectEqual(@as(u32, 77), body.user);

    // A scaled entity's body has its collider scaled — the description itself is untouched.
    const big = simulation.get(try simulation.addFromDesc(desc, .{ .x = 0, .y = 0 }, 0, .{ .x = 2, .y = -1 }, 78)).?;
    try std.testing.expectEqual(Vec2f{ .x = 8, .y = 1 }, big.collider.shape.box.size);
    try std.testing.expectEqual(Vec2f{ .x = 4, .y = 1 }, desc.collider.shape.box.size);
}

test "a kinematic body turns by its angular velocity, however many sub-steps a step has" {
    for ([_]u32{ 1, 4, 8 }) |substeps| {
        var simulation = TestSimulation.init(std.testing.allocator);
        defer simulation.deinit();
        simulation.substeps = substeps;
        const desc = BodyDesc{ .collider = .{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 0.5 } } } }, .kind = .kinematic, .angular_velocity = 3 };
        const saw = try simulation.addFromDesc(desc, .{ .x = 0, .y = 0 }, 0.5, .{ .x = 1, .y = 1 }, 1);
        _ = try simulation.step(0.1);
        // 0.5 to start, plus 3 rad/s for 0.1 s; the position is untouched.
        try std.testing.expectApproxEqAbs(@as(f32, 0.8), simulation.get(saw).?.rotation, 1e-5);
        try std.testing.expectEqual(Vec2f{ .x = 0, .y = 0 }, simulation.get(saw).?.position);
    }
}

test "a static body may not turn, and a dynamic one starts with the spin it is given" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    const collider: shapes.Collider = .{ .shape = .{ .circle = .{ .radius = 1 } } };
    try std.testing.expectError(error.StaticBodyTurning, simulation.addFromDesc(.{ .collider = collider, .angular_velocity = 1 }, .{ .x = 0, .y = 0 }, 0, .{ .x = 1, .y = 1 }, 1));
    try std.testing.expectEqual(@as(u32, 0), simulation.count());
    const spinning = try simulation.addFromDesc(.{ .collider = collider, .kind = .dynamic, .angular_velocity = 2 }, .{ .x = 0, .y = 0 }, 0, .{ .x = 1, .y = 1 }, 1);
    simulation.gravity = .{ .x = 0, .y = 0 };
    _ = try simulation.step(0.25);
    // Free, it keeps its spin and turns by it: 2 rad/s for a quarter second, about its unmoving center.
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), simulation.get(spinning).?.rotation, 1e-6);
    try std.testing.expectEqual(@as(f32, 2), simulation.get(spinning).?.angular_velocity);
}

test "a dynamic body with no mass is refused, by add and from a description alike" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    // No density, or a negative one: nothing could move it, and its inverse mass would divide by zero.
    for ([_]f32{ 0, -1 }) |density| {
        const collider: shapes.Collider = .{ .shape = .{ .circle = .{ .radius = 1 } }, .density = density };
        try std.testing.expectError(error.DynamicBodyMassless, simulation.add(.{ .collider = collider, .kind = .dynamic, .position = .{ .x = 0, .y = 0 }, .user = 1 }));
        try std.testing.expectError(error.DynamicBodyMassless, simulation.addFromDesc(.{ .collider = collider, .kind = .dynamic }, .{ .x = 0, .y = 0 }, 0, .{ .x = 1, .y = 1 }, 1));
        // A static or kinematic body has no mass to want.
        _ = try simulation.add(.{ .collider = collider, .kind = .kinematic, .position = .{ .x = 0, .y = 0 }, .user = 1 });
    }
    try std.testing.expectEqual(@as(u32, 2), simulation.count());
}

test "a contact's other side is the user it does not name, either way round" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try simulation.add(circleBody(0, 0, 1, 10));
    _ = try simulation.add(circleBody(1.5, 0, 1, 20));
    const contacts = try simulation.findContacts();
    try std.testing.expectEqual(@as(usize, 1), contacts.len);
    try std.testing.expectEqual(@as(?u32, 20), contacts[0].other(10));
    try std.testing.expectEqual(@as(?u32, 10), contacts[0].other(20));
    try std.testing.expectEqual(@as(?u32, null), contacts[0].other(30));
}

test "a description placed is where the body made from it collides" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    const desc = BodyDesc{ .collider = .{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 1 } } }, .offset = .{ .x = 0.5, .y = 0 } } };
    const position = Vec2f{ .x = 3, .y = -1 };
    const entity_scale = Vec2f{ .x = -2, .y = 1.5 };
    const handle = try simulation.addFromDesc(desc, position, 0.3, entity_scale, 7);
    const body = simulation.get(handle).?;
    try std.testing.expectEqual(body.placed(), desc.placeAt(position, 0.3, entity_scale));
}

test "layers filter symmetrically" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();

    var player = circleBody(0, 0, 1, 1);
    player.layer = .{ .bits = 0b01 };
    var ghost = circleBody(0.5, 0, 1, 2);
    ghost.layer = .{ .bits = 0b10 };
    // The ghost ignores players; the player would collide with anything. Neither side alone can force
    // a contact, so there is none.
    ghost.mask = .{ .bits = 0b10 };
    _ = try simulation.add(player);
    const ghost_handle = try simulation.add(ghost);
    try std.testing.expectEqual(@as(usize, 0), (try simulation.findContacts()).len);

    simulation.get(ghost_handle).?.mask = .{ .bits = 0b01 };
    try std.testing.expectEqual(@as(usize, 1), (try simulation.findContacts()).len);
}

test "a moved or removed body stops colliding, and its stale handle misses" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();

    const a = try simulation.add(circleBody(0, 0, 1, 1));
    const b = try simulation.add(circleBody(1, 0, 1, 2));
    try std.testing.expectEqual(@as(usize, 1), (try simulation.findContacts()).len);

    simulation.setTransform(b, .{ .position = .{ .x = 5, .y = 0, .z = 0.7 }, .rotation = 0, .scale = .{ .x = 9, .y = 9 } });
    try std.testing.expectEqual(@as(usize, 0), (try simulation.findContacts()).len);
    // A transform's scale is the sprite's, not the collider's: a 9x sprite does not grow the circle
    // into `a`.
    try std.testing.expectEqual(@as(f32, 5), simulation.get(b).?.position.x);

    simulation.setTransform(b, .{ .position = .{ .x = 1, .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = 1, .y = 1 } });
    simulation.remove(a);
    try std.testing.expectEqual(@as(usize, 0), (try simulation.findContacts()).len);
    try std.testing.expectEqual(@as(?*TestSimulation.Body, null), simulation.get(a));
}

test "contacts come out in the same order however the bodies are arranged" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();

    // A row of overlapping circles, then the same bodies mirrored. Sweep order reverses; the reported
    // order must not.
    var handles: [6]BodyHandle = undefined;
    for (&handles, 0..) |*h, i| h.* = try simulation.add(circleBody(@floatFromInt(i), 0, 0.6, @intCast(i)));
    var first: [5][2]u32 = undefined;
    const before = try simulation.findContacts();
    try std.testing.expectEqual(@as(usize, 5), before.len);
    for (before, &first) |contact, *users| users.* = contact.users;

    for (handles, 0..) |h, i| simulation.setTransform(h, .{ .position = .{ .x = -@as(f32, @floatFromInt(i)), .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = 1, .y = 1 } });
    const after = try simulation.findContacts();
    try std.testing.expectEqual(@as(usize, 5), after.len);
    for (after, first) |contact, users| try std.testing.expectEqual(users, contact.users);
}

test "a point query finds the bodies containing the point, filtered by layer" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();

    const near = try simulation.add(circleBody(0, 0, 1, 1));
    var boxed: TestSimulation.Body = .{
        .collider = .{ .shape = .{ .box = .{ .size = .{ .x = 4, .y = 0.5 } } } },
        .position = .{ .x = 0, .y = 0 },
        .rotation = std.math.pi / 2.0,
        .layer = .{ .bits = 0b10 },
        .user = 2,
    };
    const upright = try simulation.add(boxed);
    boxed.position = .{ .x = 50, .y = 50 };
    _ = try simulation.add(boxed);

    var hits: std.ArrayList(BodyHandle) = .empty;
    defer hits.deinit(std.testing.allocator);
    try simulation.queryPoint(std.testing.allocator, .{ .x = 0, .y = 0.5 }, .{}, &hits);
    try std.testing.expectEqual(@as(usize, 2), hits.items.len);
    try std.testing.expect(hits.items[0].eql(near));
    try std.testing.expect(hits.items[1].eql(upright));

    hits.clearRetainingCapacity();
    try simulation.queryPoint(std.testing.allocator, .{ .x = 0, .y = 1.5 }, .{ .mask = .{ .bits = 0b01 } }, &hits);
    // Inside the upright box only, and that box is not on layer 0b01.
    try std.testing.expectEqual(@as(usize, 0), hits.items.len);
}

fn expectContactsMatchFreshSimulation(simulation: *TestSimulation) !void {
    // The same bodies in the same slot order, in a simulation that has never carried a sort order.
    var fresh = TestSimulation.init(std.testing.allocator);
    defer fresh.deinit();
    var it = simulation.bodies.constIterator();
    while (it.next()) |entry| _ = try fresh.add(entry.value.*);

    const carried = try simulation.findContacts();
    const expected = try fresh.findContacts();
    try std.testing.expectEqual(expected.len, carried.len);
    for (expected, carried) |want, got| {
        try std.testing.expectEqual(want.users, got.users);
        try std.testing.expectEqual(want.normal, got.normal);
        try std.testing.expectEqual(want.depth, got.depth);
    }
}

test "the carried sort order gives correct contacts through moves and through bodies coming and going" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    var prng: std.Random.DefaultPrng = .init(0xb0d1);
    const random = prng.random();
    var handles: [80]BodyHandle = undefined;
    for (&handles, 0..) |*handle, index| {
        handle.* = try simulation.add(circleBody(random.float(f32) * 6, random.float(f32) * 6, 0.3 + random.float(f32) * 0.4, @intCast(index)));
    }
    _ = try simulation.findContacts();

    for (0..30) |frame| {
        for (handles) |handle| {
            const body = simulation.get(handle) orelse continue;
            body.position.x += (random.float(f32) - 0.5) * 0.2;
            body.position.y += (random.float(f32) - 0.5) * 0.2;
        }
        // Every few frames, one body leaves and another arrives: the count is unchanged, so the carried
        // order is reused, but every slot after the removed one now holds a different body.
        if (frame % 5 == 4) {
            const victim = random.uintLessThan(usize, handles.len);
            simulation.remove(handles[victim]);
            handles[victim] = try simulation.add(circleBody(random.float(f32) * 6, random.float(f32) * 6, 0.5, 1000 + @as(u32, @intCast(frame))));
        }
        try expectContactsMatchFreshSimulation(&simulation);
    }
}
