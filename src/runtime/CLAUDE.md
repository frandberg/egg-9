# src/runtime/

The executable's entry point and main loop. The root `CLAUDE.md` holds the build commands, the
layering diagram and the project-wide design principles; `src/core/CLAUDE.md` holds the interfaces
the runtime hands to an app.

- `main.zig` is the actual `pub fn main`; it builds `Runtime(app_desc)` from the `app` module's
  `app_desc` (an `application.Desc`: the app, the platform, and the window each canvas becomes — the
  `application` module is the contract, `src/application/CLAUDE.md`) and runs it.
  - **The fixed time step is the app's** (`Declaration.time_step`, which every app writes out): its
    physics is tuned to its step. `Runtime.Desc` had the field and `main` always passed the default, so
    no app could choose; then it was `Desc.fixed_time_step`, the program's; it is declared on the app
    now, so the editor playing a game reads it too.
  - **It forwards the app's `std_options`** when the app's root module declares one. Only an
    executable's root module can set `std_options` — and with them a `logFn` — and `main.zig` is that
    root, so without the forward no app could see its own log. The editor's log panel is the reason.
    A `logFn` has no context argument, so whatever it feeds is global by necessity.
  - **And it appends the GPU backends' default levels** (`platform/gpu_backend.zig`'s
    `default_log_scope_levels`: Vulkan at `warn`) after the app's own `log_scope_levels`, so an app
    naming a backend's scope wins — `std.log` takes the first match. A per-scope level is a root's to
    set, like a `logFn`. The runtime's own lines are under `runtime`, its asset manager's included.
- `runtime.zig` defines `Runtime(comptime desc: application.Desc)`, specialised on the app and its
  platform (`desc.app`, `desc.platform`; `application.validateDesc` checks both and the windows), which
  owns the fixed-timestep main loop: poll events → update → render → submit → present, gated at
  compile time by which services are enabled. It owns program lifecycle and the canvases the app
  declared — no game types, no scene data. `context()` is where services are handed to the app; add
  one there and on `application.Context`.
  - **It runs the app as an `application.Hosted`**, which holds the app and its input and clears the
    input's edges after each update — the rule the editor's play shares. It used to keep its own
    `InputState` and clear before the drain; the two points are the same moment. Generic over the app,
    it calls the app directly: the function-pointer table it was handed (`reflect`) went.
  - **It makes the window and surface for every canvas the app declares** before `onInit` — titled and
    sized by the program's `desc.windows` (`Desc.findWindow`), never by the app — and destroys them
    after `onDeinit`, surface before window, since the app's renderers draw to them. **A reversal: apps
    made their own**, and the runtime only kept each surface its window's size; the app now declares and the
    runtime provides, so a host that is not the runtime can provide the same canvases its own way.
    Each canvas is a `core.WindowSystem.Canvas` whose context is its `presentation/CanvasWindow` — the
    window, its surface and the window system — in `windows`, where it stays while the app runs: the
    window's handle as its id, so the window system's events name it already, and the surface as its
    target. **`windows` is also the pairing that keeps a surface its window's size**, which a
    `SurfacePairs` list held once beside it, with an unreachable failure on adding to it.
  - **`context()` builds through `application.Context.init`**, which asserts the app was given what it
    declared, and reads each canvas from `windows` by name, asserting every one was made.
  - **`windows_made` counts the windows as each is finished**, and `destroyWindows` takes exactly that
    many, last first — the unwind for a failed `init` and `deinit` alike. A window whose surface fails
    is destroyed where it was made, being not yet counted. The `errdefer` names `runtime`, as below.
  - **Closing a window ends the program unless the app asks** (`on_close = .ask`): then
    `window_quit` reaches its `onEvent` and the program ends when `onUpdate` returns `.quit`. The
    editor's guard against losing unsaved edits is the case.
  - **The platform must provide what the app declares, checked at compile time**: canvases need a
    window system and presentation; the device or an `onRender` needs rendering. A headless app
    (`Runtime(.{ .app = Headless, .platform = .{}, .windows = &.{} })`) is instantiated in a
    `comptime` block so the no-GPU paths cannot rot unseen — **and its `init` is named there too**: Zig
    analyses a method only when something refers to it, so the instantiation alone left the headless
    startup uncompiled. Checked with a `@compileError` planted on that path: it fired with the line and
    not without it.
  - **`init` builds every subsystem straight into `runtime`, and every `errdefer` names
    `runtime.<field>` — never a local.** The backends hold their hash maps and array lists *by
    value*, so the moment a local is copied into `runtime` the two stop sharing state: anything
    allocated through `runtime.gpu` afterwards — by the asset manager, or by the app inside
    `initApplication` — grows maps whose headers the local never sees. Unwinding through the local
    frees the stale headers and leaks the rest. That was real and measured: a failing `onInit` leaked
    seven allocations made inside `ResourceManager` and `TransferContext`, and it is zero now.
    - The old shape had the right *comment* — `gpuContext()` must come from `runtime.gpu`
      because it is a fat pointer — and the wrong errdefers, which is the easy half to miss.
    - Building as locals and assigning at the end cannot be rescued by adding a second set of
      errdefers: an `errdefer` cannot be cancelled, so both sets would run and double-free.
    - `shutdown.install` takes `&runtime.is_running`, so it has to come *after* the struct assignment.
      It used to come before, against uninitialized memory, and the assignment then overwrote the
      value it had been handed — and there was no `errdefer uninstall`, so a failed init left a signal
      handler pointing at memory `allocator.destroy(runtime)` had just released.
    - The unwind path waits for device idle, matching `deinit`. The app submits nothing during
      `onInit`, but it does create GPU resources and the unwind destroys the device.
  - **Startup order: the GPU library, the window system told where it is, the window system, the GPU
    backend.** GLFW reads the Vulkan loader as an *init* hint, so it is handed over
    (`platform/integration.zig`, `connectLoader`) before the window system starts — afterwards it is
    ignored and GLFW opens `libvulkan` itself, absent from a MoltenVK-only dist bundle. The GPU
    backend comes last because it needs the window system's instance extensions. Teardown is the
    reverse, the library last. The window system used to start first, so the hint never took.
  - **The runtime never switches on a backend union itself.** `platform/gpu_backend.zig` and
    `platform/window_system_backend.zig` wrap each backend, and `platform/integration.zig` pairs the
    two (the loader hint, the WSI description, surfaces from windows) through the `*_integration`
    module for the configured pair.
  - **`gpu_bootstrap` is a field, not a local.** It owns the dynamic library every Vulkan entry point
    was resolved from, so it must outlive `gpu` and be closed after it — as a local it simply
    went out of scope at the end of `init` and the library stayed open for the process lifetime.
    `deinit` closes it after `gpu.deinit()`; closing it earlier would unload the code behind
    every function pointer still reachable.
- **Layout** (root `CLAUDE.md`, Structure): the root holds the program — `main.zig`, `runtime.zig`
  (the loop) and `tests.zig` — and each service it provides has a
  directory: `asset_manager/` (the loader, and `install_root.zig`, where an install keeps its
  artifacts), `presentation/` (`CanvasWindow`: the window and surface it makes for each of an app's
  canvases, as the canvas), and `platform/` (the backends, where they meet, and `shutdown.zig`, the
  signals the process gets from its platform). **A move:** `assets.zig`,
  `presentation.zig` and `SurfacePairs.zig` sat loose at the root beside the loop.
- `asset_manager/` — the runtime asset loader, which is its own `core.Assets`
  (`Manager.assets()`), and where its artifacts live. The adapter used to be in `assets.zig`, erasing
  the whole *runtime* and reaching `runtime.asset_manager` through it, so an `Assets` could only exist
  with a runtime around it; a headless test holding a manager could not hand an engine helper
  (`AssetSet`) the real interface. On the manager, it can. The runtime owns the manager because *where assets live on disk* is a packaging concern: `install_root.rootPath`
  resolves `install_options.assets_subpath` against the executable's own directory, so an install
  keeps working after it's copied. Loading is explicit and cached; texture format comes from
  `texture.MetaData.color_space`. Note the manager must be constructed **after** `runtime.* = …`,
  since `gpuContext()` is a fat pointer into `runtime.gpu`.
  - **Colour textures must declare `color_space: srgb`, not `linear`.** The scene target is linear
    fp16 and the post pass (`PostPass`) encodes to the display's format exactly once, at the end of the frame
    — so everything *entering* the scene has to be linear already. A texture declared `linear`
    loads as `r8g8b8a8_unorm`, which means its sRGB-authored bytes are sampled *without* decode,
    land in the scene still gamma-encoded, and are then encoded a second time on the way to the
    surface — every colour is sRGB-encoded twice and the image comes out washed out, bright and
    flat. Declaring `srgb` loads `r8g8b8a8_srgb`, so the hardware decodes on sample: the round trip
    is exact and blending happens in linear space, which is where it belongs. See
    `src/engine/CLAUDE.md` for why the scene format is pinned to linear fp16 rather than inherited
    from the surface.
  - `linear` is for data that is not colour — normal maps, masks, roughness — where the bytes mean
    what they say and a gamma curve would corrupt them. **An atlas's normal map is loaded linear
    whatever its atlas's `color_space` says** (`atlas.MetaData.normal_map`): the page beside it is
    colour and the normal map never is, so one setting cannot serve both. It is mipped as deep as the
    page, refused if its size is not the page's (`error.NormalPageSizeMismatch`, logged with both),
    and owned by the atlas — destroyed with it, waited for with it, and `atlas()` is `null` until
    both are resident.
  - This is invisible from either side alone: the registry looks reasonable, the render targets look
    reasonable, and the result is a plausible image that is merely *wrong*. The platformer shipped
    every texture as `linear` from the start and nobody noticed until artwork with real mid-tones
    arrived.
  - **Textures and atlas pages are mipped at load, on the CPU** (`asset_manager/mipmaps.zig`), unless
    their metadata says `mipmaps: false`. Each texel is its four parents averaged, colour weighted by
    alpha so a transparent texel's colour does not darken an edge, and sRGB art averaged as light
    (`math.srgbToLinear`) — averaging encoded bytes comes out too dark: black and sRGB 188 average to
    137, not 94. Every level goes up in one write.
    - **Not a blit chain, which the plan once said.** `vkCmdBlitImage` needs a graphics-capable queue;
      uploads go to a transfer-only family where one exists, and blitting on the graphics queue would
      tie uploads back to frames. The loader already holds the decoded pixels, and a copy per level
      works on any queue. Build time is their home once textures are compressed.
    - **A font's page is `r8_unorm`, mipped by plain averages** (`mipmaps.Texels.distance`,
    `image_loader.loadR8`): a distance is data, not colour — decoding it as sRGB would move every
    edge, the same trap as the colour-space one above in the other direction — and one byte a texel,
    since it is one number. Mipped as deep as its glyphs' padding allows
    (`asset.FontLayout.countMipLevels`), with no metadata to switch it off: text is drawn at every
    size. Headless, a font load is `error.NeedsGpu`, as an atlas's.
  - **An atlas page is mipped only as deep as half the smallest gap between its frames**
      (`asset.AtlasLayout.countMipLevels`, the layout's own question): at a deeper level, a sprite's edge texel — and the filter's neighbour of it —
      covers its neighbour's pixels. It assumes each frame's padding is its own extrusion, split evenly,
      as packers write it. The platformer's 4 px gaps give two levels.
  - **The manager has headless tests** (`asset_manager/manager_test.zig`, in `zig build test`), on an
    artifact root they share as `Manager.testing` (`testing.zig`, test builds only). **The engine's
    half is not here**: `AssetSet` against the manager, and `Scene.parse` reading what it loads, are
    `tests/assets/asset_set.zig`, because a test that crosses modules lives under `tests/` — they were
    here once, and made the runtime's tests import the engine the runtime never names. Its own tests
    run `Manager(.{})` with no GPU, against a real artifact root in `std.testing.tmpDir` whose manifest is
    written with `asset.Manifest`'s own `write`, so the test cannot drift from the format. They cover
    what works without a GPU — scenes, tilemaps and prefabs today, reference counting through them (the count
    is kind-independent, so a tilemap stands for an atlas), and the place shader and manifest tests
    belong.
  - **Reloading (`reloadChanged`) reads the manifest again and, for each loaded asset whose files or
    metadata changed, reads it again in place** — the same `read` a first load does — keeping its
    count; the old resource is released (a texture's destroy waits for the device: once per build,
    not per frame) and a tilemap keeps its pointer, its contents replaced. `revision` moves when
    anything was replaced. An asset the new manifest lacks is kept, with a warning; one that fails to
    read is kept as it was. **Changed is decided by content, not by path**: a default build's
    artifacts are one cache directory named for its contents (`createArtifacts`' `WriteFile`), so one
    changed artifact moves every path, and the old files, still in the cache, are compared with the new
    byte for byte. A packaged install's paths never move, so it never reloads — reloading is a
    development loop. A shader's `entry_point` is the manager's own copy now, since the manifest it
    was borrowed from is replaced.
    - **The runtime asks once a second, and only for an app declaring `reload_assets`**
      (`Runtime.watchAssets`, before the update that may see the revision move): a stat of the
      manifest, then a reload when its time changed. Polled rather than watched — a stat a second
      costs nothing, and file watching is a platform integration of its own on three platforms. A
      manifest caught half written is a warning, and waited past: the next install moves its time
      again. The manager logs a failed read at its caller's level — fatal at startup, a warning for a
      reload — which is also what lets the test of a broken manifest run under a runner that fails any
      test logging an error.
    - Tested headless (`manager_test.zig`) on a rebuilt artifact root (`testing.rebuildArtifactRoot`:
      every artifact in a new directory, two of them changed): exactly those two read again, the
      scene's two references kept, the tilemap's pointer kept with its new cells, the unchanged prefab
      left alone, the revision moved once; a broken manifest leaves everything. Inverted: a count
      reset, a pointer not kept, every moved file a change and none, the revision not moved.
  - **Each entry is `Counted`: a reference count and the resource.** Every `load*` starts with
    `addReference`, which turns a repeat load into a lookup, and the first load `insert`s with one
    reference; `unload` frees at zero. `deinit` frees everything whatever its count — the owners are
    going away with the manager. See `src/core/CLAUDE.md` for why loads are counted. Rooted
    in a separate module instance (`Modules.runtime_tests`, rooted at `src/runtime/tests.zig`), because the `runtime` module is a
    per-app template that needs `install_options` and an `app`, which a test has neither of.
- `platform/gpu_backend.zig` and `platform/window_system_backend.zig` select and wrap the
  concrete backend (currently Vulkan / GLFW) behind the same shape the runtime expects.
- `platform/shutdown.zig` installs a signal handler so `SIGINT` cleanly flips `is_running` and lets `run()`
  exit its loop (this is what the platformer smoke-test workflow under `### Verifying changes` in the
  root `CLAUDE.md` relies on).
