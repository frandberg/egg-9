//! Playing the scene being edited with the game's own logic: the game, an app, hosted as the runtime
//! hosts one (`application.Hosted`) — held still or stepped while paused, started or stopped between
//! frames, and handed the editor's versions of what it declared.
//!
//! **What the game is handed is the editor's.** Its `Context` is the editor's memory, I/O and device;
//! its assets are the editor's, with the maps being painted and the scene being edited served as they
//! are (`ServedScene`, over `TileEdits`); its canvases are viewports of the editor's UI, the first in the
//! scene view's, the rest in panels of their own while it plays (`imgui.Viewport.asCanvas`).
//!
//! **Pause and step are the editor's.** Holding an app still is a host's decision that only this host
//! makes — the runtime never pauses. What every host shares stays in `Hosted`: the input fold and the
//! rule for clearing its edges, which `Hosted.idle` applies while the game is held. A step is one
//! `tick` while paused.
//!
//! **The game's audio is a bus of the editor's mixer** (`GameBus`), made when play starts and lent as a
//! view rooted at it: paused while the game is, a step leaving it paused, and destroyed when play stops,
//! after the game's `onDeinit`, taking every voice and bus the game left behind. The game's listener is
//! that bus's, so the editor's own sounds keep the editor's.
//!
//! **The game's gamepads are the editor's**, read through the input the editor routes to it and
//! rumbled through the editor's motors (`LentPads`): what it rumbles is stilled when it is paused and
//! when play stops, as its bus is. The pads connected before it started are replayed to it as
//! connected, since its input was not fed when they came.
//!
//! **Through the game's `GameApi`**, as a loaded game library is played (`application.library`): its
//! canvases, device and step known at run time and checked when play starts. Its tests play a fake game
//! through the same api (`Library(Fake)`) with no library: a real game makes a renderer, which needs a
//! device.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");
const imgui = @import("imgui_integration");
const ServedScene = @import("ServedScene.zig");

const ig = imgui.ig;
const log = std.log.scoped(.editor);

/// The first size of a panel showing one of the game's canvases. The editor's own: what the game's
/// canvases become under the runtime — a window's title and size — is its program's (`Desc.windows`),
/// which the editor never sees. ImGui remembers the size after that.
const panel_size: ig.Vec2 = .{ .x = 640, .y = 360 };

/// A game played by a host that declares `host` — the editor's own declaration — through the game's
/// `GameApi` (`application.library`): its canvases, its device and its step known at run time, so one
/// editor plays whatever game it has loaded. What the game declares is checked when play starts.
/// What `start` refuses: a step not the host's, a device, audio or a canvas the host cannot lend, a
/// start scene the registry lacks, what the scene's save refuses, a game that fails to start, a mixer
/// with no room for the game's bus — every bus taken, or its queue full — and out of memory.
pub const StartError = std.mem.Allocator.Error || error{ TimeStepMismatch, GameNeedsGpu, GameNeedsAudio, GameNeedsCanvas, SceneUnregistered, GameFailed, TagEmpty, InvalidUtf8, FloatNotFinite, BusCapacityExceeded, CommandQueueFull };

/// What pausing or resuming a game with audio fails with: its mixer's queue full, or out of memory,
/// the game left as it was.
pub const PauseError = std.mem.Allocator.Error || error{CommandQueueFull};

pub fn PlaySession(comptime host: application.Declaration) type {
    return struct {
        const Self = @This();

        pub const GameApi = application.library.GameApi;
        pub const Scene2D = engine.scene2d.Scene2D;
        /// What its host is handed, and lends the game from.
        pub const HostContext = application.Context(host);

        /// A game being played and everything it was lent, which come and go together.
        pub const Playing = struct {
            api: *const GameApi,
            /// The game, in the host's memory, as `api` sized it.
            memory: []u8,
            /// The scene being edited, as the game's assets serve it.
            served: ServedScene,
            /// The scene view's viewport, where the first canvas is shown.
            primary: ?*imgui.Viewport,
            /// Every canvas after the first, each in a panel of its own: allocated one by one, since a
            /// canvas lent the game points at its viewport.
            extra: std.ArrayList(*imgui.Viewport) = .empty,
            /// The canvases lent, by name: the game reads them for as long as it plays.
            canvases: std.ArrayList(application.library.NamedCanvas) = .empty,
            /// The game's allocator: what it allocates is the session's, counted and freed when play
            /// stops, whatever the game forgot.
            heap: engine.utils.TrackingAllocator,
            /// Where the game's audio plays, for a game declaring it.
            audio: ?GameBus = null,
            /// The gamepads' motors the game is lent, for a game declaring a canvas.
            pads: ?LentPads = null,
        };

        /// The host's gamepads' motors lent to one play: each pad the game rumbles is recorded, and stilled
        /// when the game is paused and when its play stops.
        pub const LentPads = struct {
            host: engine.WindowSystem.Gamepads,
            /// The pads the game rumbled since they were last stilled — perhaps gone since: the most
            /// connected at once, and as many more gone.
            rumbled: engine.utils.BoundedArray(Gamepad.Handle, 2 * Gamepad.max_connected) = .{},

            const Gamepad = engine.Input.Gamepad;
            const Gamepads = engine.WindowSystem.Gamepads;

            /// What the game is lent. Must stay where it is while the game plays.
            pub fn gamepads(self: *LentPads) Gamepads {
                return .{ .ctx = self, .vtab = &vtab };
            }

            const vtab: Gamepads.VTab = .{ .rumble = &rumble, .stop_rumble = &stopRumble };

            fn rumble(ctx: *anyopaque, pad: Gamepad.Handle, value: Gamepads.Rumble) Gamepads.Error!void {
                const self: *LentPads = @ptrCast(@alignCast(ctx));
                try self.host.rumble(pad, value);
                for (self.rumbled.constSlice()) |recorded| if (recorded.eql(pad)) return;
                // Full only of pads gone: the oldest of them is forgotten.
                if (self.rumbled.len == self.rumbled.buffer.len) _ = self.rumbled.orderedRemove(0);
                self.rumbled.append(pad) catch unreachable; // room was made
            }

            fn stopRumble(ctx: *anyopaque, pad: Gamepad.Handle) Gamepads.Error!void {
                const self: *LentPads = @ptrCast(@alignCast(ctx));
                try self.host.stopRumble(pad);
                for (self.rumbled.constSlice(), 0..) |recorded, index| if (recorded.eql(pad)) {
                    _ = self.rumbled.orderedRemove(index);
                    return;
                };
            }

            /// Still every pad the game rumbled. One that went since is missing, which is still enough.
            pub fn still(self: *LentPads) void {
                for (self.rumbled.constSlice()) |pad| self.host.stopRumble(pad) catch |err| switch (err) {
                    error.GamepadMissing => {},
                    else => log.warn("a pad the game rumbled is not stilled: {t}", .{err}),
                };
                self.rumbled.clear();
            }
        };

        /// A bus of the host's mixer, made for one play: the game is lent its view (`view`), so all
        /// it makes and plays is under it, paused with the game and destroyed with its play.
        pub const GameBus = struct {
            /// The host's audio, which made the bus and destroys it.
            host: engine.Audio,
            bus: engine.Audio.Bus.Handle,

            /// What the game is lent: the host's mixer rooted at the bus.
            pub fn view(self: GameBus) engine.Audio {
                return self.host.viewAt(self.bus);
            }
        };

        /// An error's name, cut at the capacity: names are identifiers, so the cut is a byte boundary.
        pub const Failure = engine.utils.BoundedString(128);

        /// A start, a stop or both, waiting for the next `onUpdate` (`pending`).
        pub const Transition = enum { play, stop, restart };

        current: ?Playing = null,
        /// Not updating: each tick idles the game instead, clearing its input's edges all the same.
        paused: bool = false,
        /// While paused, update once at the next tick.
        stepping: bool = false,
        /// Start or stop, asked for by the UI or a failed frame and applied by the editor at the top of
        /// its next `onUpdate`, between frames, never where it is asked for: stopping destroys the
        /// game's renderer, which the frame being recorded still uses (`editor/CLAUDE.md`, play).
        pending: ?Transition = null,
        /// Why the game's last call failed, by the error's name: the game's own numbering is not the
        /// editor's, so an error crosses as its name (`application.library`). Copied out of the game's
        /// library when it arrives, so it outlives the library.
        failure: ?Failure = null,
        /// What the last play's game left allocated when it stopped — freed with it, and logged.
        leaked: engine.utils.TrackingAllocator.Count = .{},
        /// A play's bus its mixer had no room to destroy when the play ended, destroyed by
        /// `destroyKeptBus`: until it is, what the game left playing goes on.
        kept_bus: ?GameBus = null,
        /// The captures the game asked for (`application.Request.capture`), the editor's copies of their
        /// paths, in the editor's memory (`Playing.heap.backing`): its first canvas as the next frame it
        /// draws leaves it, written once read back. Only while it plays.
        captures: application.capture.Captures = .{},
        /// Where that frame is copied, made for the first capture and again for another size.
        capture_readback: ?Readback = null,
        /// The frame copied into `capture_readback`, read back once it is submitted (`finishCapture`).
        capture_copied: ?Copied = null,

        pub const Readback = struct { gpu: engine.Gpu.Context, buffer: engine.Gpu.Buffer.Handle, size: usize };
        pub const Copied = struct { size: engine.math.Size2Du, format: engine.Gpu.Format.Color };

        pub fn isPlaying(self: *const Self) bool {
            return self.current != null;
        }

        fn recordFailure(self: *Self, name: [*:0]const u8) void {
            const text = std.mem.span(name);
            self.failure = Failure.fromText(text[0..@min(text.len, Failure.capacity)]) catch unreachable;
        }

        /// Start the game behind `api`, lent the host's own memory, device and clipboard (`ctx`) and
        /// `assets` — the maps being painted as painted — with the edited scene, `authored`, a store of
        /// `Scene`'s kind, served as `scene`: its save, unsaved edits included. A scene that cannot be saved is refused with the error and
        /// `diagnostics` saying where; a game that will not start, with `error.GameFailed` and its
        /// error's name in `failure`. `scene` is the edited scene's handle in the registry, or `null` when
        /// it has none, and then every scene the game loads is `assets`'. A game declaring a start scene
        /// starts on `scene`, and is refused as `error.SceneUnregistered` when there is none. Its first
        /// canvas is shown in `primary`, the rest in viewports of `format`, the UI's (`Gui.canvasFormat`).
        /// The pads connected in `host_input`, the host's, are replayed to it as connected.
        pub fn start(
            self: *Self,
            ctx: HostContext,
            host_input: engine.Input,
            api: *const GameApi,
            assets: engine.Assets,
            primary: ?*imgui.Viewport,
            format: engine.Gpu.Format.Color,
            comptime Scene: type,
            authored: *const Scene,
            scene: ?engine.asset.SceneHandle,
            diagnostics: *engine.scene.storage.Diagnostics,
        ) StartError!void {
            std.debug.assert(self.current == null);
            self.failure = null;
            // What the game declares, against what this host has: checked here, since a loaded game is
            // known only at run time.
            if (api.time_step.toNanoseconds() != host.time_step.toNanoseconds()) return error.TimeStepMismatch;
            if (api.gpu and !host.gpu) return error.GameNeedsGpu;
            if (api.audio and !host.audio) return error.GameNeedsAudio;
            if (api.canvases.len > 0 and (host.canvases.len == 0 or primary == null)) return error.GameNeedsCanvas;
            if (api.start_scene and scene == null) return error.SceneUnregistered;

            var out: std.Io.Writer.Allocating = .init(ctx.allocator);
            defer out.deinit();
            authored.save(&out.writer, diagnostics) catch |err| switch (err) {
                // Written into memory: a write that fails is out of memory.
                error.WriteFailed => return error.OutOfMemory,
                else => |e| return e,
            };

            const memory = try api.allocate(ctx.allocator);
            self.current = .{ .api = api, .memory = memory, .served = .init(ctx.allocator, assets, scene, try out.toOwnedSlice()), .primary = primary, .heap = .init(ctx.allocator, ctx.io) };
            const current = &self.current.?;
            errdefer {
                if (current.audio) |audio| self.destroyBus(audio);
                releaseCanvases(ctx.allocator, current);
                current.served.deinit();
                current.heap.deinit();
                api.free(ctx.allocator, memory);
                self.current = null;
            }

            for (api.canvases, 0..) |name, index| {
                // A viewport is a device's offscreen target: a host without one has only its primary.
                const shown = if (index == 0) primary.? else if (comptime !host.gpu) return error.GameNeedsGpu else shown: {
                    const extra = try ctx.allocator.create(imgui.Viewport);
                    errdefer ctx.allocator.destroy(extra);
                    extra.* = imgui.Viewport.init(ctx.gpu(), format);
                    try current.extra.append(ctx.allocator, extra);
                    break :shown extra;
                };
                try current.canvases.append(ctx.allocator, .{ .name = name, .canvas = shown.asCanvas() });
            }

            if (comptime host.audio) if (api.audio) {
                const bus = ctx.audio().createBus(.{}) catch |err| switch (err) {
                    error.OutOfMemory, error.BusCapacityExceeded, error.CommandQueueFull => |e| return e,
                    // A bus under the host's root, which the host keeps: no handle is refused.
                    else => unreachable,
                };
                current.audio = .{ .host = ctx.audio(), .bus = bus };
            };
            if (comptime host.canvases.len > 0) current.pads = .{ .host = ctx.gamepads() };

            const lent: application.library.Lent = .{
                .allocator = current.heap.allocator(),
                .assets = current.served.assets(),
                .environ = ctx.environ,
                .args = ctx.args,
                .device = if (comptime host.gpu) ctx.gpu() else null,
                .audio = if (current.audio) |audio| audio.view() else null,
                .clipboard = if (comptime host.canvases.len > 0) ctx.clipboard() else null,
                .gamepads = if (current.pads) |*pads| pads.gamepads() else null,
                .canvases = current.canvases.items,
                .start_scene = scene,
            };
            if (api.start(memory.ptr, &lent)) |failure| {
                self.recordFailure(failure);
                return error.GameFailed;
            }
            for (host_input.gamepads()) |pad| {
                const event: engine.WindowSystem.Event = .{ .gamepad_connected = .{ .gamepad = pad, .info = host_input.gamepadInfo(pad).? } };
                if (api.feed(memory.ptr, event)) |failure| log.err("game event failed: {s}", .{failure});
            }
            self.paused = false;
            self.stepping = false;
        }

        /// Run the playing game on `api`'s code from now on — a rebuilt library of the same game — its
        /// memory, heap, canvases and input kept: the game's `onReload` runs once. Refused, the game
        /// untouched, as `error.LayoutChanged` when the rebuilt code lays its state out differently
        /// (`GameApi.state_layout`), and as `error.DeclarationChanged` when it declares other canvases,
        /// another step, or the device or audio differently from what play lent it. A reload the game fails is
        /// `error.GameFailed`, its error's name in `failure`, the game then on `api`'s code.
        pub fn swap(self: *Self, api: *const GameApi) error{ LayoutChanged, DeclarationChanged, GameFailed }!void {
            const current = if (self.current) |*current| current else return;
            if (api.state_layout != current.api.state_layout) return error.LayoutChanged;
            if (!declaresTheSame(api, current.api)) return error.DeclarationChanged;
            current.api = api;
            if (api.reload(current.memory.ptr)) |failure| {
                self.recordFailure(failure);
                return error.GameFailed;
            }
        }

        fn declaresTheSame(a: *const GameApi, b: *const GameApi) bool {
            if (a.gpu != b.gpu or a.audio != b.audio or a.time_step.toNanoseconds() != b.time_step.toNanoseconds()) return false;
            if (a.canvases.len != b.canvases.len) return false;
            for (a.canvases, b.canvases) |x, y| if (!std.mem.eql(u8, x, y)) return false;
            return true;
        }

        /// Drop the game and everything it built. Ownership is explicit, so there is nothing to reset by
        /// hand: the authored scene was never the game's, and the assets it loaded are counted, so the
        /// editor's own outlive it. Its canvases go after it, since it drew into them, and its bus,
        /// with every voice and bus the game left under it. What the game left allocated is counted
        /// into `leaked`, logged, and freed.
        pub fn stop(self: *Self, allocator: std.mem.Allocator) void {
            const current = if (self.current) |*current| current else return;
            self.captures.drop(current.heap.backing, "play stopped first");
            self.captures.deinit(current.heap.backing);
            self.captures = .{};
            self.capture_copied = null;
            if (self.capture_readback) |readback| readback.gpu.destroyBuffer(readback.buffer);
            self.capture_readback = null;
            current.api.stop(current.memory.ptr);
            if (current.audio) |audio| self.destroyBus(audio);
            if (current.pads) |*pads| pads.still();
            self.leaked = current.heap.count();

            if (self.leaked.allocations > 0) log.warn("the game left {d} allocations ({d} bytes) unfreed when it stopped; freed with its play", .{ self.leaked.allocations, self.leaked.bytes });
            current.heap.deinit();
            releaseCanvases(allocator, current);
            current.served.deinit();
            current.api.free(allocator, current.memory);
            self.current = null;
            self.paused = false;
            self.stepping = false;
        }

        /// Destroy the bus a play ended with and its mixer had no room to destroy then (`kept_bus`),
        /// if there is one, or keep it for the next call. Once an update, between frames, whether a
        /// game plays or not.
        pub fn destroyKeptBus(self: *Self) void {
            const kept = self.kept_bus orelse return;
            self.kept_bus = null;
            self.destroyBus(kept);
        }

        /// `audio`'s bus destroyed, or, when its mixer's queue has no room or its memory runs out, kept
        /// in `kept_bus` for `destroyKeptBus` to try again. One is kept: a second while one is still
        /// kept — the queue full across two plays' ends, which only an output that stopped calling
        /// leaves it — takes its place, the first left in the mixer.
        fn destroyBus(self: *Self, audio: GameBus) void {
            audio.host.destroyBus(audio.bus) catch |err| switch (err) {
                error.CommandQueueFull, error.OutOfMemory => {
                    if (self.kept_bus != null) {
                        log.warn("a game's bus is left in the mixer for good: it has had no room to destroy it ({t})", .{err});
                    } else log.warn("the game's bus plays on until its mixer has room to destroy it ({t})", .{err});
                    self.kept_bus = audio;
                },
                // A bus the session made under the host's root and destroys once.
                else => unreachable,
            };
        }

        fn releaseCanvases(allocator: std.mem.Allocator, current: *Playing) void {
            for (current.extra.items) |extra| {
                extra.deinit();
                allocator.destroy(extra);
            }
            current.extra.deinit(allocator);
            current.canvases.deinit(allocator);
            if (current.primary) |primary| primary.releaseCursor();
        }

        /// The viewport showing the canvas at `index`.
        fn viewport(current: *Playing, index: usize) *imgui.Viewport {
            if (index == 0) return current.primary.?;
            return current.extra.items[index - 1];
        }

        /// An event from the editor's window, passed to the game if it is the game's: about the canvas
        /// under the pointer — or the focused one, or the first — with its cursor in that canvas's view.
        /// Routed by `engine.InputState.forwards` as to a consumer with the keyboard while one of its
        /// viewports is focused and the pointer while that one is hovered, so keys typed into the
        /// inspector never reach it and a key released over a panel still comes up. The editor's own
        /// window events — its closing, its resizes, its display — are not the game's.
        pub fn route(self: *Self, event: engine.WindowSystem.Event) void {
            const current = if (self.current) |*current| current else return;
            if (current.api.canvases.len == 0) return;
            switch (event) {
                .window_quit, .window_resized, .window_content_scale_changed => return,
                else => {},
            }
            var under: ?*imgui.Viewport = null;
            var focused: ?*imgui.Viewport = null;
            for (0..current.api.canvases.len) |index| {
                const shown = viewport(current, index);
                if (shown.hovered and under == null) under = shown;
                if (shown.focused and focused == null) focused = shown;
            }
            const target = under orelse focused orelse viewport(current, 0);
            if (!engine.InputState.forwards(event, .{ .keyboard = focused != null, .pointer = target.hovered, .gamepads = focused != null })) return;
            if (current.api.feed(current.memory.ptr, target.mapEvent(event))) |failure| log.err("game event failed: {s}", .{failure});
        }

        /// The panels' viewports follow their windows' sizes. **Between frames only** (`Viewport.applyResize`);
        /// the first canvas's viewport is the scene view's, which resizes its own.
        pub fn applyResizes(self: *Self) void {
            const current = if (self.current) |*current| current else return;
            for (current.extra.items, current.api.canvases[1..]) |shown, name| {
                shown.applyResize() catch |err| log.err("canvas {s}: {t}", .{ name, err });
            }
        }

        /// The panels showing every canvas after the first, while playing, each first opened at
        /// `panel_size` and titled for its canvas ("Game: map").
        pub fn showPanels(self: *Self, gui: *imgui.Gui) void {
            const current = if (self.current) |*current| current else return;
            for (current.extra.items, current.api.canvases[1..]) |shown, name| {
                var title: [96]u8 = undefined;
                const text = std.fmt.bufPrintSentinel(&title, "Game: {s}", .{name}, 0) catch continue;
                ig.setNextWindowSize(panel_size, .first_use_ever);
                ig.pushStyleVarImVec2(.window_padding, .{ .x = 0, .y = 0 });
                const open = ig.begin(text, null, imgui.Viewport.window_flags);
                ig.popStyleVar();
                if (open) shown.show(gui);
                ig.end();
            }
        }

        /// One fixed step: the game updates, unless paused and not stepping — then it idles. A step the
        /// game fails is `error.GameFailed`, its error's name in `failure`.
        pub fn tick(self: *Self, time_step: std.Io.Duration) error{GameFailed}!application.Request {
            const current = if (self.current) |*current| current else return .none;
            if (self.paused and !self.stepping) {
                current.api.idle(current.memory.ptr);
                return .none;
            }
            self.stepping = false;
            var request: application.Request = .none;
            if (current.api.tick(current.memory.ptr, time_step, &request)) |failure| {
                self.recordFailure(failure);
                return error.GameFailed;
            }
            return request;
        }

        /// The game's frame, once every canvas it declared has a target to draw into, `step_fraction`
        /// past its last step — or, paused, its last step whole. A capture the game asked for copies
        /// its first canvas after it drew.
        pub fn render(self: *Self, frame: engine.rendering.Frame, step_fraction: f32) error{GameFailed}!void {
            const current = if (self.current) |*current| current else return;
            for (0..current.api.canvases.len) |index| if (viewport(current, index).target == null) return;
            if (current.api.render(current.memory.ptr, frame, if (self.paused) 1 else step_fraction)) |failure| {
                self.recordFailure(failure);
                return error.GameFailed;
            }
            if (self.captures.isPending() and self.capture_copied == null) {
                // On a command buffer vended after the game's, so it runs after what the game drew.
                self.copyCapture(viewport(current, 0), frame) catch |err| self.captures.drop(current.heap.backing, @errorName(err));
            }
        }

        /// The game asked for its next frame (`Request.capture`), which the editor intercepts as it does
        /// `.quit`: the path copied, since the game's is its own once its step returns. A game drawing no
        /// canvas has no frame to give, and the capture is a warning.
        pub fn askCapture(self: *Self, capture: application.Request.Capture) void {
            const current = if (self.current) |*current| current else return;
            if (current.api.canvases.len == 0) return log.warn("frame not captured to {s}: the game draws no canvas", .{capture.path});
            self.captures.ask(current.heap.backing, capture);
        }

        /// `shown`'s target, as the game left it this frame, copied into the readback buffer.
        fn copyCapture(self: *Self, shown: *imgui.Viewport, frame: engine.rendering.Frame) !void {
            const target = shown.target.?;
            const needed = engine.Gpu.OffscreenTarget.computeReadbackSize(shown.size, .{ .color = shown.format }) orelse return error.ReadbackFormatUnsupported;
            if (self.capture_readback == null or self.capture_readback.?.size != needed) {
                const buffer = try shown.gpu.createReadbackBuffer(needed);
                if (self.capture_readback) |old| old.gpu.destroyBuffer(old.buffer);
                self.capture_readback = .{ .gpu = shown.gpu, .buffer = buffer, .size = needed };
            }
            const cmd = try frame.commandBuffer();
            try cmd.copyOffscreenTargetToBuffer(target, self.capture_readback.?.buffer);
            self.capture_copied = .{ .size = shown.size, .format = shown.format };
        }

        /// The frame a capture copied, read back — its frame submitted by now — and written to every path
        /// the game asked for. Called before the next frame records.
        pub fn finishCapture(self: *Self, io: std.Io) void {
            const current = if (self.current) |*current| current else return;
            const copied = self.capture_copied orelse return;
            self.capture_copied = null;
            const readback = self.capture_readback.?;
            const texels = readback.gpu.readbackBytes(readback.buffer) catch |err| return self.captures.drop(current.heap.backing, @errorName(err));
            self.captures.write(current.heap.backing, io, texels, copied.size, copied.format, .fast);
        }

        /// Hold the game still, or let it go on: its audio's bus paused or resumed with it.
        pub fn togglePause(self: *Self) PauseError!void {
            const current = if (self.current) |*current| current else return;
            if (current.audio) |audio| audio.host.setBusPaused(audio.bus, !self.paused) catch |err| switch (err) {
                error.OutOfMemory, error.CommandQueueFull => |e| return e,
                // The play's own bus, live while it plays: no handle is refused.
                else => unreachable,
            };
            self.paused = !self.paused;
            self.stepping = false;
            if (self.paused) if (current.pads) |*pads| pads.still();
        }

        /// Update once more while paused; nothing while running. Its audio stays paused: a step is one
        /// update, a few milliseconds, which a sound resumed for would only click through.
        pub fn step(self: *Self) void {
            if (self.paused) self.stepping = true;
        }
    };
}

/// What the tests' libraries carry: no build made them, and the session compares none.
const test_fingerprint = "test";

/// How many times the fake game updated: a test-only global, since the session sees the game only
/// through its api.
var counter_updates: u32 = 0;

/// A fake game counting its updates — the subject is the session's control flow, so faking the game
/// is harmless here, as for `application.check`. It declares no canvases and takes no device, and is
/// played through its api as a loaded game is (`application.library.Library`), with no library.
const Counter = struct {
    pub const declaration: application.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
    pub fn onInit(_: *Counter, _: application.Context(declaration)) !void {
        counter_updates = 0;
    }
    pub fn onDeinit(_: *Counter) void {}
    pub fn onUpdate(_: *Counter, _: engine.Input, _: std.Io.Duration) !application.Request {
        counter_updates += 1;
        return .none;
    }
};

/// The host a test plays `Counter` from: headless, as `Counter` is, so it lends no device and no
/// clipboard.
const test_host: application.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
const TestSession = PlaySession(test_host);

fn testHostContext(environ: *const std.process.Environ.Map) TestSession.HostContext {
    return .init(.{
        .allocator = std.testing.allocator,
        .io = std.testing.io,
        .assets = undefined,
        .environ = environ,
        .args = &.{},
        .device = null,
        .mixer = null,
        .system_clipboard = null,
        .system_gamepads = null,
        .canvases = .initUndefined(),
    });
}

const step_time: std.Io.Duration = .fromNanoseconds(16_666_667);

/// A host's input with nothing in it: no pad to replay.
const no_input = no_input_state.input();
const no_input_state: engine.InputState = .{};

test "paused, the game does not update; a step updates it exactly once" {
    var authored = TestSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: TestSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    try session.start(testHostContext(&environ), no_input, application.library.Library(Counter, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics);
    defer session.stop(std.testing.allocator);

    _ = try session.tick(step_time);
    try session.togglePause();
    _ = try session.tick(step_time);
    _ = try session.tick(step_time);
    try std.testing.expectEqual(@as(u32, 1), counter_updates);
    session.step();
    _ = try session.tick(step_time);
    _ = try session.tick(step_time);
    try std.testing.expectEqual(@as(u32, 2), counter_updates);
}

test "a scene that cannot be saved does not play, and says where" {
    var authored = TestSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var prng = std.Random.DefaultPrng.init(1);
    _ = try authored.create(prng.random(), .{ .tag = try .fromText("\xff") });
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();

    var session: TestSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    try std.testing.expectError(error.InvalidUtf8, session.start(testHostContext(&environ), no_input, application.library.Library(Counter, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics));
    try std.testing.expect(!session.isPlaying());
    try std.testing.expectEqualStrings("components.tag", diagnostics.path);
}

test "a game stepped at another rate than its host is refused" {
    const Slow = struct {
        pub const declaration: application.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = application.hertz(30), .on_close = .quit, .reload_assets = false, .start_scene = false };
        pub fn onInit(_: *@This(), _: application.Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
            return .none;
        }
    };
    var authored = TestSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: TestSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    try std.testing.expectError(error.TimeStepMismatch, session.start(testHostContext(&environ), no_input, application.library.Library(Slow, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics));
}

test "a game needing what its host cannot lend, or failing to start, is refused by name" {
    const Drawing = struct {
        pub const declaration: application.Declaration = .{ .canvases = &.{.main}, .gpu = true, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
        pub fn onInit(_: *@This(), _: application.Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
            return .none;
        }
    };
    const Windowed = struct {
        pub const declaration: application.Declaration = .{ .canvases = &.{.main}, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
        pub fn onInit(_: *@This(), _: application.Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
            return .none;
        }
    };
    const Sounding = struct {
        pub const declaration: application.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = true, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
        pub fn onInit(_: *@This(), _: application.Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
            return .none;
        }
    };
    const Failing = struct {
        pub const declaration: application.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
        pub fn onInit(_: *@This(), _: application.Context(declaration)) !void {
            return error.LevelMissing;
        }
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
            return .none;
        }
    };
    var authored = TestSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: TestSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    // The test host is headless: no device, no audio, no canvas.
    try std.testing.expectError(error.GameNeedsGpu, session.start(testHostContext(&environ), no_input, application.library.Library(Drawing, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics));
    try std.testing.expectError(error.GameNeedsAudio, session.start(testHostContext(&environ), no_input, application.library.Library(Sounding, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics));
    try std.testing.expectError(error.GameNeedsCanvas, session.start(testHostContext(&environ), no_input, application.library.Library(Windowed, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics));
    try std.testing.expectError(error.GameFailed, session.start(testHostContext(&environ), no_input, application.library.Library(Failing, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics));
    try std.testing.expect(!session.isPlaying());
    try std.testing.expectEqualStrings("LevelMissing", session.failure.?.text());
}

/// The scene the last `Starting` started on: a test-only global, as `counter_updates` is.
var started_on: ?engine.asset.SceneHandle = null;

/// A fake game starting on the scene its host names.
const Starting = struct {
    pub const declaration: application.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = true };
    pub fn onInit(_: *Starting, _: application.Context(declaration), start_scene: engine.asset.SceneHandle) !void {
        started_on = start_scene;
    }
    pub fn onDeinit(_: *Starting) void {}
    pub fn onUpdate(_: *Starting, _: engine.Input, _: std.Io.Duration) !application.Request {
        return .none;
    }
};

test "a game starting on a scene starts on the one being edited, and is refused one the registry lacks" {
    var authored = TestSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: TestSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    const api = application.library.Library(Starting, test_fingerprint, &.{}).entry();
    started_on = null;
    try std.testing.expectError(error.SceneUnregistered, session.start(testHostContext(&environ), no_input, api, undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics));
    try std.testing.expect(!session.isPlaying());
    try std.testing.expectEqual(null, started_on);

    const edited: engine.asset.SceneHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b1);
    try session.start(testHostContext(&environ), no_input, api, undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, edited, &diagnostics);
    defer session.stop(std.testing.allocator);
    try std.testing.expect(started_on.?.eql(edited));
}

test "a game's failure is the session's own copy, whatever happens to the library's string after" {
    var session: TestSession = .{};
    var name = "LevelMissing".*;
    session.recordFailure(&name);
    name[0] = 'X';
    try std.testing.expectEqualStrings("LevelMissing", session.failure.?.text());
    var long: [200:0]u8 = @splat('e');
    session.recordFailure(&long);
    try std.testing.expectEqual(TestSession.Failure.capacity, session.failure.?.text().len);
}

test "what a game leaves allocated is counted when it stops, and freed with its play" {
    const Leaky = struct {
        pub const declaration: application.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
        pub fn onInit(_: *@This(), ctx: application.Context(declaration)) !void {
            _ = try ctx.allocator.alloc(u8, 40);
            _ = try ctx.allocator.create(u64);
        }
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
            return .none;
        }
    };
    var authored = TestSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: TestSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    try session.start(testHostContext(&environ), no_input, application.library.Library(Leaky, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics);
    {
        // What it left is a warning.
        const log_level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = log_level;
        session.stop(std.testing.allocator);
    }
    // The testing allocator fails the test if the two allocations outlive the play.
    try std.testing.expectEqual(@as(usize, 2), session.leaked.allocations);
    try std.testing.expectEqual(@as(usize, 48), session.leaked.bytes);
}

/// A fake game asking for a capture each step, to a path in its own state numbered by the step: what
/// the session keeps must be its own copy, since the game writes over its buffer at its next step.
fn Capturing(comptime canvases: []const @EnumLiteral()) type {
    return struct {
        pub const declaration: application.Declaration = .{ .canvases = canvases, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
        steps: u32,
        path: [32]u8,
        pub fn onInit(self: *@This(), _: application.Context(declaration)) !void {
            self.steps = 0;
        }
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(self: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
            self.steps += 1;
            return .{ .capture = .{ .path = try std.fmt.bufPrint(&self.path, "step-{d}.png", .{self.steps}) } };
        }
    };
}

/// A host lending one canvas and no device, as `test_host` lends nothing.
const canvas_host: application.Declaration = .{ .canvases = &.{.main}, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };

/// The host's gamepads' motors in the tests: which pads rumble now, as a real host's motors would run.
const RecordingPads = struct {
    rumbling: engine.utils.BoundedArray(engine.Input.Gamepad.Handle, 8) = .{},

    fn gamepads(self: *RecordingPads) engine.WindowSystem.Gamepads {
        return .{ .ctx = self, .vtab = &.{ .rumble = &rumble, .stop_rumble = &stopRumble } };
    }

    fn rumble(ctx: *anyopaque, pad: engine.Input.Gamepad.Handle, _: engine.WindowSystem.Gamepads.Rumble) engine.WindowSystem.Gamepads.Error!void {
        const self: *RecordingPads = @ptrCast(@alignCast(ctx));
        for (self.rumbling.constSlice()) |running| if (running.eql(pad)) return;
        self.rumbling.append(pad) catch unreachable;
    }

    fn stopRumble(ctx: *anyopaque, pad: engine.Input.Gamepad.Handle) engine.WindowSystem.Gamepads.Error!void {
        const self: *RecordingPads = @ptrCast(@alignCast(ctx));
        for (self.rumbling.constSlice(), 0..) |running, index| if (running.eql(pad)) {
            _ = self.rumbling.orderedRemove(index);
            return;
        };
    }
};

/// A fake game rumbling the first pad its input has, each step.
const Rumbling = struct {
    pub const declaration: application.Declaration = .{ .canvases = &.{.main}, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
    pads: engine.WindowSystem.Gamepads,
    pub fn onInit(self: *Rumbling, ctx: application.Context(declaration)) !void {
        self.pads = ctx.gamepads();
    }
    pub fn onDeinit(_: *Rumbling) void {}
    pub fn onUpdate(self: *Rumbling, input: engine.Input, _: std.Io.Duration) !application.Request {
        if (input.gamepads().len > 0) try self.pads.rumble(input.gamepads()[0], .{ .low = 1, .high = 0.5, .duration = .fromSeconds(1) });
        return .none;
    }
};

// A pad connected before play is the game's from its start, though its input was never fed the
// connection; what the game rumbles is stilled when it is paused and when its play stops.
test "the pads the host holds are the game's from its start, and what it rumbles is stilled on pause and stop" {
    const Session = PlaySession(canvas_host);
    var authored = Session.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var shown = imgui.Viewport.init(undefined, .b8g8r8a8_srgb);
    var motors: RecordingPads = .{};
    const ctx: Session.HostContext = .init(.{
        .allocator = std.testing.allocator,
        .io = std.testing.io,
        .assets = undefined,
        .environ = &environ,
        .args = &.{},
        .device = null,
        .mixer = null,
        .system_clipboard = .{ .ctx = undefined, .vtab = undefined },
        .system_gamepads = motors.gamepads(),
        .canvases = .initUndefined(),
    });
    const pad: engine.Input.Gamepad.Handle = .{ .value = 31 };
    var host_input: engine.InputState = .{};
    host_input.apply(.{ .gamepad_connected = .{ .gamepad = pad, .info = .{ .family = .xbox } } });

    var session: Session = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    try session.start(ctx, host_input.input(), application.library.Library(Rumbling, test_fingerprint, &.{}).entry(), undefined, &shown, .b8g8r8a8_srgb, Session.Scene2D, &authored, null, &diagnostics);
    _ = try session.tick(step_time);
    try std.testing.expectEqualSlices(engine.Input.Gamepad.Handle, &.{pad}, motors.rumbling.constSlice());

    try session.togglePause();
    try std.testing.expectEqual(@as(usize, 0), motors.rumbling.len);

    try session.togglePause();
    _ = try session.tick(step_time);
    try std.testing.expectEqual(@as(usize, 1), motors.rumbling.len);
    session.stop(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), motors.rumbling.len);
}

// The game's capture reaches the editor as a request, as `.quit` does; the session keeps the path as
// its own copy, which the game's next step writing over its buffer does not touch, and a play stopped
// before the frame drops what waited, with a warning each.
test "a capture the game asks for is the session's own copy, kept for its first canvas's next frame" {
    const Session = PlaySession(canvas_host);
    var authored = Session.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    // A canvas the game is lent and never draws into: no device is reached.
    var shown = imgui.Viewport.init(undefined, .b8g8r8a8_srgb);
    const ctx: Session.HostContext = .init(.{
        .allocator = std.testing.allocator,
        .io = std.testing.io,
        .assets = undefined,
        .environ = &environ,
        .args = &.{},
        .device = null,
        .mixer = null,
        .system_clipboard = .{ .ctx = undefined, .vtab = undefined },
        .system_gamepads = engine.WindowSystem.Gamepads.none,
        .canvases = .initUndefined(),
    });
    var session: Session = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    try session.start(ctx, no_input, application.library.Library(Capturing(&.{.main}), test_fingerprint, &.{}).entry(), undefined, &shown, .b8g8r8a8_srgb, Session.Scene2D, &authored, null, &diagnostics);

    const request = try session.tick(step_time);
    try std.testing.expectEqualStrings("step-1.png", request.capture.path);
    session.askCapture(request.capture);
    _ = try session.tick(step_time);
    try std.testing.expectEqual(@as(usize, 1), session.captures.paths.items.len);
    try std.testing.expectEqualStrings("step-1.png", session.captures.paths.items[0]);

    const log_level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = log_level;
    session.stop(std.testing.allocator);
    try std.testing.expect(!session.captures.isPending());
}

test "a capture asked by a game drawing no canvas is not kept" {
    var authored = TestSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: TestSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    try session.start(testHostContext(&environ), no_input, application.library.Library(Capturing(&.{}), test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics);
    defer session.stop(std.testing.allocator);
    const request = try session.tick(step_time);
    {
        const log_level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = log_level;
        session.askCapture(request.capture);
    }
    try std.testing.expect(!session.captures.isPending());
}

/// What a swapped game last counted, and how often it was reloaded: test-only globals, read after each
/// step, since the session sees the game only through its api. The count itself is the game's state.
var swap_seen: u32 = 0;
var swap_reloads: u32 = 0;

/// One game as two builds: the same state, different code.
const SwapBefore = struct {
    pub const declaration = test_host;
    count: u32,
    pub fn onInit(self: *@This(), _: application.Context(declaration)) !void {
        self.* = .{ .count = 0 };
        swap_reloads = 0;
    }
    pub fn onDeinit(_: *@This()) void {}
    pub fn onUpdate(self: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
        self.count += 1;
        swap_seen = self.count;
        return .none;
    }
};
const SwapAfter = struct {
    pub const declaration = test_host;
    count: u32,
    pub fn onInit(self: *@This(), _: application.Context(declaration)) !void {
        self.* = .{ .count = 0 };
    }
    pub fn onDeinit(_: *@This()) void {}
    pub fn onUpdate(self: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
        self.count += 10;
        swap_seen = self.count;
        return .none;
    }
    pub fn onReload(_: *@This()) !void {
        swap_reloads += 1;
    }
};
const SwapGrown = struct {
    pub const declaration = test_host;
    count: u32,
    lives: u32,
    pub fn onInit(self: *@This(), _: application.Context(declaration)) !void {
        self.* = .{ .count = 0, .lives = 3 };
    }
    pub fn onDeinit(_: *@This()) void {}
    pub fn onUpdate(_: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
        return .none;
    }
};
const SwapDrawing = struct {
    pub const declaration: application.Declaration = .{ .canvases = &.{.main}, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
    count: u32,
    pub fn onInit(self: *@This(), _: application.Context(declaration)) !void {
        self.* = .{ .count = 0 };
    }
    pub fn onDeinit(_: *@This()) void {}
    pub fn onUpdate(_: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
        return .none;
    }
};

test "a rebuilt game of the same layout plays on from where it was, reloaded once" {
    var authored = TestSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: TestSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    try session.start(testHostContext(&environ), no_input, application.library.Library(SwapBefore, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics);
    defer session.stop(std.testing.allocator);
    _ = try session.tick(step_time);
    _ = try session.tick(step_time);
    try std.testing.expectEqual(@as(u32, 2), swap_seen);

    try session.swap(application.library.Library(SwapAfter, test_fingerprint, &.{}).entry());
    try std.testing.expectEqual(@as(u32, 1), swap_reloads);
    _ = try session.tick(step_time);
    // The new code's step, on the old state.
    try std.testing.expectEqual(@as(u32, 12), swap_seen);
}

test "a rebuilt game whose state or declaration changed is refused, and plays on as it was" {
    var authored = TestSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: TestSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    try session.start(testHostContext(&environ), no_input, application.library.Library(SwapBefore, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, TestSession.Scene2D, &authored, null, &diagnostics);
    defer session.stop(std.testing.allocator);
    _ = try session.tick(step_time);
    try std.testing.expectError(error.LayoutChanged, session.swap(application.library.Library(SwapGrown, test_fingerprint, &.{}).entry()));
    try std.testing.expectError(error.DeclarationChanged, session.swap(application.library.Library(SwapDrawing, test_fingerprint, &.{}).entry()));
    _ = try session.tick(step_time);
    try std.testing.expectEqual(@as(u32, 2), swap_seen);
    try std.testing.expectEqual(@as(u32, 0), swap_reloads);
}

test "a game starts on a 3D scene being edited, served its save" {
    var authored = engine.scene3d.Scene3D.init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(.fromInt(0x00000000_0000_4000_8000_000000000001), .{ .tag = try .fromText("orb"), .transform = .identity });
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: TestSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    const api = application.library.Library(Starting, test_fingerprint, &.{}).entry();
    started_on = null;
    const edited: engine.asset.SceneHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b2);
    try session.start(testHostContext(&environ), no_input, api, undefined, null, .r8g8b8a8_srgb, engine.scene3d.Scene3D, &authored, edited, &diagnostics);
    defer session.stop(std.testing.allocator);
    try std.testing.expect(started_on.?.eql(edited));
    const served = session.current.?.served.bytes;
    try std.testing.expect(std.mem.indexOf(u8, served, "\"egg9.scene3d\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, served, "\"orb\"") != null);
}

/// A host that declares audio, as the editor does, lending a game a bus of a real mixer with no output:
/// the test renders the mixer itself, as an output's audio thread would. The mixer is imported inside
/// each test, the only code its module names it in (`editor/build.zig`'s test root).
const audio_host: application.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = true, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
const AudioSession = PlaySession(audio_host);

fn testAudioHostContext(environ: *const std.process.Environ.Map, mixer: engine.Audio) AudioSession.HostContext {
    return .init(.{
        .allocator = std.testing.allocator,
        .io = std.testing.io,
        .assets = undefined,
        .environ = environ,
        .args = &.{},
        .device = null,
        .mixer = mixer,
        .system_clipboard = null,
        .system_gamepads = null,
        .canvases = .initUndefined(),
    });
}

/// What the last `Noisy` was lent and made: test-only globals, as `counter_updates` is.
var noisy_root: ?engine.Audio.Bus.Handle = null;
var noisy_bus: ?engine.Audio.Bus.Handle = null;
var noisy_voice: ?engine.Audio.Voice.Handle = null;

/// A fake game playing a loud, endless sound into a bus of its own, all of which it forgets when it
/// stops: the sound is left to the mixer, so what ends the voice is the game's bus destroyed, not the
/// sound — destroying a sound stops its voices.
const Noisy = struct {
    pub const declaration = audio_host;
    pub fn onInit(_: *@This(), ctx: application.Context(declaration)) !void {
        const audio = ctx.audio();
        const samples: [64]i16 = @splat(std.math.maxInt(i16));
        const sound = try audio.createSound(.{ .channels = 1, .rate = 48_000, .samples = &samples });
        const bus = try audio.createBus(.{});
        noisy_root = audio.master();
        noisy_bus = bus;
        noisy_voice = try audio.play(.{ .sound = sound, .bus = bus, .looping = true });
    }
    pub fn onDeinit(_: *@This()) void {}
    pub fn onUpdate(_: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
        return .none;
    }
};

/// The largest magnitude in two blocks `mixer` — a `*Mixer` — renders: the second block's alone, past
/// any ramp the first ends.
fn renderLoudness(mixer: anytype) f32 {
    var out: [2 * 2 * 128]f32 = undefined;
    mixer.render(&out);
    var loudest: f32 = 0;
    for (out[out.len / 2 ..]) |sample| loudest = @max(loudest, @abs(sample));
    return loudest;
}

test "a game's audio is a bus of the host's mixer: paused with it, left paused by a step, and taken whole when it stops" {
    const Mixer = @import("mixer").Mixer;
    var mixer: Mixer = try .init(std.testing.allocator, .{});
    defer mixer.deinit();
    var authored = AudioSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: AudioSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    const host = mixer.audio();
    try session.start(testAudioHostContext(&environ, mixer.audio()), no_input, application.library.Library(Noisy, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, AudioSession.Scene2D, &authored, null, &diagnostics);
    var stopped = false;
    defer if (!stopped) session.stop(std.testing.allocator);

    // The game is rooted at a bus of its own under the host's root, not at the host's root.
    const root = noisy_root.?;
    try std.testing.expect(!root.eql(host.master()));
    try std.testing.expect(root.eql(session.current.?.audio.?.bus));
    try std.testing.expect(renderLoudness(&mixer) > 0.5);

    try session.togglePause();
    try std.testing.expectEqual(@as(f32, 0), renderLoudness(&mixer));
    session.step();
    _ = try session.tick(step_time);
    try std.testing.expectEqual(@as(f32, 0), renderLoudness(&mixer));
    try session.togglePause();
    try std.testing.expect(renderLoudness(&mixer) > 0.5);

    session.stop(std.testing.allocator);
    stopped = true;
    // The game's bus, the bus it made under it and the voice it left playing are gone with the play.
    try std.testing.expect(!host.isPlaying(noisy_voice.?));
    try std.testing.expectError(error.BusNotFound, host.setBusVolume(root, 1, .zero));
    try std.testing.expectError(error.BusNotFound, host.setBusVolume(noisy_bus.?, 1, .zero));
    try std.testing.expectEqual(@as(f32, 0), renderLoudness(&mixer));
    mixer.pump();
    // The sound the game forgot is the mixer's until it goes, freed by `mixer.deinit`.
}

/// A fake game making a bus of its own, and nothing else.
const Busy = struct {
    pub const declaration = audio_host;
    pub fn onInit(_: *@This(), ctx: application.Context(declaration)) !void {
        noisy_root = ctx.audio().master();
        noisy_bus = try ctx.audio().createBus(.{});
    }
    pub fn onDeinit(_: *@This()) void {}
    pub fn onUpdate(_: *@This(), _: engine.Input, _: std.Io.Duration) !application.Request {
        return .none;
    }
};

test "a game's bus its mixer has no room to pause stays as it was, and one it has no room to destroy goes once there is room" {
    const Mixer = @import("mixer").Mixer;
    // Room for two commands: the game's bus, and the bus the game makes under it.
    var mixer: Mixer = try .init(std.testing.allocator, .{ .command_capacity = 2 });
    defer mixer.deinit();
    var authored = AudioSession.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var session: AudioSession = .{};
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    const host = mixer.audio();
    try session.start(testAudioHostContext(&environ, mixer.audio()), no_input, application.library.Library(Busy, test_fingerprint, &.{}).entry(), undefined, null, .r8g8b8a8_srgb, AudioSession.Scene2D, &authored, null, &diagnostics);

    try std.testing.expectError(error.CommandQueueFull, session.togglePause());
    try std.testing.expect(!session.paused);
    {
        // A bus kept is a warning.
        const log_level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = log_level;
        session.stop(std.testing.allocator);
    }
    const root = noisy_root.?;
    _ = renderLoudness(&mixer);
    // Kept: still there, until a call finds room.
    try host.setBusVolume(root, 1, .zero);
    _ = renderLoudness(&mixer);
    session.destroyKeptBus();
    try std.testing.expectError(error.BusNotFound, host.setBusVolume(root, 1, .zero));
    try std.testing.expectError(error.BusNotFound, host.setBusVolume(noisy_bus.?, 1, .zero));
    try std.testing.expectEqual(null, session.kept_bus);
}
