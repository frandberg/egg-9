//! The runtime asset loader: manifest in, GPU resources out.
//!
//! Owned by the `Runtime`, reached by an app through `application.Context.assets` — see
//! `src/core/assets/Assets.zig` for the interface; the manager is its own adapter (`assets`), and
//! `install_root.zig` beside it says where an installation keeps its artifacts.
//!
//! Loading is explicit and counted: `loadTexture`/`loadShader`/`loadAtlas`/`loadFont`/`loadMesh`/`loadScene`/
//! `loadPrefab`/`loadTilemap`/`loadRig`/`loadRigClip`/`loadSound` do the work on the first load and take one more reference on every later one, `unload` drops a
//! reference and frees the asset at zero, and access (`texture`, `shaderCode`, …) never loads — see
//! `src/core/CLAUDE.md`. A load that fails keeps its error, which `wait` and `status` report, until
//! its last unload.
//!
//! **A load's work runs through the `std.Io` the manager is handed** — reading, decoding, mip levels —
//! and is finished on the manager's own thread (`finishLoads`, `wait`, `status`), where its textures
//! and sounds are made: see `src/runtime/CLAUDE.md`.
//!
//! **What is loaded can be reloaded** (`reloadChanged`), for an app that declared `reload_assets`:
//! the manifest read again, and each loaded asset whose files or metadata changed read again in
//! place, its count kept. Every load reads through `read`, so a reload is the same work as a first
//! load.

const std = @import("std");
const core = @import("core");
const math = @import("math");
const asset = @import("asset");

const Gpu = core.Gpu;

const Config = @import("config").Config;
const log = std.log.scoped(.runtime);

/// The resource an asset became. Access returns these directly, so nothing on the read path has to
/// consult the manifest.
const LoadedTexture = struct {
    handle: Gpu.Texture.Handle,
    size: math.Size2Du,
    /// The upload ticket covering this texture's copy. It is only resident once the transfer queue
    /// has passed this value — see `Manager.texture`.
    upload_ticket: u64,
};

/// An atlas owns its page, so the atlas's last unload destroys the texture with it — the page is not
/// a separate asset with a count of its own to keep in step with the atlas's.
const LoadedAtlas = struct {
    page: LoadedTexture,
    /// The page's normal map, when its metadata names one: owned the same way, one lifetime.
    normal_page: ?LoadedTexture,
    /// The parsed layout's backing store. Per-atlas rather than the manager's arena so that
    /// unloading actually reclaims it.
    arena: std.heap.ArenaAllocator,
    /// Heap-allocated so the pointer `Atlas` borrows stays valid when the map rehashes.
    layout: *asset.AtlasLayout,
};

/// A font owns its page, as an atlas does: one lifetime, one count.
const LoadedFont = struct {
    page: LoadedTexture,
    arena: std.heap.ArenaAllocator,
    /// Heap-allocated so the pointer `Font` borrows stays valid when the map rehashes.
    layout: *asset.FontLayout,
};

/// A mesh owns its buffers and its textures, as a font owns its page: one lifetime, one count.
const LoadedMesh = struct {
    vertices: Gpu.Buffer.Handle,
    indices: Gpu.Buffer.Handle,
    clusters: ?core.Assets.Mesh.Clusters,
    /// One per `layout.textures`, in the arena.
    textures: []Gpu.Texture.Handle,
    /// Its layout's and its texture list's backing store.
    arena: std.heap.ArenaAllocator,
    /// Heap-allocated so the pointer `Mesh` borrows stays valid when the map rehashes.
    layout: *asset.MeshLayout,
    /// The batch its last write rides in, which covers every write before it: resident once the GPU
    /// has passed it.
    upload_ticket: u64,
};

/// A collision mesh: its layout and its buffer, in memory, one lifetime.
const LoadedCollisionMesh = struct {
    /// Its layout's backing store.
    arena: std.heap.ArenaAllocator,
    /// Heap-allocated so the pointer `CollisionMesh` borrows stays valid when the map rehashes.
    layout: *asset.CollisionMeshLayout,
    /// Aligned for the `u32`s and `f32`s it is read as in place, in the manager's allocator.
    buffer: []align(4) u8,
};

const Loaded = union(asset.Kind) {
    texture: LoadedTexture,
    /// Kept resident so a pipeline can be rebuilt without re-reading the file. `entry_point` is the
    /// manager's own copy, not the manifest's: a reload replaces the manifest.
    shader: Gpu.Pipeline.ShaderCode,
    atlas: LoadedAtlas,
    /// The scene file as authored, owned by the manager's allocator. Kept resident until `unload`
    /// like shader code: `Scene.parse` copies everything out, so an app done with the bytes unloads
    /// them, and one that wants to parse them again keeps them.
    scene: []const u8,
    tilemap: Parsed(asset.Tilemap),
    /// A prefab file as authored — a scene file of its entities — kept as a scene's bytes are.
    prefab: []const u8,
    font: LoadedFont,
    /// An animator file as authored, kept as a scene's bytes are: the engine's to parse.
    animator: []const u8,
    mesh: LoadedMesh,
    collision_mesh: LoadedCollisionMesh,
    /// The mixer's sound, destroyed with the asset.
    sound: core.Assets.Sound,
    rig: Parsed(asset.Rig),
    rig_clip: Parsed(asset.RigClip),
};

/// A file of one of `asset`'s own formats parsed — a tilemap, a rig, a rig clip — and the arena its
/// strings and slices live in, per asset like an atlas layout, so unloading reclaims it.
fn Parsed(comptime T: type) type {
    return struct {
        arena: std.heap.ArenaAllocator,
        /// Its own allocation, outside the arena, so the pointer its accessor hands out stays valid
        /// when the map of loaded assets rehashes, and through a reload, which replaces what it holds.
        value: *T,
    };
}

/// The format's filter as the device names it.
fn toSamplerFilter(filter: asset.texture.Filter) Gpu.Sampler.Filter {
    return switch (filter) {
        .linear => .linear,
        .nearest => .nearest,
    };
}

const max_shader_bytes: usize = 16 * 1024 * 1024;

pub fn Manager(comptime config: Config) type {
    return struct {
        const Self = @This();

        /// What reading the manifest fails with: out of memory, and a manifest unreadable or invalid.
        pub const ManifestError = std.mem.Allocator.Error || error{ AssetManifestUnreadable, AssetManifestInvalid };
        /// What `openRoot` fails with: `ManifestError`, and an asset still loaded from the old root.
        pub const OpenRootError = ManifestError || error{AssetsStillLoaded};
        /// What a `load*` call fails with at once, taking no reference: a handle the manifest lacks,
        /// and out of memory.
        pub const StartError = std.mem.Allocator.Error || error{AssetNotFound};
        /// What a load fails with once started, as `wait` and `status` report it: reading the artifact
        /// (whole, or a shader's words), a handle the manifest lacks, a shader, a tilemap, a rig, a rig
        /// clip or a sound that is malformed — and with a device, uploading and decoding an image, an atlas's, a font's or a
        /// mesh's layout and pages, and a mesh's buffer; without one, `AssetNeedsGpu` for what must be
        /// uploaded.
        pub const LoadError = std.Io.Dir.ReadFileAllocError || std.Io.File.Reader.SizeError || std.Io.Reader.Error || error{ AssetNotFound, ShaderArtifactInvalid, TilemapInvalid, RigInvalid, RigClipInvalid } || asset.SoundClip.ParseError || (if (config.hasGpu())
            Gpu.Context.Error || asset.TextureImage.ParseError || asset.MeshLayout.BufferError || error{ TextureImageFormatMismatch, AtlasLayoutInvalid, AtlasLayoutUnreadable, FontLayoutInvalid, FontLayoutUnreadable, MeshLayoutInvalid, MeshLayoutUnreadable, AtlasNormalPageSizeMismatch }
        else
            error{AssetNeedsGpu}) || asset.CollisionMeshLayout.BufferError || error{ CollisionMeshLayoutInvalid, CollisionMeshLayoutUnreadable };
        /// What `wait` and `status` fail with: the load's own error, the device's while it waits for
        /// an upload, and an asset not loaded.
        pub const WaitError = LoadError || error{AssetNotLoaded};
        /// What `loadSound` fails with at once: `StartError`, and a manager with no audio.
        pub const SoundStartError = StartError || error{AssetNeedsAudio};

        allocator: std.mem.Allocator,
        io: std.Io,
        /// Present only when the platform has a GPU. The texture and atlas operations are compile errors
        /// otherwise; shaders and scenes work headless.
        gpu: if (config.hasGpu()) Gpu.Context else void,
        /// What sounds are made in, or `null` for a manager whose program has no audio: its sound loads
        /// fail with `error.AssetNeedsAudio`. Called only on the manager's thread, as the mixer asks.
        audio: ?core.Audio,
        /// The artifact root and the manifest's path: for the manager's life.
        arena: std.heap.ArenaAllocator,
        /// Everything `manifest` borrows, including the JSON-parsed strings: replaced with it by a reload.
        manifest_arena: std.heap.ArenaAllocator,
        manifest: asset.Manifest,
        artifact_root: []const u8,
        manifest_path: []const u8,
        /// When the manifest was last read, as its file says: what `reloadIfChanged` compares.
        manifest_modified: ?std.Io.Timestamp = null,
        /// How many reloads replaced something (`core.Assets.revision`).
        revision: u64 = 0,
        loaded: std.AutoHashMapUnmanaged(asset.Handle, Counted) = .empty,
        /// Meshes' triangles read into memory (`loadMeshTriangles`), counted apart from the meshes.
        triangles: std.AutoHashMapUnmanaged(asset.MeshHandle, HeldTriangles) = .empty,

        /// A mesh's triangles and the loads of them not yet balanced by an unload. What they were read
        /// from is kept, the buffer's name beside its layout, so a reload can tell whether they changed.
        const HeldTriangles = struct {
            references: u32,
            read: ReadTriangles,
        };

        const ReadTriangles = struct {
            arena: std.heap.ArenaAllocator,
            triangles: core.Assets.MeshTriangles,
            buffer: []const u8,
        };

        /// What `loadMeshTriangles` fails with: a handle the manifest lacks, reading the mesh's layout
        /// and buffer, and the buffer refused as a mesh's load refuses it.
        pub const TrianglesError = std.mem.Allocator.Error || std.Io.Dir.ReadFileAllocError || asset.MeshLayout.BufferError || error{ AssetNotFound, MeshLayoutInvalid, MeshLayoutUnreadable };

        /// A loaded asset and the number of loads not yet balanced by an `unload`. Counted because two
        /// owners can hold one asset without knowing about each other — an editor and the game it
        /// hosts — and the manager is the one place both go through (`src/core/CLAUDE.md`).
        const Counted = struct {
            references: u32,
            state: union(enum) {
                loading: *Pending,
                ready: Loaded,
                /// What its owners are told until the last of them unloads it: one load's failure,
                /// not the file's, so a load after that reads it again.
                failed: LoadError,
            },
        };

        /// A load not yet finished: started by its first `load*`, its work run through `io` — on a
        /// thread of its pool, on an event loop, or within the call when the `Io` runs work inline —
        /// and finished on the manager's thread (`finishLoads`, `wait`, `status`), where what it made
        /// reaches the device. Heap-allocated, since the work holds it.
        const Pending = struct {
            job: Job,
            future: std.Io.Future(void),
            /// Set by the work as its last act, once `prepared` holds what it made.
            done: std.atomic.Value(bool) = .init(false),
            /// `error.Canceled` until the work sets it: what a load abandoned before its work ran made.
            prepared: LoadError!Prepared = error.Canceled,
        };

        /// What a load needs of its manifest entry, copied when it starts: a reload replaces the
        /// manifest while the work runs, and the work touches nothing of the manager's.
        const Job = struct {
            handle: asset.Handle,
            /// The artifact's path, resolved against the root.
            path: []u8,
            metadata: union(enum) {
                none,
                texture: asset.texture.MetaData,
                atlas: struct { color_space: asset.texture.ColorSpace, compression: asset.texture.Compression, normal_map: ?[]u8 },
                shader: [:0]u8,
            },

            fn deinit(self: Job, allocator: std.mem.Allocator) void {
                allocator.free(self.path);
                switch (self.metadata) {
                    .atlas => |metadata| if (metadata.normal_map) |normal_map| allocator.free(normal_map),
                    .shader => |entry_point| allocator.free(entry_point),
                    .none, .texture => {},
                }
            }
        };

        /// What a load's work made, before anything reaches the device: what needs none is done.
        const Prepared = union(enum) {
            ready: Loaded,
            texture: PreparedImage,
            atlas: struct { arena: std.heap.ArenaAllocator, layout: *asset.AtlasLayout, page: PreparedImage, normal_page: ?PreparedImage },
            font: struct { arena: std.heap.ArenaAllocator, layout: *asset.FontLayout, page: PreparedImage },
            /// Its buffer as the file holds it, and a page per texture, in the manager's allocator.
            mesh: struct { arena: std.heap.ArenaAllocator, layout: *asset.MeshLayout, buffer: []u8, pages: []PreparedImage },
            /// Its frames read out of the file, in the manager's allocator, for the mixer to copy.
            sound: struct { channels: u8, rate: u32, samples: []i16 },
        };

        /// A baked texture read and checked, ready to upload: `image` is a view of `bytes`.
        const PreparedImage = struct {
            bytes: []u8,
            image: asset.TextureImage,

            fn deinit(self: *PreparedImage, allocator: std.mem.Allocator) void {
                allocator.free(self.bytes);
            }
        };

        /// `artifact_root` is the directory holding `manifest.json` and the artifacts it names. Both it and
        /// the manifest's contents are copied, so the caller's strings need not outlive this call.
        /// `allocator` must be thread-safe: a load's work allocates from it wherever `io` runs it.
        /// `audio`, where sounds are made, is called on the thread this manager's own calls are made on;
        /// `null` refuses sound loads.
        pub fn init(
            allocator: std.mem.Allocator,
            io: std.Io,
            gpu: if (config.hasGpu()) Gpu.Context else void,
            audio: ?core.Audio,
            artifact_root: []const u8,
        ) ManifestError!Self {
            var arena: std.heap.ArenaAllocator = .init(allocator);
            errdefer arena.deinit();

            const owned_root = try arena.allocator().dupe(u8, artifact_root);
            const manifest_path = try std.fs.path.join(arena.allocator(), &.{ owned_root, asset.manifest_file_name });

            const changed = readModifiedTime(io, manifest_path);
            var manifest_arena: std.heap.ArenaAllocator = .init(allocator);
            errdefer manifest_arena.deinit();
            const manifest = readManifest(io, manifest_arena.allocator(), manifest_path) catch |err| {
                if (err != error.OutOfMemory) log.warn("asset manifest '{s}': {t}", .{ manifest_path, err });
                return err;
            };

            return .{
                .allocator = allocator,
                .io = io,
                .gpu = gpu,
                .audio = audio,
                .arena = arena,
                .manifest_arena = manifest_arena,
                .manifest = manifest,
                .artifact_root = owned_root,
                .manifest_path = manifest_path,
                .manifest_modified = changed,
            };
        }

        /// The manifest at `path`, or why not — logged by the caller, at its own level: fatal at
        /// startup, a warning for a reload, which may have caught an install half written.
        fn readManifest(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !asset.Manifest {
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(asset.max_source_bytes)) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => return error.AssetManifestUnreadable,
            };
            return asset.Manifest.parse(allocator, bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| e,
                else => error.AssetManifestInvalid,
            };
        }

        fn readModifiedTime(io: std.Io, path: []const u8) ?std.Io.Timestamp {
            const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch return null;
            return stat.mtime;
        }

        /// Frees everything still loaded, whatever its count: the owners are going away with the
        /// manager.
        pub fn deinit(self: *Self) void {
            var it = self.loaded.valueIterator();
            while (it.next()) |entry| self.releaseState(entry);
            self.loaded.deinit(self.allocator);
            var held = self.triangles.valueIterator();
            while (held.next()) |entry| entry.read.arena.deinit();
            self.triangles.deinit(self.allocator);
            self.manifest_arena.deinit();
            self.arena.deinit();
            self.* = undefined;
        }

        /// What an entry holds, given up: a resource released, a load abandoned.
        fn releaseState(self: *Self, counted: *Counted) void {
            switch (counted.state) {
                .loading => |pending| {
                    // Its work stops at its next cancelation point, or runs to its end: either way it
                    // has stopped when this returns.
                    pending.future.cancel(self.io);
                    if (pending.prepared) |prepared| self.freePrepared(prepared) else |_| {}
                    pending.job.deinit(self.allocator);
                    self.allocator.destroy(pending);
                },
                .ready => |resource| self.release(resource),
                .failed => {},
            }
        }

        fn release(self: *Self, resource: Loaded) void {
            switch (resource) {
                .texture => |loaded_texture| if (comptime config.hasGpu()) self.gpu.destroyTexture(loaded_texture.handle),
                .shader => |shader| {
                    self.allocator.free(shader.spirv);
                    self.allocator.free(shader.msl);
                    self.allocator.free(shader.entry_point);
                },
                .atlas => |loaded_atlas| {
                    if (comptime config.hasGpu()) {
                        self.gpu.destroyTexture(loaded_atlas.page.handle);
                        if (loaded_atlas.normal_page) |normal_page| self.gpu.destroyTexture(normal_page.handle);
                    }
                    var arena = loaded_atlas.arena;
                    arena.deinit();
                },
                .font => |loaded_font| {
                    if (comptime config.hasGpu()) self.gpu.destroyTexture(loaded_font.page.handle);
                    var arena = loaded_font.arena;
                    arena.deinit();
                },
                .mesh => |loaded_mesh| {
                    if (comptime config.hasGpu()) {
                        self.gpu.destroyBuffer(loaded_mesh.vertices);
                        self.gpu.destroyBuffer(loaded_mesh.indices);
                        if (loaded_mesh.clusters) |clusters| self.gpu.destroyBuffer(clusters.buffer);
                        for (loaded_mesh.textures) |handle| self.gpu.destroyTexture(handle);
                    }
                    var arena = loaded_mesh.arena;
                    arena.deinit();
                },
                .collision_mesh => |loaded| {
                    self.allocator.free(loaded.buffer);
                    var arena = loaded.arena;
                    arena.deinit();
                },
                .scene, .prefab, .animator => |bytes| self.allocator.free(bytes),
                inline .tilemap, .rig, .rig_clip => |parsed| {
                    var arena = parsed.arena;
                    arena.deinit();
                    self.allocator.destroy(parsed.value);
                },
                .sound => |loaded| self.destroySound(loaded.handle),
            }
        }

        /// `handle` destroyed in the mixer, its voices stopped. A queue to the audio thread too full to take
        /// it leaves it to the mixer, which frees what it holds when it goes.
        fn destroySound(self: *Self, handle: core.Audio.Sound.Handle) void {
            self.audio.?.destroySound(handle) catch |err| switch (err) {
                error.CommandQueueFull => log.warn("a sound asset could not be destroyed: the queue to the audio thread is full; the mixer frees it when it goes", .{}),
                // Destroyed by someone else: the handle `Assets.sound` hands out is the asset's alone.
                else => log.err("a sound asset could not be destroyed: {t}", .{err}),
            };
        }

        /// Take one more reference to `handle` if it is already loaded. Every `load*` starts here, so a
        /// later load costs a lookup and never repeats the work.
        fn addReference(self: *Self, handle: asset.Handle) bool {
            const entry = self.loaded.getPtr(handle) orelse return false;
            entry.references += 1;
            return true;
        }

        /// The resource `handle` became, or `null` while it is not loaded or its load failed.
        fn findResource(self: *const Self, handle: asset.Handle) ?Loaded {
            const entry = self.loaded.get(handle) orelse return null;
            return switch (entry.state) {
                .ready => |resource| resource,
                .loading, .failed => null,
            };
        }

        /// The resource `handle` became, or its load's error, or `error.AssetNotLoaded` — its load
        /// finished first, waiting for its work if `wait_for_work`, else only if its work is done;
        /// `null` while it is still working.
        fn findLoad(self: *Self, handle: asset.Handle, wait_for_work: bool) WaitError!?Loaded {
            const counted = self.loaded.getPtr(handle) orelse return error.AssetNotLoaded;
            if (counted.state == .loading) {
                if (!wait_for_work and !counted.state.loading.done.load(.acquire)) return null;
                self.finish(counted);
            }
            return switch (counted.state) {
                .ready => |resource| resource,
                .failed => |err| err,
                .loading => unreachable,
            };
        }

        /// Decodes and uploads the texture on the first load; every later load takes one more reference
        /// and returns at once. Each load is balanced by one `unload`.
        ///
        /// This is where the cost lives — a PNG decode plus a staging upload — which is exactly why it is
        /// separate from `texture`. Call it off the hot path.
        pub fn loadTexture(self: *Self, handle: asset.TextureHandle) StartError!void {
            if (comptime !config.hasGpu()) {
                @compileError("Texture assets require gpu to be configured.");
            }
            try self.loadCounted(.{ .texture = handle });
        }

        /// The first load of `handle` starts its work (`work`) and records it with one reference;
        /// every later one takes another reference.
        fn loadCounted(self: *Self, handle: asset.Handle) StartError!void {
            if (self.addReference(handle)) return;
            const entry = try self.findEntry(handle);
            try self.loaded.ensureUnusedCapacity(self.allocator, 1);
            const pending = try self.allocator.create(Pending);
            errdefer self.allocator.destroy(pending);
            pending.* = .{ .job = try self.makeJob(handle, entry), .future = undefined };
            pending.future = self.io.async(work, .{ pending, self.allocator, self.io });
            self.loaded.putAssumeCapacity(handle, .{ .references = 1, .state = .{ .loading = pending } });
        }

        /// A load's work, on whatever runs it: everything up to the device, into `pending.prepared`.
        /// Touches only the job, the allocator — which is why it must be thread-safe — and `io`.
        fn work(pending: *Pending, allocator: std.mem.Allocator, io: std.Io) void {
            pending.prepared = prepare(allocator, io, &pending.job);
            pending.done.store(true, .release);
        }

        /// Finish every load whose work is done: what it made brought to the device, on this thread,
        /// and recorded ready or failed. The runtime calls it once a frame, before the app's update. How
        /// many were finished.
        pub fn finishLoads(self: *Self) usize {
            var finished: usize = 0;
            var entries = self.loaded.valueIterator();
            while (entries.next()) |counted| switch (counted.state) {
                .loading => |pending| if (pending.done.load(.acquire)) {
                    self.finish(counted);
                    finished += 1;
                },
                .ready, .failed => {},
            };
            return finished;
        }

        /// Finish every load still working, waiting for each.
        fn finishAll(self: *Self) void {
            var entries = self.loaded.valueIterator();
            while (entries.next()) |counted| if (counted.state == .loading) self.finish(counted);
        }

        /// `counted`'s load, finished: its work awaited — instant once it is done — and what it made
        /// brought to the device.
        fn finish(self: *Self, counted: *Counted) void {
            const pending = counted.state.loading;
            pending.future.await(self.io);
            counted.state = if (pending.prepared) |prepared|
                if (self.upload(prepared)) |resource| .{ .ready = resource } else |err| .{ .failed = err }
            else |err|
                .{ .failed = err };
            pending.job.deinit(self.allocator);
            self.allocator.destroy(pending);
        }

        /// What `entry` names, as a load's work needs it.
        fn makeJob(self: *const Self, handle: asset.Handle, entry: *const asset.Manifest.Entry) std.mem.Allocator.Error!Job {
            const path = try self.resolve(entry.artifact_path);
            errdefer self.allocator.free(path);
            return .{ .handle = handle, .path = path, .metadata = switch (entry.metadata) {
                .texture => |metadata| .{ .texture = metadata },
                .atlas => |metadata| .{ .atlas = .{
                    .color_space = metadata.color_space,
                    .compression = metadata.compression,
                    .normal_map = if (metadata.normal_map) |normal_map| try self.allocator.dupe(u8, normal_map) else null,
                } },
                .shader => |metadata| .{ .shader = try self.allocator.dupeSentinel(u8, metadata.entry_point, 0) },
                .scene, .tilemap, .prefab, .font, .animator, .mesh, .collision_mesh, .sound, .rig, .rig_clip => .none,
            } };
        }

        /// What `handle`'s artifacts become, read from the manifest as it is now and within the call:
        /// the work of a reload.
        fn read(self: *Self, handle: asset.Handle) LoadError!Loaded {
            const job = try self.makeJob(handle, try self.findEntry(handle));
            defer job.deinit(self.allocator);
            return self.upload(try prepare(self.allocator, self.io, &job));
        }

        /// Everything a load does before the device: reading and parsing.
        fn prepare(allocator: std.mem.Allocator, io: std.Io, job: *const Job) LoadError!Prepared {
            return switch (job.handle) {
                .texture => if (comptime config.hasGpu()) .{
                    .texture = try prepareImage(allocator, io, job.path, asset.TextureImage.chooseColorFormat(job.metadata.texture.color_space, job.metadata.texture.compression)),
                } else error.AssetNeedsGpu,
                .atlas => if (comptime config.hasGpu()) try prepareAtlas(allocator, io, job) else error.AssetNeedsGpu,
                .font => if (comptime config.hasGpu()) try prepareFont(allocator, io, job) else error.AssetNeedsGpu,
                .mesh => if (comptime config.hasGpu()) try prepareMesh(allocator, io, job) else error.AssetNeedsGpu,
                .shader => .{ .ready = .{ .shader = try readShader(allocator, io, job) } },
                .scene => .{ .ready = .{ .scene = try readSceneFile(allocator, io, job) } },
                .prefab => .{ .ready = .{ .prefab = try readSceneFile(allocator, io, job) } },
                .animator => .{ .ready = .{ .animator = try readSceneFile(allocator, io, job) } },
                .tilemap => .{ .ready = .{ .tilemap = try readParsed(asset.Tilemap, allocator, io, job.path) } },
                .rig => .{ .ready = .{ .rig = try readParsed(asset.Rig, allocator, io, job.path) } },
                .rig_clip => .{ .ready = .{ .rig_clip = try readParsed(asset.RigClip, allocator, io, job.path) } },
                .collision_mesh => .{ .ready = .{ .collision_mesh = try readCollisionMesh(allocator, io, job.path) } },
                .sound => try readSound(allocator, io, job.path),
            };
        }

        /// What `prepared` holds, brought to the device: its images uploaded, consumed either way.
        fn upload(self: *Self, prepared: Prepared) LoadError!Loaded {
            switch (prepared) {
                .ready => |resource| return resource,
                .texture => |image| {
                    if (comptime !config.hasGpu()) unreachable;
                    var owned = image;
                    defer owned.deinit(self.allocator);
                    return .{ .texture = try self.uploadImage(&owned) };
                },
                .atlas => |made| {
                    if (comptime !config.hasGpu()) unreachable;
                    var arena = made.arena;
                    errdefer arena.deinit();
                    var page = made.page;
                    defer page.deinit(self.allocator);
                    var normal_image = made.normal_page;
                    defer if (normal_image) |*normals| normals.deinit(self.allocator);
                    const loaded_page = try self.uploadImage(&page);
                    errdefer self.gpu.destroyTexture(loaded_page.handle);
                    const normal_page = if (normal_image) |*normals| try self.uploadImage(normals) else null;
                    return .{ .atlas = .{ .page = loaded_page, .normal_page = normal_page, .arena = arena, .layout = made.layout } };
                },
                .font => |made| {
                    if (comptime !config.hasGpu()) unreachable;
                    var arena = made.arena;
                    errdefer arena.deinit();
                    var page = made.page;
                    defer page.deinit(self.allocator);
                    return .{ .font = .{ .page = try self.uploadImage(&page), .arena = arena, .layout = made.layout } };
                },
                .mesh => |made| {
                    if (comptime !config.hasGpu()) unreachable;
                    var arena = made.arena;
                    errdefer arena.deinit();
                    defer self.allocator.free(made.buffer);
                    // Defers run last first: the pages, then the list of them.
                    defer self.allocator.free(made.pages);
                    defer for (made.pages) |*page| page.deinit(self.allocator);
                    return .{ .mesh = try self.uploadMesh(&arena, made.layout, made.buffer, made.pages) };
                },
                .sound => |made| {
                    defer self.allocator.free(made.samples);
                    // A clip is checked against the bounds the mixer refuses by (`readSound`; asserted equal
                    // below), so making it fails only for want of memory.
                    const handle = self.audio.?.createSound(.{ .channels = made.channels, .rate = made.rate, .samples = made.samples }) catch |err| switch (err) {
                        error.OutOfMemory => |e| return e,
                        else => unreachable,
                    };
                    const frames: u64 = made.samples.len / made.channels;
                    const nanoseconds = frames * std.time.ns_per_s / made.rate;
                    return .{ .sound = .{ .handle = handle, .channels = made.channels, .duration = .fromNanoseconds(@intCast(nanoseconds)) } };
                },
            }
        }

        /// What a load's work made, freed: for a load abandoned before it reached the device.
        fn freePrepared(self: *Self, prepared: Prepared) void {
            switch (prepared) {
                .ready => |resource| self.release(resource),
                .texture => |image| {
                    var owned = image;
                    owned.deinit(self.allocator);
                },
                .atlas => |made| {
                    var arena = made.arena;
                    arena.deinit();
                    var page = made.page;
                    page.deinit(self.allocator);
                    if (made.normal_page) |normal_page| {
                        var normals = normal_page;
                        normals.deinit(self.allocator);
                    }
                },
                .font => |made| {
                    var arena = made.arena;
                    arena.deinit();
                    var page = made.page;
                    page.deinit(self.allocator);
                },
                .mesh => |made| {
                    var arena = made.arena;
                    arena.deinit();
                    self.allocator.free(made.buffer);
                    for (made.pages) |*page| page.deinit(self.allocator);
                    self.allocator.free(made.pages);
                },
                .sound => |made| self.allocator.free(made.samples),
            }
        }

        /// Read a baked texture artifact (`asset.TextureImage`): its texels and every mip level are
        /// the build's, so a load decodes and computes nothing. Shared by textures, atlas pages, font
        /// pages and mesh pages — a page is an ordinary texture, it just belongs to the atlas, the font
        /// or the mesh rather than to an asset of its own.
        ///
        /// `expected` is the format the asset's metadata says the texture is in — its color space and
        /// compression, or `r8_unorm` for a font's distance page — or null where the texture says it
        /// alone (a mesh's page, baked in its role's color space). An artifact in another format was baked from other
        /// metadata, and is refused rather than drawn in the wrong encoding.
        fn prepareImage(allocator: std.mem.Allocator, io: std.Io, path: []const u8, expected: ?asset.TextureImage.Format) !PreparedImage {
            const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(asset.TextureImage.max_bytes));
            errdefer allocator.free(bytes);
            const image = asset.TextureImage.parse(bytes) catch |err| {
                log.warn("texture '{s}' is no texture this build reads: {t}", .{ path, err });
                return err;
            };
            if (expected) |format| if (image.format != format) {
                log.warn("texture '{s}' is {t}, its asset {t}: it was baked from other metadata", .{ path, image.format, format });
                return error.TextureImageFormatMismatch;
            };
            return .{ .bytes = bytes, .image = image };
        }

        /// Create the texture an image becomes and stage the upload of every level in one write.
        fn uploadImage(self: *Self, prepared: *const PreparedImage) !LoadedTexture {
            if (comptime !config.hasGpu()) {
                @compileError("Texture assets require gpu to be configured.");
            }
            const image = prepared.image;
            const size: math.Size2Du = .{ .width = image.size.w, .height = image.size.h };
            const gpu_texture = try self.gpu.createTexture(.{
                .size = size,
                .format = switch (image.format) {
                    .rgba8_srgb => .r8g8b8a8_srgb,
                    .rgba8_unorm => .r8g8b8a8_unorm,
                    .r8_unorm => .r8_unorm,
                    .bc7_srgb => .bc7_srgb_block,
                    .bc7_unorm => .bc7_unorm_block,
                },
                .mip_levels = image.levels,
            });
            errdefer self.gpu.destroyTexture(gpu_texture);

            try self.uploadLevels(gpu_texture, image);

            // Staged, not yet copied. The ticket names the batch this upload rides in, so access can tell
            // whether the GPU has actually finished with it.
            return .{ .handle = gpu_texture, .size = size, .upload_ticket = self.gpu.pendingUploadTicket() };
        }

        /// Reads an atlas's layout and uploads the page image the layout names. Counted, like
        /// `loadTexture`.
        pub fn loadAtlas(self: *Self, handle: asset.AtlasHandle) StartError!void {
            if (comptime !config.hasGpu()) {
                @compileError("Atlas assets require gpu to be configured.");
            }
            try self.loadCounted(.{ .atlas = handle });
        }

        fn prepareAtlas(allocator: std.mem.Allocator, io: std.Io, job: *const Job) !Prepared {
            const metadata = job.metadata.atlas;

            var arena: std.heap.ArenaAllocator = .init(allocator);
            errdefer arena.deinit();

            const bytes = std.Io.Dir.cwd().readFileAlloc(io, job.path, arena.allocator(), .limited(asset.max_source_bytes)) catch |err| switch (err) {
                // Abandoned by its last unload: no fault of the file's.
                error.OutOfMemory, error.Canceled => |e| return e,
                else => {
                    log.warn("atlas layout '{s}': {t}", .{ job.path, err });
                    return error.AtlasLayoutUnreadable;
                },
            };

            const layout = try arena.allocator().create(asset.AtlasLayout);
            layout.* = asset.AtlasLayout.parse(arena.allocator(), bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("atlas layout '{s}' is malformed: {t}", .{ job.path, err });
                    return error.AtlasLayoutInvalid;
                },
            };

            // `meta.image` is relative to the directory holding the layout, which is the rule this family
            // of formats documents — so the baked page sits beside the layout artifact. The build bakes
            // it there using this same function, which is why it is shared rather than written out twice.
            const page_path = try asset.makeAtlasPagePath(allocator, job.path, layout.meta.image);
            defer allocator.free(page_path);

            var page = try prepareImage(allocator, io, page_path, asset.TextureImage.chooseColorFormat(metadata.color_space, metadata.compression));
            errdefer page.deinit(allocator);

            // The normal map is data, not color: linear whatever the page's color space says, or a
            // normal's bytes would be decoded as light and every surface would face the wrong way
            // (`src/runtime/CLAUDE.md`). Baked as deep as the page, since the sprites sit alike in it.
            const normal_page: ?PreparedImage = if (metadata.normal_map) |normal_map| made: {
                const normal_path = try asset.makeAtlasPagePath(allocator, job.path, normal_map);
                defer allocator.free(normal_path);
                var normals = try prepareImage(allocator, io, normal_path, asset.TextureImage.chooseColorFormat(.linear, metadata.compression));
                const normal_size = normals.image.size;
                const page_size = page.image.size;
                if (normal_size.w != page_size.w or normal_size.h != page_size.h) {
                    normals.deinit(allocator);
                    log.warn("atlas '{s}': its normal map is {d}x{d}, its page {d}x{d}", .{ job.path, normal_size.w, normal_size.h, page_size.w, page_size.h });
                    return error.AtlasNormalPageSizeMismatch;
                }
                break :made normals;
            } else null;
            return .{ .atlas = .{ .arena = arena, .layout = layout, .page = page, .normal_page = normal_page } };
        }

        /// The loaded atlas, or `null` until its page is resident. Never loads and never fails, like
        /// `texture`.
        pub fn atlas(self: *const Self, handle: asset.AtlasHandle) ?core.Assets.Atlas {
            if (comptime !config.hasGpu()) {
                @compileError("Atlas assets require gpu to be configured.");
            }
            const loaded = self.findResource(.{ .atlas = handle }) orelse return null;
            const completed = self.gpu.completedUploads() catch return null;
            if (loaded.atlas.page.upload_ticket > completed) return null;
            if (loaded.atlas.normal_page) |normal_page| if (normal_page.upload_ticket > completed) return null;
            const metadata = (self.findEntry(.{ .atlas = handle }) catch return null).metadata.atlas;
            return .{
                .page = loaded.atlas.page.handle,
                .normal_page = if (loaded.atlas.normal_page) |normal_page| normal_page.handle else null,
                .layout = loaded.atlas.layout,
                .pixels_per_unit = metadata.pixels_per_unit,
                .filter = toSamplerFilter(metadata.filter),
            };
        }

        /// Reads a font's layout and uploads the distance-field page it names. Counted, like
        /// `loadTexture`; the page is always mipped, as deep as its glyphs' padding allows.
        pub fn loadFont(self: *Self, handle: asset.FontHandle) StartError!void {
            if (comptime !config.hasGpu()) {
                @compileError("Font assets require gpu to be configured.");
            }
            try self.loadCounted(.{ .font = handle });
        }

        fn prepareFont(allocator: std.mem.Allocator, io: std.Io, job: *const Job) !Prepared {
            var arena: std.heap.ArenaAllocator = .init(allocator);
            errdefer arena.deinit();

            const bytes = std.Io.Dir.cwd().readFileAlloc(io, job.path, arena.allocator(), .limited(asset.max_source_bytes)) catch |err| switch (err) {
                // Abandoned by its last unload: no fault of the file's.
                error.OutOfMemory, error.Canceled => |e| return e,
                else => {
                    log.warn("font layout '{s}': {t}", .{ job.path, err });
                    return error.FontLayoutUnreadable;
                },
            };
            const layout = try arena.allocator().create(asset.FontLayout);
            // The baker wrote it through the same format; this catches an artifact edited behind its back.
            layout.* = asset.FontLayout.parse(arena.allocator(), bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("font layout '{s}' is malformed: {t}", .{ job.path, err });
                    return error.FontLayoutInvalid;
                },
            };

            // Beside the layout, as the build put it (`makePagePath`).
            const page_path = try asset.makePagePath(allocator, job.path, layout.page);
            defer allocator.free(page_path);
            // A distance page is `r8_unorm`, one byte a texel read as it was written: a distance is data,
            // not color, and decoding it as sRGB would move every edge (`src/runtime/CLAUDE.md`).
            const page = try prepareImage(allocator, io, page_path, .r8_unorm);
            return .{ .font = .{ .arena = arena, .layout = layout, .page = page } };
        }

        /// The loaded font, or `null` until its page is resident. Never loads and never fails.
        pub fn font(self: *const Self, handle: asset.FontHandle) ?core.Assets.Font {
            if (comptime !config.hasGpu()) {
                @compileError("Font assets require gpu to be configured.");
            }
            const loaded = self.findResource(.{ .font = handle }) orelse return null;
            const completed = self.gpu.completedUploads() catch return null;
            if (loaded.font.page.upload_ticket > completed) return null;
            return .{ .page = loaded.font.page.handle, .layout = loaded.font.layout };
        }

        /// Reads a mesh's layout and buffer and uploads them, with a texture per page its layout names.
        /// Counted, like `loadTexture`.
        pub fn loadMesh(self: *Self, handle: asset.MeshHandle) StartError!void {
            if (comptime !config.hasGpu()) {
                @compileError("Mesh assets require gpu to be configured.");
            }
            try self.loadCounted(.{ .mesh = handle });
        }

        fn prepareMesh(allocator: std.mem.Allocator, io: std.Io, job: *const Job) !Prepared {
            var arena: std.heap.ArenaAllocator = .init(allocator);
            errdefer arena.deinit();
            const files = try readMeshFiles(arena.allocator(), allocator, io, job.path);
            const layout = files.layout;
            const buffer = files.buffer;
            errdefer allocator.free(buffer);

            const pages = try allocator.alloc(PreparedImage, layout.textures.len);
            var made: usize = 0;
            errdefer {
                for (pages[0..made]) |*page| page.deinit(allocator);
                allocator.free(pages);
            }
            for (layout.textures) |texture_page| {
                const page_path = try asset.makePagePath(allocator, job.path, texture_page.page);
                defer allocator.free(page_path);
                pages[made] = try prepareImage(allocator, io, page_path, null);
                made += 1;
            }
            return .{ .mesh = .{ .arena = arena, .layout = layout, .buffer = buffer, .pages = pages } };
        }

        /// Create a mesh's buffers and textures and stage every upload: its vertices into a storage
        /// buffer, its levels' indices into an index buffer, its clusters, the vertices they name and their
        /// triangles into a storage buffer, its pages into textures. `arena` stays the caller's on an error.
        fn uploadMesh(self: *Self, arena: *std.heap.ArenaAllocator, layout: *asset.MeshLayout, buffer: []const u8, pages: []const PreparedImage) !LoadedMesh {
            const vertex_bytes = buffer[0 .. @as(usize, layout.vertex_count) * @sizeOf(asset.MeshLayout.Vertex)];
            const index_bytes = buffer[vertex_bytes.len..][0 .. @as(usize, layout.index_count) * @sizeOf(u32)];
            const cluster_bytes = buffer[vertex_bytes.len + index_bytes.len ..][0 .. @as(usize, layout.cluster_count) * @sizeOf(asset.MeshLayout.Cluster)];
            const triangle_bytes = buffer[vertex_bytes.len + index_bytes.len + cluster_bytes.len ..];

            const vertices = try self.gpu.createStaticBuffer(.storage, vertex_bytes.len);
            errdefer self.gpu.destroyBuffer(vertices);
            try self.uploadBytes(vertices, 0, vertex_bytes);
            // The levels' indices alone: a cluster's are read by address, from the clusters' buffer.
            var levels_end: usize = 0;
            for (layout.submeshes) |submesh| for (submesh.levels) |level| {
                levels_end = @max(levels_end, @as(usize, level.first_index) + level.index_count);
            };
            const indices = try self.gpu.createStaticBuffer(.index, levels_end * @sizeOf(u32));
            errdefer self.gpu.destroyBuffer(indices);
            try self.uploadBytes(indices, 0, index_bytes[0 .. levels_end * @sizeOf(u32)]);

            var clusters: ?core.Assets.Mesh.Clusters = null;
            if (cluster_bytes.len > 0) {
                var indices_from: u32 = layout.index_count;
                var at: usize = 0;
                while (at < cluster_bytes.len) : (at += @sizeOf(asset.MeshLayout.Cluster)) {
                    var cluster: asset.MeshLayout.Cluster = undefined;
                    @memcpy(std.mem.asBytes(&cluster), cluster_bytes[at..][0..@sizeOf(asset.MeshLayout.Cluster)]);
                    indices_from = @min(indices_from, cluster.first_index);
                }
                const named = index_bytes[@as(usize, indices_from) * @sizeOf(u32) ..];
                const triangles_offset = cluster_bytes.len + named.len;
                const handle = try self.gpu.createStaticBuffer(.storage, triangles_offset + triangle_bytes.len);
                errdefer self.gpu.destroyBuffer(handle);
                try self.uploadBytes(handle, 0, cluster_bytes);
                try self.uploadBytes(handle, cluster_bytes.len, named);
                try self.uploadBytes(handle, triangles_offset, triangle_bytes);
                clusters = .{ .buffer = handle, .indices_from = indices_from, .triangles_offset = triangles_offset };
            }
            errdefer if (clusters) |made| self.gpu.destroyBuffer(made.buffer);

            const textures = try arena.allocator().alloc(Gpu.Texture.Handle, pages.len);
            var made: usize = 0;
            errdefer for (textures[0..made]) |handle| self.gpu.destroyTexture(handle);
            for (pages) |*page| {
                textures[made] = (try self.uploadImage(page)).handle;
                made += 1;
            }
            // Read after the last write: the batch it names holds every write before it too.
            return .{ .vertices = vertices, .indices = indices, .clusters = clusters, .textures = textures, .arena = arena.*, .layout = layout, .upload_ticket = self.gpu.pendingUploadTicket() };
        }

        /// The loaded mesh, or `null` until its buffers and textures are resident. Never loads and
        /// never fails.
        pub fn mesh(self: *const Self, handle: asset.MeshHandle) ?core.Assets.Mesh {
            if (comptime !config.hasGpu()) {
                @compileError("Mesh assets require gpu to be configured.");
            }
            const loaded = self.findResource(.{ .mesh = handle }) orelse return null;
            const completed = self.gpu.completedUploads() catch return null;
            if (loaded.mesh.upload_ticket > completed) return null;
            return .{ .vertices = loaded.mesh.vertices, .indices = loaded.mesh.indices, .clusters = loaded.mesh.clusters, .textures = loaded.mesh.textures, .layout = loaded.mesh.layout };
        }

        /// The GPU texture, or `null` while it is not yet resident.
        ///
        /// "Resident" means the upload has *completed on the GPU*, not merely that `loadTexture` returned.
        /// Uploads run on the transfer queue independently of frames, so a texture loaded now typically
        /// becomes available a short time later. Callers substitute a placeholder until then — see
        /// `core.Assets`.
        pub fn texture(self: *const Self, handle: asset.TextureHandle) ?core.Assets.Texture {
            if (comptime !config.hasGpu()) {
                @compileError("Texture assets require gpu to be configured.");
            }
            const loaded = self.findResource(.{ .texture = handle }) orelse return null;
            const completed = self.gpu.completedUploads() catch return null;
            if (loaded.texture.upload_ticket > completed) return null;
            const metadata = (self.findEntry(.{ .texture = handle }) catch return null).metadata.texture;
            return .{ .handle = loaded.texture.handle, .size = loaded.texture.size, .pixels_per_unit = metadata.pixels_per_unit, .filter = toSamplerFilter(metadata.filter) };
        }

        /// Block until the load of `handle` has finished, its upload included, and return its error if
        /// it failed (`core.Assets.wait`). For load-time paths; anything rendering every frame polls
        /// `status` or the accessor and uses a placeholder instead.
        pub fn wait(self: *Self, handle: asset.Handle) WaitError!void {
            const resource = (try self.findLoad(handle, true)).?;
            if (comptime config.hasGpu()) if (findUploadTicket(resource)) |ticket| try self.gpu.waitForUploads(ticket);
        }

        /// Where the load of `handle` is, at once (`core.Assets.status`): ready once read and, for
        /// what uploads, copied. A load whose work is done is finished here, without waiting for the
        /// next `finishLoads`.
        pub fn status(self: *Self, handle: asset.Handle) WaitError!core.Assets.Status {
            const resource = try self.findLoad(handle, false) orelse return .loading;
            if (comptime config.hasGpu()) if (findUploadTicket(resource)) |ticket| {
                if (ticket > try self.gpu.completedUploads()) return .loading;
            };
            return .ready;
        }

        /// The upload ticket covering what `resource` copies to the GPU, or `null` for what is read
        /// straight into memory.
        fn findUploadTicket(resource: Loaded) ?u64 {
            return switch (resource) {
                .texture => |loaded_texture| loaded_texture.upload_ticket,
                .atlas => |loaded_atlas| @max(loaded_atlas.page.upload_ticket, if (loaded_atlas.normal_page) |normal_page| normal_page.upload_ticket else 0),
                .font => |loaded_font| loaded_font.page.upload_ticket,
                .mesh => |loaded_mesh| loaded_mesh.upload_ticket,
                .shader, .scene, .tilemap, .prefab, .animator, .collision_mesh, .sound, .rig, .rig_clip => null,
            };
        }

        /// `bytes` written into `buffer` at `offset`, staged as `uploadBufferSlice` stages them — and when
        /// the staging budget is spent by writes still in flight, those sent and waited for first.
        fn uploadBytes(self: *Self, buffer: Gpu.Buffer.Handle, offset: u64, bytes: []const u8) !void {
            const write = self.gpu.beginBufferWrite(buffer, offset, bytes.len) catch |err| switch (err) {
                error.StagingMemoryBudgetExceeded => retry: {
                    try self.waitForStaging();
                    break :retry try self.gpu.beginBufferWrite(buffer, offset, bytes.len);
                },
                else => |e| return e,
            };
            errdefer self.gpu.cancelBufferWrite(write);
            @memcpy(write.bytes, bytes);
            try self.gpu.endBufferWrite(write);
        }

        /// Every write staged so far sent to the transfer queue and waited for, so its staging is free
        /// again: what a write asks for when the staging budget is spent — several large meshes loading
        /// at once fill it before the frame sends the batch holding them.
        fn waitForStaging(self: *Self) !void {
            // Read before the flush `waitForUploads` makes: after it, the ticket names a batch nothing is in.
            try self.gpu.waitForUploads(self.gpu.pendingUploadTicket());
        }

        /// Every level of `image` in one write, each copied a row of blocks at a time using the pitch
        /// the backend handed back. A flat `@memcpy` only works while the staging pitch happens to be
        /// tight.
        fn uploadLevels(self: *Self, gpu_texture: Gpu.Texture.Handle, image: asset.TextureImage) !void {
            const desc: Gpu.Texture.UploadDesc = .{ .chain = .{ .levels = image.levels } };
            const write = self.gpu.beginTextureWrite(gpu_texture, desc) catch |err| switch (err) {
                error.StagingMemoryBudgetExceeded => retry: {
                    try self.waitForStaging();
                    break :retry try self.gpu.beginTextureWrite(gpu_texture, desc);
                },
                else => |e| return e,
            };
            errdefer self.gpu.cancelTextureWrite(write);

            for (write.levels.constSlice(), 0..) |level, index| {
                const source = image.level(@intCast(index));
                const block = image.format.block();
                const source_pitch: usize = @as(usize, std.math.divCeil(u32, level.size.width, block.width) catch unreachable) * block.bytes;
                for (0..level.rows) |row| {
                    @memcpy(level.bytes[row * level.bytes_per_row ..][0..source_pitch], source[row * source_pitch ..][0..source_pitch]);
                }
            }

            try self.gpu.endTextureWrite(write);
        }

        /// Reads the SPIR-V and the MSL beside it (`asset.makeShaderMslPath`). Counted, like
        /// `loadTexture`, and works without a GPU — this touches no GPU, it just reads bytes.
        pub fn loadShader(self: *Self, handle: asset.ShaderHandle) StartError!void {
            try self.loadCounted(.{ .shader = handle });
        }

        fn readShader(allocator: std.mem.Allocator, io: std.Io, job: *const Job) !Gpu.Pipeline.ShaderCode {
            const spirv = try readSpirv(allocator, io, job.path);
            errdefer allocator.free(spirv);
            const msl_path = try asset.makeShaderMslPath(allocator, job.path);
            defer allocator.free(msl_path);
            const msl = try std.Io.Dir.cwd().readFileAllocOptions(io, msl_path, allocator, .limited(max_shader_bytes), .of(u8), 0);
            errdefer allocator.free(msl);
            const entry_point = try allocator.dupeSentinel(u8, job.metadata.shader, 0);
            return .{ .spirv = spirv, .msl = msl, .entry_point = entry_point };
        }

        /// The loaded shader in every form, or null if it has not been loaded. Never loads and never
        /// fails.
        pub fn shaderCode(self: *const Self, handle: asset.ShaderHandle) ?Gpu.Pipeline.ShaderCode {
            const loaded = self.findResource(.{ .shader = handle }) orelse return null;
            return loaded.shader;
        }

        /// SPIR-V is consumed as `[]const u32`, and `readFileAlloc` gives back unaligned `[]u8` — so
        /// allocate the words and read into their bytes rather than casting afterwards.
        fn readSpirv(allocator: std.mem.Allocator, io: std.Io, path: []const u8) ![]const u32 {
            const file = try std.Io.Dir.cwd().openFile(io, path, .{});
            defer file.close(io);

            const size = try file.length(io);
            if (size == 0 or size % @sizeOf(u32) != 0 or size > max_shader_bytes) return error.ShaderArtifactInvalid;

            const code = try allocator.alloc(u32, size / @sizeOf(u32));
            errdefer allocator.free(code);

            var buffer: [4096]u8 = undefined;
            var reader = file.readerStreaming(io, &buffer);
            try reader.interface.readSliceAll(std.mem.sliceAsBytes(code));

            return code;
        }

        /// Reads a scene file's bytes. Counted, like `loadTexture`, and works without a GPU. Parsing them is the
        /// engine's job (`engine.scene2d.Scene2D.parse`), since the components a scene holds are the
        /// engine's — and `core`, and so this loader, cannot see it.
        pub fn loadScene(self: *Self, handle: asset.SceneHandle) StartError!void {
            try self.loadCounted(.{ .scene = handle });
        }

        /// The loaded scene file's bytes, or null if it has not been loaded. Never loads and never
        /// fails. Valid until the scene is unloaded.
        pub fn sceneBytes(self: *const Self, handle: asset.SceneHandle) ?[]const u8 {
            const loaded = self.findResource(.{ .scene = handle }) orelse return null;
            return loaded.scene;
        }

        /// Reads a prefab file's bytes — a scene file of its entities. Counted, like `loadScene`, and works
        /// without a GPU; `engine.scene` parses it.
        pub fn loadPrefab(self: *Self, handle: asset.PrefabHandle) StartError!void {
            try self.loadCounted(.{ .prefab = handle });
        }

        /// The loaded prefab file's bytes, or null if it has not been loaded. Never loads and never
        /// fails. Valid until the prefab is unloaded.
        pub fn prefabBytes(self: *const Self, handle: asset.PrefabHandle) ?[]const u8 {
            const loaded = self.findResource(.{ .prefab = handle }) orelse return null;
            return loaded.prefab;
        }

        /// Reads an animator file's bytes. Counted, like `loadScene`, and works without a GPU.
        pub fn loadAnimator(self: *Self, handle: asset.AnimatorHandle) StartError!void {
            try self.loadCounted(.{ .animator = handle });
        }

        /// The loaded animator file's bytes, or null if it has not been loaded. Never loads and never
        /// fails. Valid until the animator is unloaded.
        pub fn animatorBytes(self: *const Self, handle: asset.AnimatorHandle) ?[]const u8 {
            const loaded = self.findResource(.{ .animator = handle }) orelse return null;
            return loaded.animator;
        }

        /// A scene-format artifact's bytes — a scene's, a prefab's or an animator's — in the manager's
        /// allocator.
        fn readSceneFile(allocator: std.mem.Allocator, io: std.Io, job: *const Job) ![]const u8 {
            return std.Io.Dir.cwd().readFileAlloc(io, job.path, allocator, .limited(asset.max_source_bytes)) catch |err| {
                // Out of memory is the process's, and a load abandoned by its last unload no fault of the file's.
                if (err != error.OutOfMemory and err != error.Canceled) log.warn("{t} '{s}': {t}", .{ std.meta.activeTag(job.handle), job.path, err });
                return err;
            };
        }

        /// A mesh's layout, read from `path` into `arena`, and its buffer beside it, read into `buffers` and
        /// checked against the layout whole — the reading a mesh's load and its triangles' share.
        fn readMeshFiles(arena: std.mem.Allocator, buffers: std.mem.Allocator, io: std.Io, path: []const u8) !struct { layout: *asset.MeshLayout, buffer: []u8 } {
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(asset.max_source_bytes)) catch |err| switch (err) {
                // Abandoned by its last unload: no fault of the file's.
                error.OutOfMemory, error.Canceled => |e| return e,
                else => {
                    log.warn("mesh layout '{s}': {t}", .{ path, err });
                    return error.MeshLayoutUnreadable;
                },
            };
            const layout = try arena.create(asset.MeshLayout);
            // The baker wrote it through the same format; this catches an artifact edited behind its back.
            layout.* = asset.MeshLayout.parse(arena, bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("mesh layout '{s}' is malformed: {t}", .{ path, err });
                    return error.MeshLayoutInvalid;
                },
            };

            // Beside the layout, as the build put it (`makePagePath`); read one byte past the size its
            // counts make, so a longer file is told apart from one of the right size.
            const buffer_path = try asset.makePagePath(buffers, path, layout.buffer);
            defer buffers.free(buffer_path);
            const buffer = std.Io.Dir.cwd().readFileAlloc(io, buffer_path, buffers, .limited(layout.bufferSize() + 1)) catch |err| switch (err) {
                error.StreamTooLong => {
                    log.warn("mesh '{s}': its buffer is longer than its {d} vertices, {d} indices, {d} clusters and {d} cluster triangles", .{ path, layout.vertex_count, layout.index_count, layout.cluster_count, layout.cluster_triangle_count });
                    return error.MeshBufferSizeMismatch;
                },
                else => |e| return e,
            };
            errdefer buffers.free(buffer);
            // A vertex pulled past the end reads outside the buffer, which nothing on the device reports.
            layout.validateBuffer(buffer) catch |err| {
                log.warn("mesh '{s}': {t}", .{ path, err });
                return err;
            };
            return .{ .layout = layout, .buffer = buffer };
        }

        /// Reads `handle`'s triangles into memory within the call (`core.Assets.loadMeshTriangles`): each
        /// vertex's position and each submesh's full level. Counted apart from `loadMesh`, and works
        /// without a GPU. A failure takes no reference.
        pub fn loadMeshTriangles(self: *Self, handle: asset.MeshHandle) TrianglesError!void {
            if (self.triangles.getPtr(handle)) |held| {
                held.references += 1;
                return;
            }
            try self.triangles.ensureUnusedCapacity(self.allocator, 1);
            const path = try self.resolve((try self.findEntry(.{ .mesh = handle })).artifact_path);
            defer self.allocator.free(path);
            const made = try readTriangles(self.allocator, self.io, path);
            self.triangles.putAssumeCapacity(handle, .{ .references = 1, .read = made });
        }

        fn readTriangles(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !ReadTriangles {
            var arena: std.heap.ArenaAllocator = .init(allocator);
            errdefer arena.deinit();
            const kept = arena.allocator();
            const files = try readMeshFiles(kept, allocator, io, path);
            defer allocator.free(files.buffer);
            const layout = files.layout;
            const Vertex = asset.MeshLayout.Vertex;
            // Copied out of the file's bytes, which promise no alignment; little-endian, as the device
            // reads it.
            const vertices = try allocator.alloc(Vertex, layout.vertex_count);
            defer allocator.free(vertices);
            @memcpy(std.mem.sliceAsBytes(vertices), files.buffer[0 .. vertices.len * @sizeOf(Vertex)]);
            const positions = try kept.alloc(math.Vec3f, vertices.len);
            for (positions, vertices) |*position, vertex| position.* = .{ .x = vertex.position[0], .y = vertex.position[1], .z = vertex.position[2] };
            const indices = try kept.alloc(u32, layout.index_count);
            @memcpy(std.mem.sliceAsBytes(indices), files.buffer[vertices.len * @sizeOf(Vertex) ..][0 .. indices.len * @sizeOf(u32)]);
            // The full surface, as it is drawn up close.
            const submeshes = try kept.alloc(core.Assets.MeshTriangles.Submesh, layout.submeshes.len);
            for (submeshes, layout.submeshes) |*out, submesh| out.* = .{ .first_index = submesh.levels[0].first_index, .index_count = submesh.levels[0].index_count, .bounds = toBox(submesh.bounds) };
            return .{
                .arena = arena,
                .triangles = .{ .positions = positions, .indices = indices, .submeshes = submeshes, .bounds = toBox(layout.bounds) },
                .buffer = layout.buffer,
            };
        }

        fn toBox(bounds: asset.MeshLayout.Bounds) math.AABB3f {
            return .{
                .min = .{ .x = bounds.min[0], .y = bounds.min[1], .z = bounds.min[2] },
                .max = .{ .x = bounds.max[0], .y = bounds.max[1], .z = bounds.max[2] },
            };
        }

        /// `handle`'s triangles, or `null` while none of their loads is unbalanced. Never loads and never
        /// fails.
        pub fn meshTriangles(self: *const Self, handle: asset.MeshHandle) ?core.Assets.MeshTriangles {
            const held = self.triangles.getPtr(handle) orelse return null;
            return held.read.triangles;
        }

        /// One `loadMeshTriangles` balanced; the triangles are freed with the last. A no-op for triangles
        /// not loaded.
        pub fn unloadMeshTriangles(self: *Self, handle: asset.MeshHandle) void {
            const held = self.triangles.getPtr(handle) orelse return;
            held.references -= 1;
            if (held.references > 0) return;
            var removed = self.triangles.fetchRemove(handle).?;
            removed.value.read.arena.deinit();
        }

        /// Reads a collision mesh's layout and buffer into memory, checked whole. Counted, like
        /// `loadTexture`, and works without a GPU.
        pub fn loadCollisionMesh(self: *Self, handle: asset.CollisionMeshHandle) StartError!void {
            try self.loadCounted(.{ .collision_mesh = handle });
        }

        fn readCollisionMesh(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !LoadedCollisionMesh {
            var arena: std.heap.ArenaAllocator = .init(allocator);
            errdefer arena.deinit();
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, arena.allocator(), .limited(asset.max_source_bytes)) catch |err| switch (err) {
                // Abandoned by its last unload: no fault of the file's.
                error.OutOfMemory, error.Canceled => |e| return e,
                else => {
                    log.warn("collision mesh layout '{s}': {t}", .{ path, err });
                    return error.CollisionMeshLayoutUnreadable;
                },
            };
            const layout = try arena.allocator().create(asset.CollisionMeshLayout);
            // The baker wrote it through the same format; this catches an artifact edited behind its back.
            layout.* = asset.CollisionMeshLayout.parse(arena.allocator(), bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("collision mesh layout '{s}' is malformed: {t}", .{ path, err });
                    return error.CollisionMeshLayoutInvalid;
                },
            };
            // Beside the layout, as the build put it; read one byte past the size its counts make, so a
            // longer file is told apart from one of the right size.
            const buffer_path = try asset.makePagePath(allocator, path, layout.buffer);
            defer allocator.free(buffer_path);
            const buffer = std.Io.Dir.cwd().readFileAllocOptions(io, buffer_path, allocator, .limited(layout.bufferSize() + 1), .@"4", null) catch |err| switch (err) {
                error.OutOfMemory, error.Canceled => |e| return e,
                error.StreamTooLong => {
                    log.warn("collision mesh '{s}': its buffer is longer than its counts make", .{path});
                    return error.CollisionMeshBufferSizeMismatch;
                },
                else => {
                    log.warn("collision mesh '{s}': {t}", .{ buffer_path, err });
                    return err;
                },
            };
            errdefer allocator.free(buffer);
            // A search through the tree reads where it says, which nothing would catch past the end.
            layout.validateBuffer(buffer) catch |err| {
                log.warn("collision mesh '{s}': {t}", .{ path, err });
                return err;
            };
            return .{ .arena = arena, .layout = layout, .buffer = buffer };
        }

        /// The loaded collision mesh, or `null` until it is read. Never loads and never fails.
        pub fn collisionMesh(self: *const Self, handle: asset.CollisionMeshHandle) ?core.Assets.CollisionMesh {
            const loaded = self.findResource(.{ .collision_mesh = handle }) orelse return null;
            const made = loaded.collision_mesh;
            return .{ .parts = made.layout.split(made.buffer), .layout = made.layout };
        }

        /// Reads a baked sound and makes it in the mixer. Counted, like `loadTexture`; refused at once,
        /// taking no reference, by a manager with no audio (`error.AssetNeedsAudio`).
        pub fn loadSound(self: *Self, handle: asset.SoundHandle) SoundStartError!void {
            if (self.audio == null) return error.AssetNeedsAudio;
            try self.loadCounted(.{ .sound = handle });
        }

        /// A baked sound's frames, read off the manager's thread and checked whole (`asset.SoundClip`),
        /// ready for the mixer to copy on it.
        fn readSound(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !Prepared {
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .unlimited) catch |err| {
                if (err != error.OutOfMemory and err != error.Canceled) log.warn("sound '{s}': {t}", .{ path, err });
                return err;
            };
            defer allocator.free(bytes);
            const clip = asset.SoundClip.parse(bytes) catch |err| {
                log.warn("sound '{s}' is no sound this build reads: {t}", .{ path, err });
                return err;
            };
            const samples = try allocator.alloc(i16, @as(usize, clip.frame_count) * clip.channels);
            clip.readSamples(samples);
            return .{ .sound = .{ .channels = clip.channels, .rate = clip.rate, .samples = samples } };
        }

        /// The loaded sound, or `null` until it is made. Never loads and never fails.
        pub fn sound(self: *const Self, handle: asset.SoundHandle) ?core.Assets.Sound {
            const loaded = self.findResource(.{ .sound = handle }) orelse return null;
            return loaded.sound;
        }

        /// Reads and parses a tilemap. Counted, like `loadTexture`, and works without a GPU. The tileset atlas it names
        /// is not loaded here — whoever draws the tilemap loads it, and owns its lifetime.
        pub fn loadTilemap(self: *Self, handle: asset.TilemapHandle) StartError!void {
            try self.loadCounted(.{ .tilemap = handle });
        }

        /// A file of one of `asset`'s own formats read and parsed: `T` is `asset.Tilemap`, `asset.Rig` or
        /// `asset.RigClip`, and a file it refuses is that kind's `…Invalid`, logged with the file and the
        /// format's own error.
        fn readParsed(comptime T: type, allocator: std.mem.Allocator, io: std.Io, path: []const u8) !Parsed(T) {
            const what = comptime if (T == asset.Tilemap) "tilemap" else if (T == asset.Rig) "rig" else if (T == asset.RigClip) "rig clip" else unreachable;
            var arena: std.heap.ArenaAllocator = .init(allocator);
            errdefer arena.deinit();
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, arena.allocator(), .limited(asset.max_source_bytes)) catch |err| {
                if (err != error.OutOfMemory and err != error.Canceled) log.warn(what ++ " '{s}': {t}", .{ path, err });
                return err;
            };
            // The build validated it already; this catches an artifact edited behind the build's back.
            const parsed = T.parse(arena.allocator(), bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn(what ++ " '{s}' is malformed: {t}", .{ path, err });
                    if (T == asset.Tilemap) return error.TilemapInvalid;
                    if (T == asset.Rig) return error.RigInvalid;
                    return error.RigClipInvalid;
                },
            };
            const value = try allocator.create(T);
            errdefer allocator.destroy(value);
            value.* = parsed;
            return .{ .arena = arena, .value = value };
        }

        /// The loaded tilemap, or null if it has not been loaded. Never loads and never fails. The pointer
        /// is valid until the tilemap is unloaded.
        pub fn tilemap(self: *const Self, handle: asset.TilemapHandle) ?*const asset.Tilemap {
            const loaded = self.findResource(.{ .tilemap = handle }) orelse return null;
            return loaded.tilemap.value;
        }

        /// Reads and parses a rig. Counted, like `loadTexture`, and works without a GPU. The atlases its
        /// parts name are not loaded here — whoever draws the rig loads them, and owns their lifetime.
        pub fn loadRig(self: *Self, handle: asset.RigHandle) StartError!void {
            try self.loadCounted(.{ .rig = handle });
        }

        /// The loaded rig, or null if it has not been loaded. Never loads and never fails. The pointer is
        /// valid until the rig is unloaded; a reload replaces what it holds.
        pub fn rig(self: *const Self, handle: asset.RigHandle) ?*const asset.Rig {
            const loaded = self.findResource(.{ .rig = handle }) orelse return null;
            return loaded.rig.value;
        }

        /// Reads and parses a rig clip. Counted, like `loadTexture`, and works without a GPU. Its rig is
        /// not loaded here, nor is the clip checked against it: whoever plays it does both.
        pub fn loadRigClip(self: *Self, handle: asset.RigClipHandle) StartError!void {
            try self.loadCounted(.{ .rig_clip = handle });
        }

        /// The loaded rig clip, or null if it has not been loaded. Never loads and never fails. The
        /// pointer is valid until the clip is unloaded; a reload replaces what it holds.
        pub fn rigClip(self: *const Self, handle: asset.RigClipHandle) ?*const asset.RigClip {
            const loaded = self.findResource(.{ .rig_clip = handle }) orelse return null;
            return loaded.rig_clip.value;
        }

        /// Drops one reference, and frees the asset when that was the last. A no-op for something not
        /// loaded.
        ///
        /// The count cannot tell owners apart: an owner that unloads twice drops someone else's
        /// reference, and the asset goes while they still use it. Balance each load with exactly one
        /// unload — `engine.AssetSet` keeps the list that makes that easy.
        pub fn unload(self: *Self, handle: asset.Handle) void {
            const counted = self.loaded.getPtr(handle) orelse return;
            counted.references -= 1;
            if (counted.references > 0) return;
            var removed = self.loaded.fetchRemove(handle).?;
            self.releaseState(&removed.value);
        }

        /// Serve the artifacts under `artifact_root` from now on (`core.Assets.openRoot`): its manifest
        /// read before the old one goes, so one that cannot be read leaves this root served. Refused
        /// while anything is loaded (`error.AssetsStillLoaded`). The revision moves.
        pub fn openRoot(self: *Self, artifact_root: []const u8) OpenRootError!void {
            if (self.loaded.count() > 0 or self.triangles.count() > 0) return error.AssetsStillLoaded;
            var arena: std.heap.ArenaAllocator = .init(self.allocator);
            errdefer arena.deinit();
            const owned_root = try arena.allocator().dupe(u8, artifact_root);
            const manifest_path = try std.fs.path.join(arena.allocator(), &.{ owned_root, asset.manifest_file_name });
            var manifest_arena: std.heap.ArenaAllocator = .init(self.allocator);
            errdefer manifest_arena.deinit();
            const manifest = readManifest(self.io, manifest_arena.allocator(), manifest_path) catch |err| {
                if (err != error.OutOfMemory) log.warn("asset manifest '{s}': {t}; the assets served are as they were", .{ manifest_path, err });
                return err;
            };
            self.manifest_arena.deinit();
            self.arena.deinit();
            self.arena = arena;
            self.manifest_arena = manifest_arena;
            self.manifest = manifest;
            self.artifact_root = owned_root;
            self.manifest_path = manifest_path;
            self.manifest_modified = readModifiedTime(self.io, manifest_path);
            self.revision += 1;
        }

        /// For an app that declared `reload_assets`, about once a second: when the manifest's file has
        /// changed since it was read — a build installed it again — reload what changed
        /// (`reloadChanged`). Whether anything was. A manifest that cannot be read is logged and waited
        /// past: the next install changes its time again. Out of memory, nothing is reloaded and the
        /// next call tries again.
        pub fn reloadIfChanged(self: *Self) ManifestError!bool {
            const changed = readModifiedTime(self.io, self.manifest_path) orelse return false;
            if (self.manifest_modified) |seen| if (seen.nanoseconds == changed.nanoseconds) return false;
            const seen = self.manifest_modified;
            self.manifest_modified = changed;
            const reloaded = self.reloadChanged() catch |err| switch (err) {
                error.OutOfMemory => {
                    self.manifest_modified = seen;
                    return err;
                },
                else => return false,
            };
            return reloaded > 0;
        }

        /// Read the manifest again, and read again each loaded asset whose files or metadata changed,
        /// in place: its count kept, its old resource released. A tilemap, a rig and a rig clip keep
        /// their pointers, their contents replaced. An asset whose load failed is read again whatever changed: the build may
        /// have mended it. The revision moves when anything was replaced. How many were.
        ///
        /// **Changed is decided by content, not by path.** A default build's artifacts are one directory
        /// in the build cache, named for what is in it, so one changed artifact moves every path; the old
        /// files are still where they were, and are compared with the new byte for byte.
        ///
        /// An asset the new manifest lacks is kept as loaded, with a warning; one that fails to read is
        /// kept as it was, logged. Out of memory, nothing changes: the manifest and every asset stay as
        /// they were, so a later reload finds the same changes.
        pub fn reloadChanged(self: *Self) ManifestError!usize {
            // A load still working read what the old manifest named: finished first, so it is compared
            // like everything else.
            self.finishAll();
            var fresh_arena: std.heap.ArenaAllocator = .init(self.allocator);
            errdefer fresh_arena.deinit();
            const fresh = readManifest(self.io, fresh_arena.allocator(), self.manifest_path) catch |err| {
                if (err != error.OutOfMemory) log.warn("asset manifest '{s}': {t}; kept what is loaded", .{ self.manifest_path, err });
                return err;
            };
            var changed: std.ArrayList(asset.Handle) = .empty;
            defer changed.deinit(self.allocator);
            var entries = self.loaded.iterator();
            while (entries.next()) |loaded| {
                const handle = loaded.key_ptr.*;
                const old = self.manifest.get(handle) orelse continue;
                const new = fresh.get(handle) orelse {
                    log.warn("a loaded {t} is no longer in the manifest; kept as it was", .{std.meta.activeTag(handle)});
                    continue;
                };
                switch (loaded.value_ptr.state) {
                    .ready => |resource| if (!try self.isUnchanged(old, new, resource)) try changed.append(self.allocator, handle),
                    .failed => try changed.append(self.allocator, handle),
                    .loading => unreachable,
                }
            }
            var reads: std.ArrayList(struct { handle: asset.Handle, resource: Loaded }) = .empty;
            defer reads.deinit(self.allocator);
            try reads.ensureTotalCapacity(self.allocator, changed.items.len);
            errdefer for (reads.items) |done| self.release(done.resource);

            // Every changed asset is read under the new manifest before anything is replaced, and the old
            // manifest is put back if one cannot be for want of memory: replaced, an asset left unread
            // would be the new manifest's and never compared again.
            const retired_arena = self.manifest_arena;
            const retired = self.manifest;
            self.manifest_arena = fresh_arena;
            self.manifest = fresh;
            errdefer {
                self.manifest_arena = retired_arena;
                self.manifest = retired;
            }
            // A mesh's triangles whose layout or buffer changed, read again beside it.
            var triangle_reads: std.ArrayList(struct { handle: asset.MeshHandle, read: ReadTriangles }) = .empty;
            defer triangle_reads.deinit(self.allocator);
            errdefer for (triangle_reads.items) |*done| done.read.arena.deinit();
            var held_triangles = self.triangles.iterator();
            while (held_triangles.next()) |held| {
                const handle = held.key_ptr.*;
                const old = retired.get(.{ .mesh = handle }) orelse continue;
                const new = fresh.get(.{ .mesh = handle }) orelse continue;
                if (try self.isSameFile(old.artifact_path, new.artifact_path) and try self.isSamePage(old, new, held.value_ptr.read.buffer)) continue;
                const path = try self.resolve(new.artifact_path);
                defer self.allocator.free(path);
                var made = readTriangles(self.allocator, self.io, path) catch |err| switch (err) {
                    error.OutOfMemory => |e| return e,
                    else => {
                        log.warn("reloading a mesh's triangles: {t}; kept as they were", .{err});
                        continue;
                    },
                };
                triangle_reads.append(self.allocator, .{ .handle = handle, .read = made }) catch |err| {
                    made.arena.deinit();
                    return err;
                };
            }
            for (changed.items) |handle| {
                const resource = self.read(handle) catch |err| switch (err) {
                    error.OutOfMemory => |e| return e,
                    else => {
                        log.warn("reloading a {t}: {t}; kept as it was", .{ std.meta.activeTag(handle), err });
                        continue;
                    },
                };
                reads.appendAssumeCapacity(.{ .handle = handle, .resource = resource });
            }
            // Nothing borrows the old manifest past this: a loaded resource owns what it holds.
            var retiring = retired_arena;
            retiring.deinit();
            for (reads.items) |done| self.replace(done.handle, done.resource);
            for (triangle_reads.items) |done| {
                const held = self.triangles.getPtr(done.handle).?;
                held.read.arena.deinit();
                held.read = done.read;
            }
            const replaced = reads.items.len + triangle_reads.items.len;
            if (replaced > 0) self.revision += 1;
            return replaced;
        }

        /// `handle`'s resource made `resource`, its count kept, or a failed load mended. A tilemap, a rig
        /// and a rig clip stay where they were — the pointer `tilemap`, `rig` and `rigClip` hand out —
        /// their contents replaced.
        fn replace(self: *Self, handle: asset.Handle, resource: Loaded) void {
            const counted = self.loaded.getPtr(handle).?;
            const old = switch (counted.state) {
                .ready => |old| old,
                .failed => {
                    counted.state = .{ .ready = resource };
                    return;
                },
                .loading => unreachable,
            };
            switch (resource) {
                inline .tilemap, .rig, .rig_clip => |fresh, kind| {
                    const kept = @field(old, @tagName(kind));
                    kept.value.* = fresh.value.*;
                    self.allocator.destroy(fresh.value);
                    var retired = kept.arena;
                    retired.deinit();
                    counted.state = .{ .ready = @unionInit(Loaded, @tagName(kind), .{ .arena = fresh.arena, .value = kept.value }) };
                },
                else => {
                    self.release(old);
                    counted.state = .{ .ready = resource };
                },
            }
        }

        /// Whether an asset loaded under `old` reads the same under `new`: the same metadata, the same
        /// artifact, and for an atlas, a font or a mesh the same pages and buffer beside it — named by the loaded layout,
        /// which is the new one's too when the artifacts match.
        fn isUnchanged(self: *Self, old: *const asset.Manifest.Entry, new: *const asset.Manifest.Entry, resource: Loaded) !bool {
            if (!try self.isSameMetadata(old.metadata, new.metadata)) return false;
            if (!try self.isSameFile(old.artifact_path, new.artifact_path)) return false;
            switch (resource) {
                .atlas => |loaded_atlas| {
                    if (!try self.isSameAtlasPage(old, new, loaded_atlas.layout.meta.image)) return false;
                    if (old.metadata.atlas.normal_map) |normal_map| if (!try self.isSameAtlasPage(old, new, normal_map)) return false;
                },
                .font => |loaded_font| if (!try self.isSamePage(old, new, loaded_font.layout.page)) return false,
                .mesh => |loaded_mesh| {
                    if (!try self.isSamePage(old, new, loaded_mesh.layout.buffer)) return false;
                    for (loaded_mesh.layout.textures) |page| if (!try self.isSamePage(old, new, page.page)) return false;
                },
                .collision_mesh => |loaded| if (!try self.isSamePage(old, new, loaded.layout.buffer)) return false,
                .texture, .shader, .scene, .prefab, .tilemap, .animator, .sound, .rig, .rig_clip => {},
            }
            return true;
        }

        fn isSameMetadata(self: *Self, old: asset.MetaData, new: asset.MetaData) !bool {
            var old_text: std.Io.Writer.Allocating = .init(self.allocator);
            defer old_text.deinit();
            var new_text: std.Io.Writer.Allocating = .init(self.allocator);
            defer new_text.deinit();
            // An allocating writer fails only for want of memory, which is what it means here.
            std.json.Stringify.value(old, .{}, &old_text.writer) catch return error.OutOfMemory;
            std.json.Stringify.value(new, .{}, &new_text.writer) catch return error.OutOfMemory;
            return std.mem.eql(u8, old_text.written(), new_text.written());
        }

        fn isSamePage(self: *Self, old: *const asset.Manifest.Entry, new: *const asset.Manifest.Entry, page: []const u8) !bool {
            const old_page = try asset.makePagePath(self.allocator, old.artifact_path, page);
            defer self.allocator.free(old_page);
            const new_page = try asset.makePagePath(self.allocator, new.artifact_path, page);
            defer self.allocator.free(new_page);
            return self.isSameFile(old_page, new_page);
        }

        /// `isSamePage` for an atlas's page, which the build bakes under a name of its own
        /// (`asset.makeAtlasPagePath`).
        fn isSameAtlasPage(self: *Self, old: *const asset.Manifest.Entry, new: *const asset.Manifest.Entry, image: []const u8) !bool {
            const old_page = try asset.makeAtlasPagePath(self.allocator, old.artifact_path, image);
            defer self.allocator.free(old_page);
            const new_page = try asset.makeAtlasPagePath(self.allocator, new.artifact_path, image);
            defer self.allocator.free(new_page);
            return self.isSameFile(old_page, new_page);
        }

        /// One path is one file: nothing to tell apart. Two are compared byte for byte; an old one gone
        /// is a change.
        fn isSameFile(self: *Self, old_artifact: []const u8, new_artifact: []const u8) !bool {
            const old_path = try self.resolve(old_artifact);
            defer self.allocator.free(old_path);
            const new_path = try self.resolve(new_artifact);
            defer self.allocator.free(new_path);
            if (std.mem.eql(u8, old_path, new_path)) return true;
            return areFilesEqual(self.io, old_path, new_path) catch false;
        }

        fn areFilesEqual(io: std.Io, a_path: []const u8, b_path: []const u8) !bool {
            const cwd = std.Io.Dir.cwd();
            const a = try cwd.openFile(io, a_path, .{});
            defer a.close(io);
            const b = try cwd.openFile(io, b_path, .{});
            defer b.close(io);
            if (try a.length(io) != try b.length(io)) return false;
            var a_buffer: [8192]u8 = undefined;
            var b_buffer: [8192]u8 = undefined;
            var a_reader = a.readerStreaming(io, &.{});
            var b_reader = b.readerStreaming(io, &.{});
            while (true) {
                const a_read = try a_reader.interface.readSliceShort(&a_buffer);
                const b_read = try b_reader.interface.readSliceShort(b_buffer[0..a_read]);
                if (a_read != b_read) return false;
                if (!std.mem.eql(u8, a_buffer[0..a_read], b_buffer[0..b_read])) return false;
                if (a_read < a_buffer.len) return true;
            }
        }

        /// This manager as the `core.Assets` an app or a game sees. Holds `self`, so it is valid while
        /// the manager does not move — the runtime keeps it in place for its whole life. Needs no
        /// runtime around it: a headless test holding a manager hands an engine helper (`AssetSet`) the
        /// real interface.
        pub fn assets(self: *Self) core.Assets {
            return .{ .ctx = self, .vtab = &Adapter.vtab };
        }

        const Adapter = struct {
            const vtab = core.boundary.implement(core.Assets.VTab, .{
                // Without a GPU the manager's own texture and atlas operations are compile errors, so
                // the interface's entries are `NoGpu`'s instead: the interface is one type for every
                // config, and what a GPU-less app gets for those kinds is a named error at the load.
                .loadTexture = if (config.hasGpu()) &Adapter.loadTexture else &NoGpu.loadTexture,
                .texture = if (config.hasGpu()) &Adapter.texture else &NoGpu.texture,
                .wait = &Adapter.wait,
                .status = &Adapter.status,
                .loadAtlas = if (config.hasGpu()) &Adapter.loadAtlas else &NoGpu.loadAtlas,
                .atlas = if (config.hasGpu()) &Adapter.atlas else &NoGpu.atlas,
                .loadFont = if (config.hasGpu()) &Adapter.loadFont else &NoGpu.loadFont,
                .font = if (config.hasGpu()) &Adapter.font else &NoGpu.font,
                .loadMesh = if (config.hasGpu()) &Adapter.loadMesh else &NoGpu.loadMesh,
                .mesh = if (config.hasGpu()) &Adapter.mesh else &NoGpu.mesh,
                .loadCollisionMesh = &Adapter.loadCollisionMesh,
                .collisionMesh = &Adapter.collisionMesh,
                .loadMeshTriangles = &Adapter.loadMeshTriangles,
                .meshTriangles = &Adapter.meshTriangles,
                .unloadMeshTriangles = &Adapter.unloadMeshTriangles,
                .loadSound = &Adapter.loadSound,
                .sound = &Adapter.sound,
                .loadShader = &Adapter.loadShader,
                .shaderCode = &Adapter.shaderCode,
                .loadScene = &Adapter.loadScene,
                .sceneBytes = &Adapter.sceneBytes,
                .loadTilemap = &Adapter.loadTilemap,
                .tilemap = &Adapter.tilemap,
                .loadRig = &Adapter.loadRig,
                .rig = &Adapter.rig,
                .loadRigClip = &Adapter.loadRigClip,
                .rigClip = &Adapter.rigClip,
                .loadPrefab = &Adapter.loadPrefab,
                .prefabBytes = &Adapter.prefabBytes,
                .loadAnimator = &Adapter.loadAnimator,
                .animatorBytes = &Adapter.animatorBytes,
                .unload = &Adapter.unload,
                .revision = &Adapter.revision,
                .openRoot = &Adapter.openRoot,
            });

            fn from(ctx: *anyopaque) *Self {
                return @ptrCast(@alignCast(ctx));
            }
            fn loadTexture(ctx: *anyopaque, handle: asset.TextureHandle) !void {
                return from(ctx).loadTexture(handle);
            }
            fn texture(ctx: *anyopaque, handle: asset.TextureHandle) ?core.Assets.Texture {
                return from(ctx).texture(handle);
            }
            fn wait(ctx: *anyopaque, handle: asset.Handle) !void {
                return from(ctx).wait(handle);
            }
            fn status(ctx: *anyopaque, handle: asset.Handle) !core.Assets.Status {
                return from(ctx).status(handle);
            }
            fn loadAtlas(ctx: *anyopaque, handle: asset.AtlasHandle) !void {
                return from(ctx).loadAtlas(handle);
            }
            fn atlas(ctx: *anyopaque, handle: asset.AtlasHandle) ?core.Assets.Atlas {
                return from(ctx).atlas(handle);
            }
            fn loadFont(ctx: *anyopaque, handle: asset.FontHandle) !void {
                return from(ctx).loadFont(handle);
            }
            fn font(ctx: *anyopaque, handle: asset.FontHandle) ?core.Assets.Font {
                return from(ctx).font(handle);
            }
            fn loadMesh(ctx: *anyopaque, handle: asset.MeshHandle) !void {
                return from(ctx).loadMesh(handle);
            }
            fn mesh(ctx: *anyopaque, handle: asset.MeshHandle) ?core.Assets.Mesh {
                return from(ctx).mesh(handle);
            }
            fn loadCollisionMesh(ctx: *anyopaque, handle: asset.CollisionMeshHandle) !void {
                return from(ctx).loadCollisionMesh(handle);
            }
            fn collisionMesh(ctx: *anyopaque, handle: asset.CollisionMeshHandle) ?core.Assets.CollisionMesh {
                return from(ctx).collisionMesh(handle);
            }
            fn loadMeshTriangles(ctx: *anyopaque, handle: asset.MeshHandle) !void {
                return from(ctx).loadMeshTriangles(handle);
            }
            fn meshTriangles(ctx: *anyopaque, handle: asset.MeshHandle) ?core.Assets.MeshTriangles {
                return from(ctx).meshTriangles(handle);
            }
            fn unloadMeshTriangles(ctx: *anyopaque, handle: asset.MeshHandle) void {
                from(ctx).unloadMeshTriangles(handle);
            }
            fn loadSound(ctx: *anyopaque, handle: asset.SoundHandle) !void {
                return from(ctx).loadSound(handle);
            }
            fn sound(ctx: *anyopaque, handle: asset.SoundHandle) ?core.Assets.Sound {
                return from(ctx).sound(handle);
            }
            fn loadShader(ctx: *anyopaque, handle: asset.ShaderHandle) !void {
                return from(ctx).loadShader(handle);
            }
            fn shaderCode(ctx: *anyopaque, handle: asset.ShaderHandle) ?Gpu.Pipeline.ShaderCode {
                return from(ctx).shaderCode(handle);
            }
            fn loadScene(ctx: *anyopaque, handle: asset.SceneHandle) !void {
                return from(ctx).loadScene(handle);
            }
            fn sceneBytes(ctx: *anyopaque, handle: asset.SceneHandle) ?[]const u8 {
                return from(ctx).sceneBytes(handle);
            }
            fn loadPrefab(ctx: *anyopaque, handle: asset.PrefabHandle) !void {
                return from(ctx).loadPrefab(handle);
            }
            fn prefabBytes(ctx: *anyopaque, handle: asset.PrefabHandle) ?[]const u8 {
                return from(ctx).prefabBytes(handle);
            }
            fn loadAnimator(ctx: *anyopaque, handle: asset.AnimatorHandle) !void {
                return from(ctx).loadAnimator(handle);
            }
            fn animatorBytes(ctx: *anyopaque, handle: asset.AnimatorHandle) ?[]const u8 {
                return from(ctx).animatorBytes(handle);
            }
            fn loadTilemap(ctx: *anyopaque, handle: asset.TilemapHandle) !void {
                return from(ctx).loadTilemap(handle);
            }
            fn tilemap(ctx: *anyopaque, handle: asset.TilemapHandle) ?*const asset.Tilemap {
                return from(ctx).tilemap(handle);
            }
            fn loadRig(ctx: *anyopaque, handle: asset.RigHandle) !void {
                return from(ctx).loadRig(handle);
            }
            fn rig(ctx: *anyopaque, handle: asset.RigHandle) ?*const asset.Rig {
                return from(ctx).rig(handle);
            }
            fn loadRigClip(ctx: *anyopaque, handle: asset.RigClipHandle) !void {
                return from(ctx).loadRigClip(handle);
            }
            fn rigClip(ctx: *anyopaque, handle: asset.RigClipHandle) ?*const asset.RigClip {
                return from(ctx).rigClip(handle);
            }
            fn unload(ctx: *anyopaque, handle: asset.Handle) void {
                from(ctx).unload(handle);
            }
            fn revision(ctx: *anyopaque) u64 {
                return from(ctx).revision;
            }
            fn openRoot(ctx: *anyopaque, artifact_root: []const u8) !void {
                return from(ctx).openRoot(artifact_root);
            }
        };

        /// What a manager without a GPU answers for the kinds that need one: `error.AssetNeedsGpu` at the
        /// load, and nothing resident.
        const NoGpu = struct {
            fn loadTexture(_: *anyopaque, _: asset.TextureHandle) !void {
                return error.AssetNeedsGpu;
            }
            fn texture(_: *anyopaque, _: asset.TextureHandle) ?core.Assets.Texture {
                return null;
            }
            fn loadAtlas(_: *anyopaque, _: asset.AtlasHandle) !void {
                return error.AssetNeedsGpu;
            }
            fn atlas(_: *anyopaque, _: asset.AtlasHandle) ?core.Assets.Atlas {
                return null;
            }
            fn loadFont(_: *anyopaque, _: asset.FontHandle) !void {
                return error.AssetNeedsGpu;
            }
            fn font(_: *anyopaque, _: asset.FontHandle) ?core.Assets.Font {
                return null;
            }
            fn loadMesh(_: *anyopaque, _: asset.MeshHandle) !void {
                return error.AssetNeedsGpu;
            }
            fn mesh(_: *anyopaque, _: asset.MeshHandle) ?core.Assets.Mesh {
                return null;
            }
        };

        /// The manifest is keyed by the same kind-tagged handle the caller passes, so this is a direct
        /// lookup — no index of our own.
        fn findEntry(self: *const Self, handle: asset.Handle) !*const asset.Manifest.Entry {
            return self.manifest.get(handle) orelse error.AssetNotFound;
        }

        fn resolve(self: *const Self, artifact_path: []const u8) ![]u8 {
            if (std.fs.path.isAbsolute(artifact_path)) return self.allocator.dupe(u8, artifact_path);
            return std.fs.path.join(self.allocator, &.{ self.artifact_root, artifact_path });
        }
    };
}

comptime {
    // A sound is made from a clip with nothing checked again (`upload`'s `.sound`, whose other errors are
    // `unreachable`): what a clip accepts must be what the mixer accepts.
    std.debug.assert(asset.SoundClip.min_rate == core.Audio.Sound.min_rate);
    std.debug.assert(asset.SoundClip.max_rate == core.Audio.Sound.max_rate);
    std.debug.assert(asset.SoundClip.max_channels == 2);
}

comptime {
    // A build with no GPU must still instantiate the manager: the texture, atlas, font and mesh operations
    // are gated, and the paths that merely *mention* textures (`deinit`, `unload`) have to compile
    // with `gpu` erased to `void`. Referencing them forces analysis, so this is a real check
    // rather than a comment — it runs on every build.
    const Headless = Manager(.{});
    _ = &Headless.init;
    _ = &Headless.deinit;
    _ = &Headless.loadShader;
    _ = &Headless.shaderCode;
    _ = &Headless.loadScene;
    _ = &Headless.sceneBytes;
    _ = &Headless.loadPrefab;
    _ = &Headless.loadCollisionMesh;
    _ = &Headless.collisionMesh;
    _ = &Headless.loadMeshTriangles;
    _ = &Headless.meshTriangles;
    _ = &Headless.unloadMeshTriangles;
    _ = &Headless.prefabBytes;
    _ = &Headless.loadAnimator;
    _ = &Headless.animatorBytes;
    _ = &Headless.loadTilemap;
    _ = &Headless.loadSound;
    _ = &Headless.sound;
    _ = &Headless.tilemap;
    _ = &Headless.loadRig;
    _ = &Headless.rig;
    _ = &Headless.loadRigClip;
    _ = &Headless.rigClip;
    _ = &Headless.unload;
    _ = &Headless.wait;
    _ = &Headless.status;
    _ = &Headless.finishLoads;
    _ = &Headless.reloadIfChanged;
}

/// The artifact root its tests share — test builds only, so it can never reach an app. See
/// `testing.zig`.
pub const testing = if (@import("builtin").is_test) @import("testing.zig") else @compileError("Manager.testing is for test builds");

test {
    _ = @import("manager_test.zig");
}
