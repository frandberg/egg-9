const std = @import("std");
const math = @import("math");
const shapes = @import("shapes.zig");
const narrow = @import("narrow.zig");
const broad = @import("broad.zig");
const entity_store = @import("../entities/entity_store.zig");

const Vec2f = math.Vec2f;
const Vector = math.Vector;
const sub = math.Vector.sub;
const dot = math.Vector.dot;
const scale = math.Vector.mulScalar;

/// Who moves a body.
pub const Kind = enum {
    /// Never moves. The level.
    static,
    /// Moved only by the game — `setTransform`, or `World.moveAndSlide` for a character. Pushes
    /// dynamic bodies and is never pushed: its mass is infinite by kind. A player is usually this,
    /// because physically correct motion feels wrong to play; the game owns its movement and asks
    /// the world what is in the way.
    kinematic,
    /// Moved by `World.step`: gravity, velocity, and contacts pushing it out. Crates, debris.
    dynamic,
};

/// A body's identity in a `World`. Distinct from `EntityHandle` though built the same way, so a body
/// handle and an entity handle cannot be passed for one another.
pub const BodyHandle = struct {
    index: u32,
    generation: u32,

    pub fn eql(lhs: BodyHandle, rhs: BodyHandle) bool {
        return lhs.index == rhs.index and lhs.generation == rhs.generation;
    }

    fn fromEntity(handle: entity_store.EntityHandle) BodyHandle {
        return .{ .index = handle.index, .generation = handle.generation };
    }

    fn toEntity(handle: BodyHandle) entity_store.EntityHandle {
        return .{ .index = handle.index, .generation = handle.generation };
    }
};

/// A 2D physics world: bodies with shapes, the contacts between them, and the step that moves them.
///
/// **One call by default, three phases when the game needs a say.** `step(dt)` is `integrate`, then
/// `findContacts`, then `resolve`. A game with a rule of its own — a door that lets one team through,
/// a platform that ignores a body for a moment — calls the phases itself and clears
/// `Contact.enabled` on the contacts it wants ignored before `resolve`. No callback per pair: the
/// rule is ordinary game code over an array, with all of the game's state in reach.
///
/// **Common rules are data, not hooks**: `Kind`, `sensor`, `one_way`, layer masks. They keep the
/// solver a plain loop.
///
/// **Bodies do not rotate under dynamics yet.** A dynamic body has linear velocity only; its rotation
/// is whatever the game sets. The narrow phase's one normal and depth per pair is exactly what that
/// needs — rotation needs contact *points*, inertia and warm starting, and comes with them.
///
/// **A subsystem-local store**, per the root `CLAUDE.md`'s principle: the world keeps its own copy of
/// each body's position and shape, and the game writes positions in (`setTransform`) each frame from
/// whatever owns them. A world reading an entity store directly would tie physics to one game's entity
/// layout; this way a body is a body whatever the game's entities look like. `User` is what the game
/// wants back with a contact — usually its `EntityHandle` — so it never needs a reverse map.
pub fn World(comptime User: type) type {
    return struct {
        const Self = @This();

        pub const Body = struct {
            collider: shapes.Collider,
            position: Vec2f,
            /// Radians, anticlockwise. Turns a box collider and the collider's offset.
            rotation: f32 = 0,
            /// Which layers this body is on, as bits.
            layer: u32 = 1,
            /// Which layers this body collides with. Two bodies collide only when each one's mask has
            /// a bit of the other's layer — symmetric, so neither body's settings can force a contact
            /// on the other.
            mask: u32 = std.math.maxInt(u32),
            /// Who moves it. Static by default, so a world used only for detection behaves as before.
            kind: Kind = .static,
            /// World units per second. Integrated for a dynamic body; for a kinematic one it is what
            /// `moveAndSlide` last moved it at, which is what it pushes dynamic bodies with.
            velocity: Vec2f = .{ .x = 0, .y = 0 },
            /// Multiplies `World.gravity` for this body. 0 floats.
            gravity_scale: f32 = 1,
            /// Fraction of velocity lost per second, applied as `1 / (1 + damping·dt)` so it is stable
            /// at any step.
            linear_damping: f32 = 0,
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

            /// Local +y in the world: the side a one-way body blocks from.
            fn up(self: Body) Vec2f {
                return .{ .x = -@sin(self.rotation), .y = @cos(self.rotation) };
            }
        };

        /// Two bodies that overlap, with `a` the lower handle index.
        pub const Contact = struct {
            a: BodyHandle,
            b: BodyHandle,
            /// `a`'s and `b`'s `user` values, copied, so a game handling a contact need not look the
            /// bodies back up.
            users: [2]User,
            /// Unit vector from `a` toward `b`.
            normal: Vec2f,
            /// How far apart they must move along `normal` to separate. Always positive — touching is
            /// not a contact.
            depth: f32,
            /// Cleared by the game between `findContacts` and `resolve` to have this contact ignored.
            /// `resolve` clears it too, on a one-way contact it lets through, so the game can see which.
            enabled: bool = true,
        };

        /// What `moveAndSlide` reports.
        pub const Slide = struct {
            /// The velocity left after sliding: the part into anything that blocked has been removed,
            /// so a player landing gets its downward speed zeroed for free.
            velocity: Vec2f,
            /// How far the body actually moved.
            moved: Vec2f,
            /// Blocked by a surface facing up within `Options.floor_max_angle`.
            on_floor: bool = false,
            on_wall: bool = false,
            on_ceiling: bool = false,
            /// The velocity of the floor stood on, for riding a moving platform. Zero when not
            /// `on_floor`.
            floor_velocity: Vec2f = .{ .x = 0, .y = 0 },
            /// Everything that blocked, valid until the next `moveAndSlide`. One entry per body per
            /// sub-step it blocked in.
            hits: []const Hit,
        };

        /// One body a `moveAndSlide` ran into.
        pub const Hit = struct {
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
            mask: u32 = std.math.maxInt(u32),
        };

        allocator: std.mem.Allocator,
        bodies: entity_store.EntityStore(Body),
        /// World units per second squared. Down, at a rate that reads as Earth when a unit is a metre;
        /// a game whose unit is a tile will want its own.
        gravity: Vec2f = .{ .x = 0, .y = -9.8 },
        /// Passes `resolve` makes over the contacts. More converges stacks better and costs linearly.
        solver_iterations: u32 = 8,
        /// Penetration `resolve` leaves alone, so a resting body keeps a contact (and its friction)
        /// rather than being pushed clear and falling back every step — the jitter this exists to stop.
        slop: f32 = 0.005,
        /// Fraction of the remaining penetration corrected per step. Below 1 so corrections from
        /// several contacts on one body do not overshoot.
        correction: f32 = 0.8,
        /// Per-query scratch, kept for its capacity. Parallel: entry `i` of each describes one body.
        placed: std.ArrayList(shapes.Placed) = .empty,
        bounds: std.ArrayList(math.AABB2f) = .empty,
        handles: std.ArrayList(BodyHandle) = .empty,
        /// The broad phase, which carries its sort order between calls; see `broad.SweepAndPrune`.
        broad_phase: broad.SweepAndPrune = .{},
        pairs: std.ArrayList(broad.Pair) = .empty,
        contacts: std.ArrayList(Contact) = .empty,
        /// `resolve`'s per-contact working state, and `moveAndSlide`'s hits. Scratch, like the above.
        solver: std.ArrayList(SolverContact) = .empty,
        hits: std.ArrayList(Hit) = .empty,

        const SolverContact = struct {
            a: *Body,
            b: *Body,
            /// Positions when the contact was detected, so the position passes can tell how much of
            /// `depth` is left.
            a_start: Vec2f,
            b_start: Vec2f,
            normal: Vec2f,
            depth: f32,
            /// 1 / (inverse mass a + inverse mass b): the effective mass along any direction, since
            /// nothing rotates.
            mass: f32,
            friction: f32,
            /// The normal velocity the solver aims for: the restitution bounce of the approach speed.
            target: f32,
            normal_impulse: f32 = 0,
            tangent_impulse: f32 = 0,
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator, .bodies = .init(allocator) };
        }

        pub fn deinit(self: *Self) void {
            self.bodies.deinit();
            self.placed.deinit(self.allocator);
            self.bounds.deinit(self.allocator);
            self.handles.deinit(self.allocator);
            self.broad_phase.deinit(self.allocator);
            self.pairs.deinit(self.allocator);
            self.contacts.deinit(self.allocator);
            self.solver.deinit(self.allocator);
            self.hits.deinit(self.allocator);
        }

        pub fn add(self: *Self, body: Body) !BodyHandle {
            return .fromEntity(try self.bodies.create(body));
        }

        /// A stale handle is logged and ignored, like `EntityStore.destroy`: this is a cleanup path.
        pub fn remove(self: *Self, handle: BodyHandle) void {
            self.bodies.destroy(handle.toEntity());
        }

        pub fn get(self: *Self, handle: BodyHandle) ?*Body {
            return self.bodies.get(handle.toEntity());
        }

        pub fn count(self: *const Self) u32 {
            return self.bodies.count();
        }

        /// Move a body to where its owner now is. Takes a `Transform2D` because that is what a game's
        /// sprites already hold; only the translation's xy and the rotation are used — scale is the
        /// sprite's visual size, not the collider's (see `shapes.Collider`).
        pub fn setTransform(self: *Self, handle: BodyHandle, transform: math.Transform2D) void {
            const body = self.get(handle) orelse return;
            body.position = .{ .x = transform.translation.x, .y = transform.translation.y };
            body.rotation = transform.rotation;
        }

        /// Every overlapping pair of bodies whose layers allow it, sorted by `(a, b)` handle index.
        /// Valid until the next call; the world reuses the storage.
        ///
        /// Recomputed from scratch each call rather than tracked across calls, so there is no
        /// begin/stay/end bookkeeping to go stale when a body is moved by hand. A game that wants
        /// "started touching" events diffs two calls' results — the sort order is what makes that a
        /// linear merge.
        pub fn findContacts(self: *Self) ![]Contact {
            try self.placeAll();
            try self.broad_phase.findPairs(self.allocator, self.bounds.items, &self.pairs);

            self.contacts.clearRetainingCapacity();
            for (self.pairs.items) |pair| {
                const a = self.bodies.get(self.handles.items[pair.a].toEntity()).?;
                const b = self.bodies.get(self.handles.items[pair.b].toEntity()).?;
                if (a.layer & b.mask == 0 or b.layer & a.mask == 0) continue;
                const manifold = narrow.collide(self.placed.items[pair.a], self.placed.items[pair.b]) orelse continue;
                try self.contacts.append(self.allocator, .{
                    .a = self.handles.items[pair.a],
                    .b = self.handles.items[pair.b],
                    .users = .{ a.user, b.user },
                    .normal = manifold.normal,
                    .depth = manifold.depth,
                });
            }
            return self.contacts.items;
        }

        /// Advance the world by `dt` seconds: `integrate`, `findContacts`, `resolve`. Returns this step's
        /// contacts — sensors and one-way passes included — valid until the next call.
        pub fn step(self: *Self, dt: f32) ![]Contact {
            self.integrate(dt);
            const contacts = try self.findContacts();
            try self.resolve(contacts, dt);
            return contacts;
        }

        /// Gravity, damping and velocity into position, for dynamic bodies only. Semi-implicit Euler:
        /// velocity first, then position from the new velocity, which is what keeps a resting stack
        /// from gaining energy.
        pub fn integrate(self: *Self, dt: f32) void {
            var it = self.bodies.iterator();
            while (it.next()) |entry| {
                const body = entry.entity;
                if (body.kind != .dynamic) continue;
                body.velocity = Vector.add(body.velocity, scale(self.gravity, body.gravity_scale * dt));
                body.velocity = scale(body.velocity, 1 / (1 + body.linear_damping * dt));
                body.position = Vector.add(body.position, scale(body.velocity, dt));
            }
        }

        /// Push apart every enabled contact with a dynamic body in it: sequential impulses on velocity
        /// (restitution, then Coulomb friction), then a positional correction for what penetration
        /// remains.
        ///
        /// **Static wins.** Contacts with a static body are solved *after* all the others, in every
        /// velocity and position pass. The solver works through contacts in order and the last
        /// correction to touch a body has the final word, so a dynamic body squeezed between a
        /// kinematic body and a static one ends each pass out of the static one; whatever overlap
        /// cannot be resolved stays with the kinematic body. Squeezed, never pushed through the floor.
        /// Within each group contacts keep the order given — handle order from `findContacts` — so the
        /// same world still gives bit-identical results.
        ///
        /// Skips sensors, disabled contacts and pairs with no dynamic body. A one-way contact the
        /// other body is not landing on is skipped and has `enabled` cleared, so the caller can tell.
        pub fn resolve(self: *Self, contacts: []Contact, dt: f32) !void {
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
                const approach = dot(sub(b.velocity, a.velocity), contact.normal);
                const restitution = @max(a.collider.restitution, b.collider.restitution);
                self.solver.appendAssumeCapacity(.{
                    .a = a,
                    .b = b,
                    .a_start = a.position,
                    .b_start = b.position,
                    .normal = contact.normal,
                    .depth = contact.depth,
                    .mass = 1 / (inverse_a + inverse_b),
                    .friction = @sqrt(a.collider.friction * b.collider.friction),
                    // Bounce only off a real approach. Below a small speed, resting contacts would
                    // otherwise bounce on the velocity gravity added this very step, and never settle.
                    .target = if (approach < -bounce_threshold) -restitution * approach else 0,
                });
            };

            for (0..self.solver_iterations) |_| {
                for (self.solver.items) |*c| {
                    const inverse_a = c.a.inverseMass();
                    const inverse_b = c.b.inverseMass();

                    // Normal: accumulate, and clamp the total — not each delta — at zero, so a later
                    // pass can take back what an earlier one over-applied, but contacts never pull.
                    const normal_speed = dot(sub(c.b.velocity, c.a.velocity), c.normal);
                    const total = @max(c.normal_impulse + (c.target - normal_speed) * c.mass, 0);
                    applyImpulse(c, scale(c.normal, total - c.normal_impulse), inverse_a, inverse_b);
                    c.normal_impulse = total;

                    // Friction along the surface, bounded by the normal impulse (Coulomb's cone).
                    const tangent = Vec2f{ .x = -c.normal.y, .y = c.normal.x };
                    const tangent_speed = dot(sub(c.b.velocity, c.a.velocity), tangent);
                    const limit = c.friction * c.normal_impulse;
                    const friction = std.math.clamp(c.tangent_impulse - tangent_speed * c.mass, -limit, limit);
                    applyImpulse(c, scale(tangent, friction - c.tangent_impulse), inverse_a, inverse_b);
                    c.tangent_impulse = friction;
                }
            }

            // Velocities alone leave whatever penetration there already was; these passes remove most
            // of it, leaving `slop` so the contact persists. See `correctPosition`.
            for (0..position_iterations) |_| {
                for (self.solver.items) |c| correctPosition(c, self.slop, self.correction);
            }
            // Static wins, for positions: one last pass over the static contacts — the tail of the
            // list — correcting *fully*, down to `slop`. The passes above take 80% of what is left,
            // so without this a kinematic body pressing a dynamic one into a wall leaves the rest of
            // its push inside the wall every frame. Leaving exactly `slop` also keeps that contact
            // alive for the next step's detection, which is what lets the wall answer again.
            for (self.solver.items) |c| {
                if (c.a.kind != .static and c.b.kind != .static) continue;
                correctPosition(c, self.slop, 1);
            }
        }

        /// Push a contact's pair apart by `factor` of the depth still left beyond `slop`, shared by
        /// inverse mass. The depth left is the detected one minus how far the pair has since moved
        /// apart along the normal — one pass against the detected depth corrects the bottom of a
        /// stack once and never again, and the stack visibly sinks under its own weight.
        fn correctPosition(c: SolverContact, slop: f32, factor: f32) void {
            const inverse_a = c.a.inverseMass();
            const inverse_b = c.b.inverseMass();
            const separated = dot(sub(sub(c.b.position, c.b_start), sub(c.a.position, c.a_start)), c.normal);
            const push = @max(c.depth - separated - slop, 0) * factor / (inverse_a + inverse_b);
            c.a.position = sub(c.a.position, scale(c.normal, push * inverse_a));
            c.b.position = Vector.add(c.b.position, scale(c.normal, push * inverse_b));
        }

        /// Approach speeds below this do not bounce. Gravity adds 0.16 per step at 60 Hz, so this sits
        /// above what resting contact sees and far below any real impact.
        const bounce_threshold: f32 = 0.5;

        /// Passes of positional correction. Each is cheap — no velocity, no friction — and three is
        /// enough for a stack of a few bodies to hold its height.
        const position_iterations = 3;

        fn applyImpulse(c: *SolverContact, impulse: Vec2f, inverse_a: f32, inverse_b: f32) void {
            c.a.velocity = sub(c.a.velocity, scale(impulse, inverse_a));
            c.b.velocity = Vector.add(c.b.velocity, scale(impulse, inverse_b));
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
            const up_dir = platform.up();
            if (dot(outward, up_dir) < one_way_cos) return false;
            const rising = dot(sub(other.velocity, platform.velocity), up_dir);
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
        /// `error.NotKinematic` for one.
        ///
        /// **Sub-stepped, then pushed out.** The motion is split into steps no longer than half the
        /// body's smallest extent, so nothing — however thin — can be stepped over: the body's centre
        /// never crosses a surface within one sub-step. After each, it is pushed out of everything it
        /// overlaps along the contact normal, and the part of the remaining motion and velocity going
        /// into that surface is removed. That is the slide. No shape casts; the narrow phase is reused.
        ///
        /// **Dynamic bodies block like anything else, and are pushed only by velocity.** Walking or
        /// jumping into one from the side or below hands it the mover's speed along the contact
        /// normal; the next `step` moves it, and its contacts — the floor under a crate — can refuse
        /// what goes into them. Standing on one never pushes it. This used to move the dynamic body's
        /// *position* out of the way and keep going, which drove a crate the player landed on into the
        /// floor every frame, squeezed between two infinite masses, until past half a tile the narrow
        /// phase said the shortest way out was down. Sensors are ignored. One-way bodies block only
        /// from above, as in `resolve`, unless `options.pass_one_way`.
        ///
        /// Sets the body's `velocity` to what it actually moved at, so a later `step` sees a kinematic
        /// body pushing with its real speed. Linear in the number of bodies per sub-step; a level-sized
        /// world is cheap, and a spatial index is the change when one is not.
        pub fn moveAndSlide(self: *Self, handle: BodyHandle, velocity: Vec2f, dt: f32, options: SlideOptions) !Slide {
            const body = self.get(handle) orelse return error.StaleBodyHandle;
            if (body.kind != .kinematic) return error.NotKinematic;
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
                    const other = entry.entity;
                    if (other.sensor) continue;
                    if (other.layer & body.mask & options.mask == 0 or body.layer & other.mask == 0) continue;
                    const mine = shapes.Placed.place(body.collider, body.position, body.rotation);
                    const theirs = shapes.Placed.place(other.collider, other.position, other.rotation);
                    // Normal from this body toward the other.
                    const manifold = narrow.collide(mine, theirs) orelse continue;
                    if (other.one_way) {
                        if (options.pass_one_way) continue;
                        const outward = scale(manifold.normal, -1);
                        if (dot(outward, other.up()) < one_way_cos) continue;
                        const falling = -dot(step_motion, other.up());
                        if (falling < 0 or manifold.depth > falling + one_way_tolerance_slops * self.slop) continue;
                    }

                    // Everything solid blocks, dynamic bodies included: the mover is pushed out, never
                    // the other body. A dynamic body is pushed only by velocity, below.
                    body.position = sub(body.position, scale(manifold.normal, manifold.depth));
                    const surface = scale(manifold.normal, -1);

                    // Walked or jumped into from the side or below: hand it the mover's speed along
                    // the normal, and let the next `step` move it, where its own contacts — the ground
                    // under it — can refuse what goes into them. Never when standing on it, and never
                    // by position: that is what drove crates through the floor.
                    if (other.kind == .dynamic and surface.y < floor_cos) {
                        const along = dot(velocity, manifold.normal);
                        const theirs_along = dot(other.velocity, manifold.normal);
                        if (along > theirs_along) other.velocity = Vector.add(other.velocity, scale(manifold.normal, along - theirs_along));
                    }
                    const into_motion = dot(remaining, manifold.normal);
                    if (into_motion > 0) remaining = sub(remaining, scale(manifold.normal, into_motion));
                    const into_velocity = dot(out_velocity, manifold.normal);
                    if (into_velocity > 0) out_velocity = sub(out_velocity, scale(manifold.normal, into_velocity));

                    if (surface.y >= floor_cos) {
                        slide.on_floor = true;
                        slide.floor_velocity = other.velocity;
                    } else if (surface.y <= -floor_cos) {
                        slide.on_ceiling = true;
                    } else {
                        slide.on_wall = true;
                    }
                    try self.hits.append(self.allocator, .{ .body = .fromEntity(entry.handle), .user = other.user, .normal = surface });
                }
            }

            slide.moved = sub(body.position, start);
            slide.velocity = out_velocity;
            slide.hits = self.hits.items;
            body.velocity = if (dt > 0) scale(slide.moved, 1 / dt) else .{ .x = 0, .y = 0 };
            return slide;
        }

        /// Append to `hits` every body whose bounds overlap `rect` and whose layer is in `mask`, in
        /// handle order. Bounds, not shapes: a coarse query, for a trigger area or "what is near".
        pub fn queryAabb(self: *Self, allocator: std.mem.Allocator, rect: math.AABB2f, mask: u32, hits: *std.ArrayList(BodyHandle)) !void {
            var it = self.bodies.constIterator();
            while (it.next()) |entry| {
                const body = entry.entity;
                if (body.layer & mask == 0) continue;
                const bounds = shapes.Placed.place(body.collider, body.position, body.rotation).bounds();
                if (bounds.min.x > rect.max.x or bounds.max.x < rect.min.x) continue;
                if (bounds.min.y > rect.max.y or bounds.max.y < rect.min.y) continue;
                try hits.append(allocator, .fromEntity(entry.handle));
            }
        }

        /// Append to `hits` every body containing `point` whose layer is in `mask`, in handle order.
        /// What an editor's click-to-select or a game's mouse picking wants; ordering by depth is the
        /// caller's, since the world has no notion of draw order.
        /// `allocator` is the one `hits` was built with, which need not be the world's.
        pub fn queryPoint(self: *Self, allocator: std.mem.Allocator, point: Vec2f, mask: u32, hits: *std.ArrayList(BodyHandle)) !void {
            var it = self.bodies.constIterator();
            while (it.next()) |entry| {
                const body = entry.entity;
                if (body.layer & mask == 0) continue;
                if (!shapes.Placed.place(body.collider, body.position, body.rotation).containsPoint(point)) continue;
                try hits.append(allocator, .fromEntity(entry.handle));
            }
        }

        /// Resolve every live body to world space, once, into the parallel scratch lists. Slot order,
        /// which is handle-index order — what makes the broad phase's index pairs handle-ordered.
        fn placeAll(self: *Self) !void {
            self.placed.clearRetainingCapacity();
            self.bounds.clearRetainingCapacity();
            self.handles.clearRetainingCapacity();
            const live = self.bodies.count();
            try self.placed.ensureTotalCapacity(self.allocator, live);
            try self.bounds.ensureTotalCapacity(self.allocator, live);
            try self.handles.ensureTotalCapacity(self.allocator, live);

            var it = self.bodies.constIterator();
            while (it.next()) |entry| {
                const placed = shapes.Placed.place(entry.entity.collider, entry.entity.position, entry.entity.rotation);
                self.placed.appendAssumeCapacity(placed);
                self.bounds.appendAssumeCapacity(placed.bounds());
                self.handles.appendAssumeCapacity(.fromEntity(entry.handle));
            }
        }
    };
}

const TestWorld = World(u32);

fn circleBody(x: f32, y: f32, radius: f32, user: u32) TestWorld.Body {
    return .{ .collider = .{ .shape = .{ .circle = .{ .radius = radius } } }, .position = .{ .x = x, .y = y }, .user = user };
}

test "overlapping bodies are reported once, lower handle first, with their users" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();

    const a = try world.add(circleBody(0, 0, 1, 10));
    _ = try world.add(circleBody(10, 0, 1, 20)); // far from both
    const c = try world.add(circleBody(1.5, 0, 1, 30));

    const contacts = try world.findContacts();
    try std.testing.expectEqual(@as(usize, 1), contacts.len);
    try std.testing.expect(contacts[0].a.eql(a));
    try std.testing.expect(contacts[0].b.eql(c));
    try std.testing.expectEqual([2]u32{ 10, 30 }, contacts[0].users);
    try std.testing.expectApproxEqAbs(@as(f32, 1), contacts[0].normal.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), contacts[0].depth, 1e-6);
}

test "layers filter symmetrically" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();

    var player = circleBody(0, 0, 1, 1);
    player.layer = 0b01;
    var ghost = circleBody(0.5, 0, 1, 2);
    ghost.layer = 0b10;
    // The ghost ignores players; the player would collide with anything. Neither side alone can force
    // a contact, so there is none.
    ghost.mask = 0b10;
    _ = try world.add(player);
    const ghost_handle = try world.add(ghost);
    try std.testing.expectEqual(@as(usize, 0), (try world.findContacts()).len);

    world.get(ghost_handle).?.mask = 0b01;
    try std.testing.expectEqual(@as(usize, 1), (try world.findContacts()).len);
}

test "a moved or removed body stops colliding, and its stale handle misses" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();

    const a = try world.add(circleBody(0, 0, 1, 1));
    const b = try world.add(circleBody(1, 0, 1, 2));
    try std.testing.expectEqual(@as(usize, 1), (try world.findContacts()).len);

    world.setTransform(b, .{ .translation = .{ .x = 5, .y = 0, .z = 0.7 }, .rotation = 0, .scale = .{ .x = 9, .y = 9 } });
    try std.testing.expectEqual(@as(usize, 0), (try world.findContacts()).len);
    // Scale is the sprite's, not the collider's: a 9x sprite did not grow the circle into `a`.
    try std.testing.expectEqual(@as(f32, 5), world.get(b).?.position.x);

    world.setTransform(b, .{ .translation = .{ .x = 1, .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = 1, .y = 1 } });
    world.remove(a);
    try std.testing.expectEqual(@as(usize, 0), (try world.findContacts()).len);
    try std.testing.expectEqual(@as(?*TestWorld.Body, null), world.get(a));
}

test "contacts come out in the same order however the bodies are arranged" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();

    // A row of overlapping circles, then the same bodies mirrored. Sweep order reverses; the reported
    // order must not.
    var handles: [6]BodyHandle = undefined;
    for (&handles, 0..) |*h, i| h.* = try world.add(circleBody(@floatFromInt(i), 0, 0.6, @intCast(i)));
    var first: [5][2]u32 = undefined;
    const before = try world.findContacts();
    try std.testing.expectEqual(@as(usize, 5), before.len);
    for (before, &first) |contact, *users| users.* = contact.users;

    for (handles, 0..) |h, i| world.setTransform(h, .{ .translation = .{ .x = -@as(f32, @floatFromInt(i)), .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = 1, .y = 1 } });
    const after = try world.findContacts();
    try std.testing.expectEqual(@as(usize, 5), after.len);
    for (after, first) |contact, users| try std.testing.expectEqual(users, contact.users);
}

test "a point query finds the bodies containing the point, filtered by layer" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();

    const near = try world.add(circleBody(0, 0, 1, 1));
    var boxed: TestWorld.Body = .{
        .collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = 2, .y = 0.25 } } } },
        .position = .{ .x = 0, .y = 0 },
        .rotation = std.math.pi / 2.0,
        .layer = 0b10,
        .user = 2,
    };
    const upright = try world.add(boxed);
    boxed.position = .{ .x = 50, .y = 50 };
    _ = try world.add(boxed);

    var hits: std.ArrayList(BodyHandle) = .empty;
    defer hits.deinit(std.testing.allocator);
    try world.queryPoint(std.testing.allocator, .{ .x = 0, .y = 0.5 }, std.math.maxInt(u32), &hits);
    try std.testing.expectEqual(@as(usize, 2), hits.items.len);
    try std.testing.expect(hits.items[0].eql(near));
    try std.testing.expect(hits.items[1].eql(upright));

    hits.clearRetainingCapacity();
    try world.queryPoint(std.testing.allocator, .{ .x = 0, .y = 1.5 }, 0b01, &hits);
    // Inside the upright box only, and that box is not on layer 0b01.
    try std.testing.expectEqual(@as(usize, 0), hits.items.len);
}

fn expectContactsMatchFreshWorld(world: *TestWorld) !void {
    // The same bodies in the same slot order, in a world that has never carried a sort order.
    var fresh = TestWorld.init(std.testing.allocator);
    defer fresh.deinit();
    var it = world.bodies.constIterator();
    while (it.next()) |entry| _ = try fresh.add(entry.entity.*);

    const carried = try world.findContacts();
    const expected = try fresh.findContacts();
    try std.testing.expectEqual(expected.len, carried.len);
    for (expected, carried) |want, got| {
        try std.testing.expectEqual(want.users, got.users);
        try std.testing.expectEqual(want.normal, got.normal);
        try std.testing.expectEqual(want.depth, got.depth);
    }
}

test "the carried sort order gives correct contacts through moves and through bodies coming and going" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    var prng: std.Random.DefaultPrng = .init(0xb0d1);
    const random = prng.random();
    var handles: [80]BodyHandle = undefined;
    for (&handles, 0..) |*handle, index| {
        handle.* = try world.add(circleBody(random.float(f32) * 6, random.float(f32) * 6, 0.3 + random.float(f32) * 0.4, @intCast(index)));
    }
    _ = try world.findContacts();

    for (0..30) |frame| {
        for (handles) |handle| {
            const body = world.get(handle) orelse continue;
            body.position.x += (random.float(f32) - 0.5) * 0.2;
            body.position.y += (random.float(f32) - 0.5) * 0.2;
        }
        // Every few frames, one body leaves and another arrives: the count is unchanged, so the carried
        // order is reused, but every slot after the removed one now holds a different body.
        if (frame % 5 == 4) {
            const victim = random.uintLessThan(usize, handles.len);
            world.remove(handles[victim]);
            handles[victim] = try world.add(circleBody(random.float(f32) * 6, random.float(f32) * 6, 0.5, 1000 + @as(u32, @intCast(frame))));
        }
        try expectContactsMatchFreshWorld(&world);
    }
}
