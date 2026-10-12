const std = @import("std");
const math = @import("math");
const shapes = @import("shapes.zig");
const narrow = @import("narrow.zig");
const broad = @import("broad.zig");
const entity_store = @import("../entities/entity_store.zig");

const Vec2f = math.Vec2f;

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

/// A collision world: bodies with shapes, and the query that says which overlap.
///
/// **Detection only.** `findContacts` reports what overlaps and how — normal and depth — and moves
/// nothing. What a contact *means* is the game's call: a trigger, damage, a pickup, or a push apart.
/// Dynamics (velocity, integration, resolution) will build on these contacts; detection is useful on
/// its own first, and every response needs it.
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
            user: User,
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
        };

        allocator: std.mem.Allocator,
        bodies: entity_store.EntityStore(Body),
        /// Per-query scratch, kept for its capacity. Parallel: entry `i` of each describes one body.
        placed: std.ArrayList(shapes.Placed) = .empty,
        bounds: std.ArrayList(math.AABB2f) = .empty,
        handles: std.ArrayList(BodyHandle) = .empty,
        /// The broad phase, which carries its sort order between calls; see `broad.SweepAndPrune`.
        broad_phase: broad.SweepAndPrune = .{},
        pairs: std.ArrayList(broad.Pair) = .empty,
        contacts: std.ArrayList(Contact) = .empty,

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
        pub fn findContacts(self: *Self) ![]const Contact {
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
