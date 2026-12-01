//! The runtime asset loader: manifest in, GPU resources out.
//!
//! Owned by the `Runtime`, reached by an app through `application.Context.assets` — see
//! `src/core/assets/Assets.zig` for the interface; the manager is its own adapter (`assets`), and
//! `install_root.zig` beside it says where an installation keeps its artifacts.
//!
//! Loading is explicit and counted: `loadTexture`/`loadShader`/`loadAtlas`/`loadFont`/`loadScene`/
//! `loadPrefab`/`loadTilemap` do the work on the first load and take one more reference on every later one, `unload` drops a
//! reference and frees the asset at zero, and access (`texture`, `shaderCode`, …) never loads — see
//! `src/core/CLAUDE.md`. A load that fails keeps its error, which `wait` and `status` report, until
//! its last unload.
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
const image_loader = @import("image_loader.zig");
const mipmaps = @import("mipmaps.zig");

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

/// A loaded asset and the number of loads not yet balanced by an `unload`. Counted because two owners
/// can hold one asset without knowing about each other — an editor and the game it hosts — and the
/// manager is the one place both go through (`src/core/CLAUDE.md`).
fn Counted(comptime LoadError: type) type {
    return struct {
        references: u32,
        state: union(enum) {
            ready: Loaded,
            /// What its owners are told until the last of them unloads it: one load's failure, not
            /// the file's, so a load after that reads it again.
            failed: LoadError,
        },
    };
}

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
    tilemap: LoadedTilemap,
    /// A prefab file as authored — a scene file of its entities — kept as a scene's bytes are.
    prefab: []const u8,
    font: LoadedFont,
    /// An animator file as authored, kept as a scene's bytes are: the engine's to parse.
    animator: []const u8,
};

/// A parsed tilemap and the arena its strings and cells live in — per tilemap, like an atlas layout,
/// so unloading reclaims it.
const LoadedTilemap = struct {
    arena: std.heap.ArenaAllocator,
    /// Its own allocation, outside the arena, so the pointer `tilemap()` hands out stays valid when the
    /// map rehashes.
    map: *asset.Tilemap,
};

/// The format's filter as the device names it.
fn toSamplerFilter(filter: asset.texture.Filter) Gpu.Sampler.Filter {
    return switch (filter) {
        .linear => .linear,
        .nearest => .nearest,
    };
}

const max_shader_bytes: usize = 16 * 1024 * 1024;
/// A sanity bound, not a budget: a scene is a list of authored entities, a few hundred bytes each,
/// so 64 MB is hundreds of thousands of them. A file past it is far more likely the wrong file. A
/// prefab is a scene file too.
const max_scene_bytes: std.Io.Limit = .limited(64 * 1024 * 1024);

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
        /// (whole, or a shader's words), a handle the manifest lacks, a shader or a tilemap that is
        /// malformed — and with a device, uploading and decoding an image and an atlas's or a font's
        /// layout and pages; without one, `NeedsGpu` for what must be uploaded.
        pub const LoadError = std.Io.Dir.ReadFileAllocError || std.Io.File.Reader.SizeError || std.Io.Reader.Error || error{ AssetNotFound, InvalidShaderArtifact, TilemapInvalid } || (if (config.hasGpu())
            Gpu.Context.Error || image_loader.LoadError || error{ AtlasLayoutInvalid, AtlasLayoutUnreadable, FontLayoutInvalid, FontLayoutUnreadable, NormalPageSizeMismatch }
        else
            error{NeedsGpu});
        /// What `wait` and `status` fail with: the load's own error, the device's while it waits for
        /// an upload, and an asset not loaded.
        pub const WaitError = LoadError || error{AssetNotLoaded};

        allocator: std.mem.Allocator,
        io: std.Io,
        /// Present only when the platform has a GPU. The texture and atlas operations are compile errors
        /// otherwise; shaders and scenes work headless.
        gpu: if (config.hasGpu()) Gpu.Context else void,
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
        loaded: std.AutoHashMapUnmanaged(asset.Handle, Counted(LoadError)) = .empty,

        /// `artifact_root` is the directory holding `manifest.json` and the artifacts it names. Both it and
        /// the manifest's contents are copied, so the caller's strings need not outlive this call.
        pub fn init(
            allocator: std.mem.Allocator,
            io: std.Io,
            gpu: if (config.hasGpu()) Gpu.Context else void,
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
            while (it.next()) |entry| switch (entry.state) {
                .ready => |resource| self.release(resource),
                .failed => {},
            };
            self.loaded.deinit(self.allocator);
            self.manifest_arena.deinit();
            self.arena.deinit();
            self.* = undefined;
        }

        fn release(self: *Self, resource: Loaded) void {
            switch (resource) {
                .texture => |loaded_texture| if (comptime config.hasGpu()) self.gpu.destroyTexture(loaded_texture.handle),
                .shader => |shader| {
                    self.allocator.free(shader.code);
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
                .scene, .prefab, .animator => |bytes| self.allocator.free(bytes),
                .tilemap => |loaded_tilemap| {
                    var arena = loaded_tilemap.arena;
                    arena.deinit();
                    self.allocator.destroy(loaded_tilemap.map);
                },
            }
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
                .failed => null,
            };
        }

        /// The resource `handle` became, or its load's error, or `error.AssetNotLoaded`.
        fn findLoad(self: *const Self, handle: asset.Handle) WaitError!Loaded {
            const entry = self.loaded.get(handle) orelse return error.AssetNotLoaded;
            return switch (entry.state) {
                .ready => |resource| resource,
                .failed => |err| err,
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

        /// The first load of `handle` reads it (`read`) and records it with one reference, read or
        /// failed; every later one takes another reference.
        fn loadCounted(self: *Self, handle: asset.Handle) StartError!void {
            if (self.addReference(handle)) return;
            _ = try self.findEntry(handle);
            try self.loaded.ensureUnusedCapacity(self.allocator, 1);
            const resource = self.read(handle) catch |err| {
                self.loaded.putAssumeCapacity(handle, .{ .references = 1, .state = .{ .failed = err } });
                return;
            };
            self.loaded.putAssumeCapacity(handle, .{ .references = 1, .state = .{ .ready = resource } });
        }

        /// What `handle`'s artifacts become, read from the manifest as it is now: the work of a first
        /// load, and of a reload.
        fn read(self: *Self, handle: asset.Handle) LoadError!Loaded {
            const entry = try self.findEntry(handle);
            return switch (handle) {
                .texture => if (comptime config.hasGpu()) .{ .texture = try self.readTexture(entry) } else error.NeedsGpu,
                .atlas => if (comptime config.hasGpu()) .{ .atlas = try self.readAtlas(entry) } else error.NeedsGpu,
                .font => if (comptime config.hasGpu()) .{ .font = try self.readFont(entry) } else error.NeedsGpu,
                .shader => .{ .shader = try self.readShader(entry) },
                .scene => .{ .scene = try self.readSceneFile(handle, entry) },
                .prefab => .{ .prefab = try self.readSceneFile(handle, entry) },
                .animator => .{ .animator = try self.readSceneFile(handle, entry) },
                .tilemap => .{ .tilemap = try self.readTilemap(entry) },
            };
        }

        fn readTexture(self: *Self, entry: *const asset.Manifest.Entry) !LoadedTexture {
            // The key carries the kind, and was derived *from* this tag when the manifest was built,
            // so a `.texture` lookup cannot return anything else.
            const metadata = entry.metadata.texture;
            return self.loadImageAsTexture(entry.artifact_path, .{ .color = metadata.color_space }, if (metadata.mipmaps) .full else .none);
        }

        /// Which mip levels an image is loaded with: none, every level, or as many as a page's padding
        /// keeps what is packed in it apart (`asset.AtlasLayout.countMipLevels`,
        /// `asset.FontLayout.countMipLevels`).
        const Mips = union(enum) {
            none,
            full,
            atlas: *const asset.AtlasLayout,
            font: *const asset.FontLayout,
        };

        /// Decode an image artifact, make its mip levels, and stage the upload of all of them in one
        /// write. Shared by `readTexture`, `readAtlas` and `readFont` — a page is an ordinary image, it
        /// just belongs to the atlas or the font rather than to an asset of its own.
        ///
        /// **A distance page is `r8_unorm`**, one byte a texel read as it was written: a distance is
        /// data, not colour, and decoding it as sRGB would move every edge (`src/runtime/CLAUDE.md`).
        fn loadImageAsTexture(self: *Self, artifact_path: []const u8, texels: mipmaps.Texels, mips: Mips) !LoadedTexture {
            if (comptime !config.hasGpu()) {
                @compileError("Texture assets require gpu to be configured.");
            }

            const path = try self.resolve(artifact_path);
            defer self.allocator.free(path);

            var image = switch (texels) {
                .color => try image_loader.loadRgba8(self.allocator, self.io, path),
                .distance => try image_loader.loadR8(self.allocator, self.io, path),
            };
            defer image.deinit(self.allocator);

            const full = Gpu.Texture.countLevels(image.size);
            const levels = switch (mips) {
                .none => 1,
                .full => full,
                .atlas => |layout| layout.countMipLevels(full),
                .font => |layout| layout.countMipLevels(full),
            };
            const below = try mipmaps.buildLevels(self.allocator, image.pixels, image.size, texels, levels);
            defer mipmaps.freeLevels(self.allocator, below);

            const gpu_texture = try self.gpu.createTexture(.{
                .size = image.size,
                .format = switch (texels) {
                    .color => |color_space| switch (color_space) {
                        .srgb => .r8g8b8a8_srgb,
                        .linear => .r8g8b8a8_unorm,
                    },
                    .distance => .r8_unorm,
                },
                .mip_levels = levels,
            });
            errdefer self.gpu.destroyTexture(gpu_texture);

            try self.upload(gpu_texture, image, below);

            // Staged, not yet copied. The ticket names the batch this upload rides in, so access can tell
            // whether the GPU has actually finished with it.
            return .{ .handle = gpu_texture, .size = image.size, .upload_ticket = self.gpu.pendingUploadTicket() };
        }

        /// Reads an atlas's layout and uploads the page image the layout names. Counted, like
        /// `loadTexture`.
        pub fn loadAtlas(self: *Self, handle: asset.AtlasHandle) StartError!void {
            if (comptime !config.hasGpu()) {
                @compileError("Atlas assets require gpu to be configured.");
            }
            try self.loadCounted(.{ .atlas = handle });
        }

        fn readAtlas(self: *Self, entry: *const asset.Manifest.Entry) !LoadedAtlas {
            // The key carries the kind, so an `.atlas` lookup cannot return anything else.
            const metadata = entry.metadata.atlas;

            var arena: std.heap.ArenaAllocator = .init(self.allocator);
            errdefer arena.deinit();

            const layout_path = try self.resolve(entry.artifact_path);
            defer self.allocator.free(layout_path);

            const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, layout_path, arena.allocator(), .limited(asset.max_source_bytes)) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("atlas layout '{s}': {t}", .{ layout_path, err });
                    return error.AtlasLayoutUnreadable;
                },
            };

            const layout = try arena.allocator().create(asset.AtlasLayout);
            layout.* = asset.AtlasLayout.parse(arena.allocator(), bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("atlas layout '{s}' is malformed: {t}", .{ layout_path, err });
                    return error.AtlasLayoutInvalid;
                },
            };

            // `meta.image` is relative to the directory holding the layout, which is the rule this family
            // of formats documents — so the page artifact sits beside the layout artifact. The build copies
            // it there using this same function, which is why it is shared rather than written out twice.
            const page_artifact_path = try asset.pagePath(self.allocator, entry.artifact_path, layout.meta.image);
            defer self.allocator.free(page_artifact_path);

            const mips: Mips = if (metadata.mipmaps) .{ .atlas = layout } else .none;
            const page = try self.loadImageAsTexture(page_artifact_path, .{ .color = metadata.color_space }, mips);
            errdefer self.gpu.destroyTexture(page.handle);

            // The normal map is data, not colour: linear whatever the page's colour space says, or a
            // normal's bytes would be decoded as light and every surface would face the wrong way
            // (`src/runtime/CLAUDE.md`). Mipped as deep as the page, since the sprites sit alike in it.
            const normal_page: ?LoadedTexture = if (metadata.normal_map) |normal_map| loaded: {
                const normal_artifact_path = try asset.pagePath(self.allocator, entry.artifact_path, normal_map);
                defer self.allocator.free(normal_artifact_path);
                const normals = try self.loadImageAsTexture(normal_artifact_path, .{ .color = .linear }, mips);
                if (!normals.size.eql(page.size)) {
                    self.gpu.destroyTexture(normals.handle);
                    log.warn("atlas '{s}': its normal map is {d}x{d}, its page {d}x{d}", .{ layout_path, normals.size.width, normals.size.height, page.size.width, page.size.height });
                    return error.NormalPageSizeMismatch;
                }
                break :loaded normals;
            } else null;
            return .{
                .page = page,
                .normal_page = normal_page,
                .arena = arena,
                .layout = layout,
            };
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

        fn readFont(self: *Self, entry: *const asset.Manifest.Entry) !LoadedFont {
            var arena: std.heap.ArenaAllocator = .init(self.allocator);
            errdefer arena.deinit();

            const layout_path = try self.resolve(entry.artifact_path);
            defer self.allocator.free(layout_path);
            const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, layout_path, arena.allocator(), .limited(asset.max_source_bytes)) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("font layout '{s}': {t}", .{ layout_path, err });
                    return error.FontLayoutUnreadable;
                },
            };
            const layout = try arena.allocator().create(asset.FontLayout);
            // The baker wrote it through the same format; this catches an artifact edited behind its back.
            layout.* = asset.FontLayout.parse(arena.allocator(), bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("font layout '{s}' is malformed: {t}", .{ layout_path, err });
                    return error.FontLayoutInvalid;
                },
            };

            // Beside the layout, as the build put it (`pagePath`).
            const page_artifact_path = try asset.pagePath(self.allocator, entry.artifact_path, layout.page);
            defer self.allocator.free(page_artifact_path);
            const page = try self.loadImageAsTexture(page_artifact_path, .distance, .{ .font = layout });
            return .{ .page = page, .arena = arena, .layout = layout };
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
            const resource = try self.findLoad(handle);
            if (comptime config.hasGpu()) if (findUploadTicket(resource)) |ticket| try self.gpu.waitForUploads(ticket);
        }

        /// Where the load of `handle` is, at once (`core.Assets.status`): ready once read and, for
        /// what uploads, copied.
        pub fn status(self: *const Self, handle: asset.Handle) WaitError!core.Assets.Status {
            const resource = try self.findLoad(handle);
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
                .shader, .scene, .tilemap, .prefab, .animator => null,
            };
        }

        /// Every level in one write — the image as level 0, `below` after it — each copied row by row
        /// using the pitch the backend handed back. A flat `@memcpy` only works while the staging pitch
        /// happens to be tight.
        fn upload(self: *Self, gpu_texture: Gpu.Texture.Handle, image: image_loader.DecodedImage, below: []const mipmaps.Level) !void {
            const write = try self.gpu.beginTextureWrite(gpu_texture, .{ .chain = .{ .levels = @intCast(below.len + 1) } });
            errdefer self.gpu.cancelTextureWrite(write);

            for (write.levels.constSlice(), 0..) |level, index| {
                const source = if (index == 0) image.pixels else below[index - 1].pixels;
                const source_pitch: usize = @as(usize, level.size.width) * image.texel_bytes;
                for (0..level.size.height) |row| {
                    @memcpy(level.bytes[row * level.bytes_per_row ..][0..source_pitch], source[row * source_pitch ..][0..source_pitch]);
                }
            }

            try self.gpu.endTextureWrite(write);
        }

        /// Reads the SPIR-V. Counted, like `loadTexture`, and works without a GPU — this touches no
        /// GPU, it just reads bytes.
        pub fn loadShader(self: *Self, handle: asset.ShaderHandle) StartError!void {
            try self.loadCounted(.{ .shader = handle });
        }

        fn readShader(self: *Self, entry: *const asset.Manifest.Entry) !Gpu.Pipeline.ShaderCode {
            // As above: the key guarantees the tag.
            const metadata = entry.metadata.shader;
            const path = try self.resolve(entry.artifact_path);
            defer self.allocator.free(path);

            const code = try self.readSpirv(path);
            errdefer self.allocator.free(code);
            const entry_point = try self.allocator.dupeSentinel(u8, metadata.entry_point, 0);
            return .{ .code = code, .entry_point = entry_point };
        }

        /// The loaded SPIR-V, or null if it has not been loaded. Never loads and never fails.
        pub fn shaderCode(self: *const Self, handle: asset.ShaderHandle) ?Gpu.Pipeline.ShaderCode {
            const loaded = self.findResource(.{ .shader = handle }) orelse return null;
            return loaded.shader;
        }

        /// SPIR-V is consumed as `[]const u32`, and `readFileAlloc` gives back unaligned `[]u8` — so
        /// allocate the words and read into their bytes rather than casting afterwards.
        fn readSpirv(self: *Self, path: []const u8) ![]const u32 {
            const file = try std.Io.Dir.cwd().openFile(self.io, path, .{});
            defer file.close(self.io);

            const size = try file.length(self.io);
            if (size == 0 or size % @sizeOf(u32) != 0 or size > max_shader_bytes) return error.InvalidShaderArtifact;

            const code = try self.allocator.alloc(u32, size / @sizeOf(u32));
            errdefer self.allocator.free(code);

            var buffer: [4096]u8 = undefined;
            var reader = file.readerStreaming(self.io, &buffer);
            try reader.interface.readSliceAll(std.mem.sliceAsBytes(code));

            return code;
        }

        /// Reads a scene file's bytes. Counted, like `loadTexture`, and works without a GPU. Parsing them is the
        /// engine's job (`engine.scene.Scene.parse`), since the components a scene holds are the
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
        fn readSceneFile(self: *Self, asset_handle: asset.Handle, entry: *const asset.Manifest.Entry) ![]const u8 {
            const path = try self.resolve(entry.artifact_path);
            defer self.allocator.free(path);
            return std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, max_scene_bytes) catch |err| {
                if (err != error.OutOfMemory) log.warn("{t} '{s}': {t}", .{ std.meta.activeTag(asset_handle), path, err });
                return err;
            };
        }

        /// Reads and parses a tilemap. Counted, like `loadTexture`, and works without a GPU. The tileset atlas it names
        /// is not loaded here — whoever draws the tilemap loads it, and owns its lifetime.
        pub fn loadTilemap(self: *Self, handle: asset.TilemapHandle) StartError!void {
            try self.loadCounted(.{ .tilemap = handle });
        }

        fn readTilemap(self: *Self, entry: *const asset.Manifest.Entry) !LoadedTilemap {
            const path = try self.resolve(entry.artifact_path);
            defer self.allocator.free(path);

            var arena: std.heap.ArenaAllocator = .init(self.allocator);
            errdefer arena.deinit();
            const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, path, arena.allocator(), .limited(asset.max_source_bytes)) catch |err| {
                if (err != error.OutOfMemory) log.warn("tilemap '{s}': {t}", .{ path, err });
                return err;
            };
            // The build validated it already; this catches an artifact edited behind the build's back.
            const parsed = asset.Tilemap.parse(arena.allocator(), bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("tilemap '{s}' is malformed: {t}", .{ path, err });
                    return error.TilemapInvalid;
                },
            };
            const map = try self.allocator.create(asset.Tilemap);
            errdefer self.allocator.destroy(map);
            map.* = parsed;
            return .{ .arena = arena, .map = map };
        }

        /// The loaded tilemap, or null if it has not been loaded. Never loads and never fails. The pointer
        /// is valid until the tilemap is unloaded.
        pub fn tilemap(self: *const Self, handle: asset.TilemapHandle) ?*const asset.Tilemap {
            const loaded = self.findResource(.{ .tilemap = handle }) orelse return null;
            return loaded.tilemap.map;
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
            const removed = self.loaded.fetchRemove(handle).?;
            switch (removed.value.state) {
                .ready => |resource| self.release(resource),
                .failed => {},
            }
        }

        /// Serve the artifacts under `artifact_root` from now on (`core.Assets.openRoot`): its manifest
        /// read before the old one goes, so one that cannot be read leaves this root served. Refused
        /// while anything is loaded (`error.AssetsStillLoaded`). The revision moves.
        pub fn openRoot(self: *Self, artifact_root: []const u8) OpenRootError!void {
            if (self.loaded.count() > 0) return error.AssetsStillLoaded;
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
        /// in place: its count kept, its old resource released. A tilemap keeps its pointer, its
        /// contents replaced. An asset whose load failed is read again whatever changed: the build may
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
            if (reads.items.len > 0) self.revision += 1;
            return reads.items.len;
        }

        /// `handle`'s resource made `resource`, its count kept, or a failed load mended. A tilemap's map
        /// stays where it was — the pointer `tilemap` hands out — its contents replaced.
        fn replace(self: *Self, handle: asset.Handle, resource: Loaded) void {
            const counted = self.loaded.getPtr(handle).?;
            const old = switch (counted.state) {
                .ready => |old| old,
                .failed => {
                    counted.state = .{ .ready = resource };
                    return;
                },
            };
            switch (resource) {
                .tilemap => |fresh| {
                    const kept = old.tilemap;
                    kept.map.* = fresh.map.*;
                    self.allocator.destroy(fresh.map);
                    var retired = kept.arena;
                    retired.deinit();
                    counted.state = .{ .ready = .{ .tilemap = .{ .arena = fresh.arena, .map = kept.map } } };
                },
                else => {
                    self.release(old);
                    counted.state = .{ .ready = resource };
                },
            }
        }

        /// Whether an asset loaded under `old` reads the same under `new`: the same metadata, the same
        /// artifact, and for an atlas or a font the same pages beside it — named by the loaded layout,
        /// which is the new one's too when the artifacts match.
        fn isUnchanged(self: *Self, old: *const asset.Manifest.Entry, new: *const asset.Manifest.Entry, resource: Loaded) !bool {
            if (!try self.isSameMetadata(old.metadata, new.metadata)) return false;
            if (!try self.isSameFile(old.artifact_path, new.artifact_path)) return false;
            switch (resource) {
                .atlas => |loaded_atlas| {
                    if (!try self.isSamePage(old, new, loaded_atlas.layout.meta.image)) return false;
                    if (old.metadata.atlas.normal_map) |normal_map| if (!try self.isSamePage(old, new, normal_map)) return false;
                },
                .font => |loaded_font| if (!try self.isSamePage(old, new, loaded_font.layout.page)) return false,
                .texture, .shader, .scene, .prefab, .tilemap, .animator => {},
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
            const old_page = try asset.pagePath(self.allocator, old.artifact_path, page);
            defer self.allocator.free(old_page);
            const new_page = try asset.pagePath(self.allocator, new.artifact_path, page);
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
                .loadShader = &Adapter.loadShader,
                .shaderCode = &Adapter.shaderCode,
                .loadScene = &Adapter.loadScene,
                .sceneBytes = &Adapter.sceneBytes,
                .loadTilemap = &Adapter.loadTilemap,
                .tilemap = &Adapter.tilemap,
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

        /// What a manager without a GPU answers for the kinds that need one: `error.NeedsGpu` at the
        /// load, and nothing resident.
        const NoGpu = struct {
            fn loadTexture(_: *anyopaque, _: asset.TextureHandle) !void {
                return error.NeedsGpu;
            }
            fn texture(_: *anyopaque, _: asset.TextureHandle) ?core.Assets.Texture {
                return null;
            }
            fn loadAtlas(_: *anyopaque, _: asset.AtlasHandle) !void {
                return error.NeedsGpu;
            }
            fn atlas(_: *anyopaque, _: asset.AtlasHandle) ?core.Assets.Atlas {
                return null;
            }
            fn loadFont(_: *anyopaque, _: asset.FontHandle) !void {
                return error.NeedsGpu;
            }
            fn font(_: *anyopaque, _: asset.FontHandle) ?core.Assets.Font {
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
    // A build with no GPU must still instantiate the manager: the texture and atlas operations are
    // gated, and the paths that merely *mention* textures (`deinit`, `unload`) have to compile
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
    _ = &Headless.prefabBytes;
    _ = &Headless.loadAnimator;
    _ = &Headless.animatorBytes;
    _ = &Headless.loadTilemap;
    _ = &Headless.tilemap;
    _ = &Headless.unload;
    _ = &Headless.wait;
    _ = &Headless.status;
    _ = &Headless.reloadIfChanged;
}

/// The artifact root its tests share — test builds only, so it can never reach an app. See
/// `testing.zig`.
pub const testing = if (@import("builtin").is_test) @import("testing.zig") else @compileError("Manager.testing is for test builds");

test {
    _ = @import("manager_test.zig");
}
