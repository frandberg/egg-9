//! Playing the scene being edited with the game's own logic: the hosted game (`engine.game.Hosted`),
//! held still or stepped while paused, and started or stopped between frames.
//!
//! **Pause and step are the editor's.** They were `Hosted`'s, in the engine, but holding a game still
//! is a host's decision that only this host makes — a shell never pauses. What every host shares stays
//! there: the input fold and the rule for clearing its edges, which `Hosted.idle` applies while the game
//! is held. A step is one `tick` while paused.
//!
//! **What the game is handed is the scene as a fresh load of its own save** — so a scene that cannot
//! be saved does not play either, and says why, rather than playing something the file could never
//! hold. It used to be `Scene.canonicalCopy`, an engine method for this one rule.
//!
//! Generic over the game, so its tests can host a fake one: the sandbox's game makes a renderer, which
//! needs a device.

const std = @import("std");
const engine = @import("egg-9");

pub fn PlaySession(comptime Game: type) type {
    return struct {
        const Self = @This();

        pub const Hosted = engine.game.Hosted(Game);
        pub const Scene = engine.scene.Scene(Game.Components);

        /// The game, while the scene is playing; `null` while editing.
        hosted: ?Hosted = null,
        /// Not updating: each tick idles the game instead, clearing its input's edges all the same.
        paused: bool = false,
        /// While paused, update once at the next tick.
        stepping: bool = false,
        /// Start or stop, asked for by the UI or a failed frame and applied by the editor at the top of
        /// its next `onUpdate`.
        ///
        /// **Never applied where it is asked for.** The UI is built in `onRender`, while this frame is
        /// being recorded and before it is submitted, and stopping destroys the game's renderer:
        /// `destroy*` waits only for work already submitted, so this frame would run against destroyed
        /// pipelines. `onUpdate` is between frames — the last submitted, the next not begun.
        pending: ?enum { play, stop } = null,

        pub fn playing(self: *const Self) bool {
            return self.hosted != null;
        }

        /// Start the game on `authored` as a fresh load of its save: unsaved edits included, and a scene
        /// that cannot be saved refused with the error and `diagnostics` saying where.
        pub fn start(self: *Self, services: engine.game.Services, authored: *const Scene, diagnostics: *engine.scene.Diagnostics) !void {
            std.debug.assert(self.hosted == null);
            var out: std.Io.Writer.Allocating = .init(services.allocator);
            defer out.deinit();
            try authored.save(&out.writer, diagnostics);
            // Lent to the game for `init` only, as every host lends it.
            var copy = try Scene.parse(services.allocator, out.written(), diagnostics);
            defer copy.deinit();

            self.hosted = .{ .game = undefined };
            errdefer self.hosted = null;
            try self.hosted.?.start(services, &copy);
            self.paused = false;
            self.stepping = false;
        }

        /// Drop the game and everything it built. Ownership is explicit, so there is nothing to reset by
        /// hand: the authored scene was never the game's, and the assets it loaded are counted, so the
        /// editor's own outlive it.
        pub fn stop(self: *Self) void {
            if (self.hosted) |*hosted| hosted.stop();
            self.hosted = null;
            self.paused = false;
            self.stepping = false;
        }

        /// An event routed to the game.
        pub fn feed(self: *Self, event: engine.WindowSystem.Event) void {
            if (self.hosted) |*hosted| hosted.feed(event);
        }

        /// One fixed step: the game updates, unless paused and not stepping — then it idles.
        pub fn tick(self: *Self, time_step: std.Io.Duration, view_size: engine.math.Size2Du) !engine.game.Request {
            const hosted = if (self.hosted) |*hosted| hosted else return .none;
            if (self.paused and !self.stepping) {
                hosted.idle();
                return .none;
            }
            self.stepping = false;
            return hosted.tick(time_step, view_size);
        }

        pub fn render(self: *Self, frame: engine.Frame, output: engine.rendering.RenderTarget) !void {
            if (self.hosted) |*hosted| try hosted.render(frame, output);
        }

        pub fn togglePause(self: *Self) void {
            if (self.hosted == null) return;
            self.paused = !self.paused;
            self.stepping = false;
        }

        /// Update once more while paused; nothing while running.
        pub fn step(self: *Self) void {
            if (self.paused) self.stepping = true;
        }
    };
}

/// A fake game counting its updates — the subject is the session's control flow, so faking the game
/// is harmless here, as for `engine.game.check`.
const Counter = struct {
    pub const Components = struct { name: engine.scene.Name };
    pub const art: engine.game.Art = .{ .world_per_pixel = 1, .pixels_per_unit = 1, .filter = .nearest };
    updates: u32 = 0,
    pub fn init(self: *Counter, _: engine.game.Services, _: *const engine.scene.Scene(Components)) !void {
        self.* = .{};
    }
    pub fn deinit(_: *Counter) void {}
    pub fn update(self: *Counter, _: engine.Input, _: std.Io.Duration, _: engine.math.Size2Du) !engine.game.Request {
        self.updates += 1;
        return .none;
    }
    pub fn render(_: *Counter, _: engine.Frame, _: engine.rendering.RenderTarget) !void {}
};

const test_services: engine.game.Services = .{ .allocator = std.testing.allocator, .io = undefined, .gpu = undefined, .assets = undefined };
const step_time: std.Io.Duration = .fromNanoseconds(16_666_667);
const view = engine.math.Size2Du{ .width = 1, .height = 1 };

test "paused, the game does not update; a step updates it exactly once" {
    var authored = PlaySession(Counter).Scene.init(std.testing.allocator);
    defer authored.deinit();
    var session: PlaySession(Counter) = .{};
    var diagnostics: engine.scene.Diagnostics = .{};
    try session.start(test_services, &authored, &diagnostics);
    defer session.stop();

    _ = try session.tick(step_time, view);
    session.togglePause();
    _ = try session.tick(step_time, view);
    _ = try session.tick(step_time, view);
    try std.testing.expectEqual(@as(u32, 1), session.hosted.?.game.updates);
    session.step();
    _ = try session.tick(step_time, view);
    _ = try session.tick(step_time, view);
    try std.testing.expectEqual(@as(u32, 2), session.hosted.?.game.updates);
}

test "a scene that cannot be saved does not play, and says where" {
    var authored = PlaySession(Counter).Scene.init(std.testing.allocator);
    defer authored.deinit();
    var prng = std.Random.DefaultPrng.init(1);
    _ = try authored.create(prng.random(), .{ .name = try .fromText("\xff") });

    var session: PlaySession(Counter) = .{};
    var diagnostics: engine.scene.Diagnostics = .{};
    try std.testing.expectError(error.InvalidUtf8, session.start(test_services, &authored, &diagnostics));
    try std.testing.expect(!session.playing());
    try std.testing.expectEqualStrings("components.name", diagnostics.path);
}
