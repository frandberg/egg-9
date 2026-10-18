# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

egg-9 is a small Zig game/graphics engine with a Vulkan backend and GLFW windowing, built around
explicit rendering control rather than a scene-graph engine. `sandbox/` is the sample app used to
exercise engine features. Zig `0.17.0` is required (see `build.zig.zon`).

## Build & run

**One build script, two intended shapes.** `zig build` at the repo root builds the engine, the
sandbox and the editor, so working on all of them together is a single command. That is a convenience of living in
this repo — **not** how a real project consumes egg-9. A downstream project declares egg-9 in its
`build.zig.zon` and reaches it with `@import("egg_9")` plus `b.dependency(...)`; that path is real
and has been exercised end to end (the sandbox was briefly built that way, all install kinds
included).

To keep the in-repo shortcut honest, `sandbox/build.zig` and `editor/build.zig` go only through the
engine's **public** build API — the same `App` and `assets` a consumer sees. The one difference is
how they get hold of the engine: `Modules` passed in directly where a consumer would call
`b.dependency`, which is why each imports `build/internal/modules.zig` — for that type and nothing
else. If something the sandbox needs isn't reachable through
`build.zig`'s `pub` declarations, that's a gap in the public surface.

- `zig build` — build the engine, the sandbox app and the editor.
- `zig build sandbox` — build and run the sandbox app.
- `zig build editor` — build and run the scene editor (`editor/`), which edits the sandbox's
  `assets/scenes/level.json` in place; `-DEditorScene=<path>` picks another scene source.
- `zig build test` — run the `asset`, `utils`, `core`, `engine`, `math`, `application`, `asset_tool`/`asset_ops`,
  asset-manager and `imgui_integration` tests (registry/manifest/atlas/tilemap JSON round-trips, uuid parsing, the artifact-path scheme, the default
  asset-name rule, `asset_tool add`'s reflective flag parsing, the atlas pixels-to-texcoords
  conversion, the input fold's edges and focus rules, the sprite pass's draw order, quad packing, view culling and camera bounds, collision
  detection, dynamics and `moveAndSlide`, randomized physics invariants, the follow camera, vector/matrix/transform
  maths, the one rotation and the grid, component scene save/load round-trips and queries through `engine.scene` and every rule
  of what a scene may hold, debug lines, shape outlines and the physics debug view through a recording drawer, an app initialised where it lives, tilemap collider
  merging and placement, the bounded inline containers, the generational slot map, a time step in seconds, each platform's settings directory, the asset manager loading a scene and a
  tilemap headless from a real artifact root, the asset pipeline end to end on its own fixtures
  (`tests/assets/`: the real `createArtifacts` and `createManifest`, every manifest entry opened and its
  bytes checked — SPIR-V, PNG), the engine's `AssetSet` and scene format against the real asset manager
  (`tests/assets/asset_set.zig`), the runtime's window-to-surface pairing, the inspector's walk through a headless ImGui frame,
  ImGui viewports' mapping and drag payloads, the log ring, and the editor's own logic in
  `editor/src/tests.zig` — selection, history, the clipboard, the grid, framing, picking's ranking,
  tile edits and the overlay that serves them, the play session, carrying an edit across a selection). Scoped to those on purpose: it stays runnable while the rest of the tree is mid-refactor. Add
  roots to `Modules` in `build/internal/modules.zig` and their steps to `addTests` in `build.zig` as
  they gain tests. **A module needs a
  `test { _ = @import(...); }` block in its `root.zig`** naming the files with tests — without it
  the test binary builds, reports success and runs nothing.
  - **Both halves are required, and the failure is silent twice over.** `math` demonstrated it: its
    fourteen tests ran nowhere because the module had no test step, and adding the step collected
    **zero**, because `root.zig` re-exports `Vector`/`Matrix`/`Transform` as `pub const` imports and
    that is not enough — Zig collects tests only from files the root pulls in *for analysis*. The step
    reported "success" either way. If a new test step shows no count in `--summary all`, that is this.
  - **Every test root names every file of its module**, tests or not, directly or through a
    namespace file's own block — so a test written later runs the day it is written. A file is left
    out only when the test root's build module cannot compile it: the runtime's program (`main`,
    `runtime.zig`, `platform/`'s backends), which needs the backends and an app; and `asset_tool`'s
    `ops.zig`, a module of its own with its own test step. The engine's and the Vulkan backend's
    blocks were written this way first; the rest caught up when a scan found about sixty files no block
    reached.
  - **The count includes one per collection block.** Zig counts each `test { _ = @import(...); }` as
    a test, so `71/71` is 64 named tests plus seven blocks. Compare against named tests plus one per
    block when checking that a file is collected — `utils` reporting 5 for uuid's 4 is what exposed
    `union_map`'s test as never running.
- `zig build test-gpu` — the Vulkan backend against a **real headless device**: the global bindless
  tables (index assignment and reuse, a full table, offscreen runs reclaimed across resizes with the
  frame-slot index at depths 1/3/4), per-slot buffer GPU addresses, readback, the update-after-bind
  limit query,
  the frame-scoped-write rejections, and validation-clean offscreen frames. Never part of `test`. See
  `### Testing` below.
- `zig build bench-physics --release=fast` — times `World.findContacts` at 256 to 16k bodies on a
  static and a moving world, and `World.step` with every body dynamic at 1, 4 and 8 sub-steps
  (`bench/physics.zig`). Refuses to run in a debug build. Benchmarks live
  in `bench/`, beside `tests/`; never part of `test`.
- `zig build test-golden` — one fixed scene through `Renderer2D` → readback, compared against
  `tests/rendering/references/scene.png` and against hand-derived probe pixels; background layers
  through `Renderer2D.drawBackground` against `background.png` and their own probes; nearest and linear quads, and nearest and linear background layers, in one frame each, probed at a texel boundary; a quad with no texture drawn as exactly its tint; and one fixed ImGui frame through `imgui_integration.Renderer`, against
  `references/imgui_{srgb,unorm}.png` and its own probes, plus an offscreen target shown as an ImGui
  image at depth 3 and an app image's nearest filter. `EGG9_UPDATE_GOLDEN=1` rewrites the reference. Never part of `test`.
- `zig build asset-reg -- <command>` — edit `sandbox/assets/registry.json` through `asset_tool`:

  ```sh
  zig build asset-reg -- add --texture=textures/hero.png --color-space=srgb
  zig build asset-reg -- add --shader=shaders/post.frag --stage=fragment
  zig build asset-reg -- add --tilemap=tilemaps/ground.json
  zig build asset-reg -- set --name=hero --color-space=srgb
  zig build asset-reg -- remove --name=hero
  zig build asset-reg -- list
  ```

  **Opt-in and never part of the default build**: it writes a committed source file, and the
  artifact graph is built from `registry.json` at *configure* time, so an asset you add is visible
  to the *next* `zig build`. The `--` is forced rather than chosen — see `build/CLAUDE.md`.
  Going through `zig build` is also deliberate: it is the ecosystem-normal shape for a dev tool
  (`npm run x -- args`, `cargo run --bin x -- args`, `./gradlew x`, both of the first two carrying
  the same `--`) and the only established one in Zig, where build steps are the toolchain's sole
  entry point. The binary is installed too, and `--registry` is optional — it falls back to the
  nearest `registry.json` at or above the working directory — so
  `cd sandbox/assets && ../../zig-out/bin/asset_tool list` works, which is also the route where the
  shell can complete the anchor-relative paths the registry stores.
- `zig build install` — builds and installs the app and its assets, into
  `<install-root>/Resources/<app>/Assets/` for a `.default` build (per app, so two apps in one
  `zig-out` do not overwrite each other's manifest) and `Resources/Assets/` inside a packaged one. For a `.default` build that is `manifest.json` alone beside
  the executable; the artifacts stay in the build cache and the manifest names them absolutely. For
  `portable`/`dist` the artifacts are installed beside it. Asset *sources* are not installed for any
  kind. There is deliberately no separate "build the assets" step — installing is what produces
  them, so there is only ever one copy and one location to inspect.
- `zig build -DSBInstallKind=portable|dist` — build the sandbox for portable/dist installation. The
  two differ **only on macOS**, where `dist` bundles MoltenVK and `portable` links against a local
  Vulkan SDK install; on Windows and Linux they produce identical output, since neither bundles a
  Vulkan library and neither installs sources. `-DEDInstallKind=` is the same choice for the editor.
- `zig build --fetch` — fetch all `build.zig.zon` dependencies (needed once for offline builds).

There is no lint command configured in `build.zig`. Window, surface, swapchain and input have no
automated coverage; those are verified by building and smoke-testing the sandbox (see below).

### Testing

**Pick the tier by one question: does the thing under test need a device?**

- **No → a unit test in `zig build test`**, in the same file as the code, never `pub`-ified for the
  test's sake. Formats and parsers, maths, draw order, culling, path schemes, flag generation.
- **Yes, and the API conversation *is* the subject → a device test in `zig build test-gpu`**, in
  `src/vulkan/tests/`, one file per subject, on the shared device from
  `src/vulkan/tests/harness.zig`. Resource lifetime, descriptor bookkeeping, frame-slot logic, limits
  queries, and error paths only a real driver produces.
- **Yes, and the subject is what reaches the screen → `zig build test-golden`**, in
  `tests/rendering/`. Orientation, blending order, colour encoding, sub-rects: everything whose
  failure is a wrong picture rather than a wrong return value.
- **Yes, and it needs a window → the sandbox smoke test** below. Nothing else covers presentation.

**Where a test file goes follows from what it tests, not from which tier it is in:**

- **A test of a file's own logic sits in that file**, usually because it needs the file's private
  declarations — `computeDrawOrder`, `packQuad`, `tileQuads`. Most unit tests are this kind; the
  exceptions are whole-format round trips that reach nothing private, which get a `*_test.zig` beside
  the code (`entities/store_test.zig`, `asset_manager/manager_test.zig`).
- **A test that sets up real resources and checks behaviour through the public API gets its own
  file, inside the module it tests** — `src/vulkan/tests/`. These reach nothing private, so sitting
  beside the code buys nothing, and each one exercises several files at once; in place they had
  grown to a quarter of `render_context.zig`.
- **A test that crosses modules lives under `tests/` at the repo root**, named for its subject. The
  golden test is the engine's render systems running on the Vulkan backend: it cannot live in
  `src/engine/`, whose module is backend-agnostic and cannot import `vulkan_api` — a file there that
  its own module cannot compile is a trap for whoever next tidies the engine's test block. `src/`
  stays modules only.

The rules that come with it:

- **Don't fake `Gpu.Context` or `CommandBuffer`.** They are 40 and 16 non-optional vtable
  entries, so a fake is a compile error after every interface change; handles are minted *above* the
  vtable (`Buffer.Handle.next()`), so a fake needs a handle-keyed store before a second call means
  anything; and the subtle parts — which `destroy*` calls stall, which writes need a frame slot — are
  invisible to a fake by construction. A fake verifies agreement with the fake. The real device is
  reachable headless (`presentation = false`, no `wsi_api`), so there is no reason to.
  - **The exception: fake an interface of about one method when the subject is the *caller's*
    control flow.** `Frame` is one method, and `renderer2d/SpritePass.zig`'s `testFrame` is what lets
    `"draws do not survive a frame that failed"` drive `render`'s error path with no device.
- **Validation errors fail device tests for free.** The debug messenger logs them at `.err`, and
  Zig's test runner fails any test that logs at `.err` — no `std_options` needed (and none is
  possible: the runner is the root and declares its own). So a device test that makes legal calls
  has also been checked by the validation layer. Two caveats: warnings do not fail, and a bare ICD
  (MoltenVK with no Khronos loader) loads no layer at all, which `harness.device` prints.
- **An error-path test must not hit a `log.err` on the way.** The same runner rule fails it. The
  error returns in `ResourceManager` do not log; a `void` cleanup path does (`src/core/CLAUDE.md`), so
  a test that destroys something twice will fail for the log, not the behaviour.
- **Skips must be loud.** Without a Vulkan library both GPU steps print why and report *skipped*,
  never passed. A skip that reads as a pass is "a test that passes is not a test that works" again.
- **A golden test needs probes, not just a reference.** The reference is generated by the code under
  test, so on its own it pins whatever the code did the day it was written. `tests/rendering/golden.zig`
  also asserts a handful of pixels whose values are derived by hand in the comments beside them —
  the clear colour's encode, which corner of the texture lands where, the blend of the overlap.
  Those are what fail on a wrong first render; the reference is what catches the drift no probe
  names. Both were checked by inversion: a V flip, a reversed sort and a disabled shader encode each
  fail probes, and quads shrunk by a fraction of a pixel pass every probe and fail the reference.
- **Look at a regenerated reference before committing it.** `EGG9_UPDATE_GOLDEN=1` writes whatever
  rendered.
- **`--fuzz` exists in Zig 0.17**, and the three JSON parsers (`Registry.zig`, `Manifest.zig`,
  `format/AtlasLayout.zig`) are the natural first targets. Nothing uses it yet.

### Verifying changes

- For changes that affect engine runtime behavior, prefer `zig build` plus a short sandbox smoke test
  over trusting the build alone.
- Run the *installed* binary directly so an interrupt signal targets the actual process, not the
  build runner:
  ```sh
  zig build install && ./zig-out/bin/Sandbox & pid=$!; sleep 3; kill -INT "$pid"; wait "$pid"
  ```
- Do not rely on interrupting `zig build sandbox` — that can signal the build runner instead of the
  spawned app and leave the window open.
- Never run the sandbox without sending an interrupt within a few seconds.
- If a build fails, confirm the failure is caused by your own changes before fixing it. If unrelated
  errors are blocking the build, ask before refactoring other parts of the code to make it pass.

### Plans

- **A plan that touches more than one part of the tree says where each change lands.** Tag every
  item with its part — **[engine]**, **[core]**, **[application]**, **[runtime]**, **[vulkan]**,
  **[assets]**, **[tools]** (`asset_tool`, the build), **[imgui]**, **[editor]**, **[sandbox]**,
  **[tests]**, **[docs]** — and an item spanning several with each of them. The reader can then see at
  a glance what moves in the engine, what is editor behaviour and what is only the sample app, and
  check each against the rule for its part: engine code an app other than the editor would call,
  editor code nothing else would, a sandbox that only uses the engine.

## Architecture

The codebase is layered strictly bottom-up; each layer only depends on the ones below it, and higher
layers depend on interfaces, not concrete backend types.

```
math, utils                     leaf modules — no engine dependencies
  └─ asset                      asset vocabulary and file formats (utils, for `Uuid`)
  └─ core                       backend-agnostic interfaces (src/core/)
       └─ engine ("egg-9")      camera/rendering/scenes/physics, built on core interfaces
            └─ imgui_integration Dear ImGui on core + engine (src/imgui/)
       └─ application           the app contract: Declaration, Context, Request, Hosted (src/application/)
            └─ sandbox game     sample game, an app (engine + application)
                 └─ sandbox     the sandbox program: its game on GLFW and Vulkan
            └─ editor           scene editor app, on imgui_integration; hosts the sandbox's game

glfw_api, vulkan_api            concrete backend implementations of core interfaces
  └─ vulkan_glfw_integration    where the two meet: the loader hint, WSI, surfaces (neither imports the other)
       └─ runtime                glues backends + core + an application into one executable
```

The engine never names `application`, and the runtime never names the engine. An app — a game, the
editor — imports both: the engine for what it builds with, the contract for what it is
(`src/application/CLAUDE.md`).

### Structure

**This section is the source of truth for where code lives.** A module's `CLAUDE.md` that disagrees
with it is wrong, and so is the code it describes. An exception is recorded here, with its reason,
before it is written.

The tree is the map of the system: reading the directory listing alone should tell anyone where any
piece of work is done and where new work goes. Every rule below protects that.

**Where code goes**

- **A file lives in the subsystem whose work it does.** Drawing is the renderer's; a physics world's
  debug view is physics'; a format conversion is the format file's; a unit conversion is a utility.
  Name the subsystem before creating the file, and put it there. If none fits, that is a design
  decision: make the subsystem deliberately — a directory, a line in its `CLAUDE.md` — never a file
  dropped at the nearest root.
- **A module's root holds its facade and its principal type, nothing else** (`root.zig`,
  `backend.zig`). The root is for everything, so nothing specific may live there. `debug_draw.zig`
  and `time.zig` were added loose at the engine root; `common.zig` and seven more sat at the Vulkan
  backend's.
  - **Recorded exception: a test root sits at its module's root** — `runtime/tests.zig`,
    `editor/src/tests.zig`. It is the root of a build module of its own (the runtime's is a per-app
    template a test cannot instantiate; the editor's tests need no window), so it is an entry point
    beside the facade, as `main.zig` is, not something specific living there. It names the files
    whose tests it collects and defines nothing.
- **Each level of the tree holds one level of abstraction.** `src/engine/` holds systems only —
  `renderer2d/`, `physics/`, `camera/`, `assets/`, `entities/` (authored entities: their storage and
  file format, below the systems), `scene/` (what a scene holds: the engine's components, named
  together above the systems that own them). A system's directory holds its
  parts and the components it consumes, each component in a file of its own, or a directory when it
  has parts (`renderer2d/sprite/`, `physics/BodyDesc.zig`). Nothing moves up a level because it is
  awkward to place.
- **A directory holds one concern, named for it.** A subsystem of more than one file gets a directory;
  a part's helpers live with the part.
- **Recorded exception: a module that is one small concern keeps its files at its root.** `math`,
  `utils` and `asset`'s identity and indexes are vocabularies — each file one leaf type or helper,
  none a subsystem of the others; `glfw` (a backend and the two parts it owns), `application` (the
  contract) and `asset_tool` (a tool and its parts) are one concern of a few files. A directory per
  file there would say nothing its file name does not. The rule above is for modules of several
  concerns — the engine, the backend, the runtime, the editor — whose root is for everything.
- **Avoid grab-bags.** A file of unrelated helpers is a set of things that each belong somewhere
  specific. A subsystem may keep a shared-definitions file (`common.zig`) when several of its files
  need the same definitions and should not import each other; it holds that subsystem's shared
  vocabulary only, and a definition only one file uses goes back to that file.
- **Functions follow the same rule, one level down.** A function lives in the file of the concern it
  answers: the camera's NDC-to-world map is the camera's, not the background pass's; which formats
  carry stencil is `format.zig`'s, not the render pass's. A function written into the file that first
  needed it is the loose-file mistake again.

**Components**

- **A component belongs to the system that consumes it.** The sprite and the tilemap are the
  renderer's (`renderer2d/sprite/`, `renderer2d/tilemap/`); the body description is physics'.
  `scene/` holds only what every system consumes — `Transform`, `Name`.
- **A component two systems consume is two components**, one per system, each holding what its system
  needs — as an entity has a `Sprite` for the renderer and a `BodyDesc` for physics, both placed by its
  `Transform`. What both need comes from a lower layer (the transform, the asset), never from each
  other, and the component never moves up a level.

**How subsystems meet**

- **Subsystems do not import sideways.** The renderer knows nothing of physics, physics nothing of the
  renderer. When work needs both, one side declares an interface the other fills — physics drawing its
  own debug view through a drawer it declares, which the renderer's line drawing fills.
- **Layering is enforced by the module graph, not by convention.** What needs two modules neither may
  see sits above both (`vulkan_glfw_integration`; an app, above the engine and the contract). A test that crosses modules lives under
  `tests/`; no module's test root imports a module its own code may not.

**Namespaces**

- **A namespace mirrors the tree**: one root entry per directory — its namespace, or the one type it
  exists for — plus the lower modules it forwards. A component sits in its system's namespace, as
  `physics.BodyDesc` does.
- **One spelling per thing.** Two names for one declaration means nothing has to choose, and callers
  split between them.
- **A facade re-exports; it does not define.** Types and functions go in files.

**One answer per question**

- Knowledge is written once, where its concern lives, and everything asks there — one rotation, one
  generational container, one place that knows each format. A second copy is a structural defect,
  not a matter of style: copies drift, and the next person extends whichever one they find first.

**Placement is structure, not naming**

- Moving code to where it belongs is never deferred to a naming pass. A rename — casing, spelling —
  can wait; a misplaced piece cannot, because whatever is added next copies its placement. This was
  learned by getting it wrong: the structure pass added `debug_draw.zig` loose at the engine root and
  filed loose files under "naming, for later".

**Before writing code**

1. Which subsystem does this work? Put it there — file and function alike.
2. Is it a component? It goes under the system that consumes it; if two consume it, it is two
   components.
3. Does it need a module this one cannot see? It sits above both, or behind an interface.
4. Does the answer already exist? Use it; if it is in the wrong place, move it first.
5. Would an app other than the editor call it? If only the editor would, it lives in `editor/` (design
   principles, below).
6. Is its name the only spelling of it?

### Where the rules live

Each module's rationale lives in a `CLAUDE.md` beside the code it constrains — within the Structure
section above, which no module file overrides. Those files load only
when something in their tree enters context, so a change planned from the repo root sees this file
and nothing else — **read the ones your change touches before you edit anything.**

- `src/core/CLAUDE.md` — the backend-agnostic contract: `Gpu.Context`, the `Assets` service, the
  `Frame`/`CommandBuffer` recording API, the window-system and input vocabulary. Read it before
  changing any interface a game, an app or a backend sees.
- `src/application/CLAUDE.md` — the app contract: what an app declares (`Declaration`), what it is
  handed (`Context`), what it may ask (`Request`), how something runs one (`Hosted`), what a program
  says of its windows (`Desc`), and why apps declare their canvases rather than make windows. Read it before changing what an app sees.
- `src/engine/CLAUDE.md` — `Renderer2D` and its private passes in `renderer2d/` (immediate sprite
  submission, the depth sort, capacity growth, view culling, background layers, the blit, the scene
  images it owns and sizes from its output), the cameras and controllers, scenes, entities, physics,
  why there is no game interface any more, and what the engine facade exports. The largest of these; read it before touching any
  render path.
- `src/vulkan/CLAUDE.md` — frame pacing and per-frame resources, the transfer queue and per-resource
  residency, VMA, loader resolution. Read it before changing anything per-frame or any resource
  lifetime.
- `src/glfw/CLAUDE.md` — a pointer only: the window-system backend's rules live in
  `src/core/CLAUDE.md` and `src/vulkan/CLAUDE.md`.
- `src/vulkan_glfw/CLAUDE.md` — where the two backends meet, and why GLFW must be handed the Vulkan
  loader before it starts.
- `src/runtime/CLAUDE.md` — the main loop, `init`'s errdefer discipline, the asset loader and the
  colour-space trap. Read it before changing startup, shutdown or asset loading.
- `src/assets/CLAUDE.md` — the asset vocabulary, the registry/manifest/atlas formats, and the
  pure-`std` invariant on `format/`. Read it before adding or removing a metadata field.
- `src/tools/asset_tool/CLAUDE.md` — the registry tool: reflective flags, the one write path, the
  host-targeted module instances.
- `build/CLAUDE.md` — the build graph, `App` and `install.zig` packaging, the asset build graph, and
  the hazards that are not compile errors.
- `sandbox/CLAUDE.md` — the sample app and its asset tree, including which fixtures are chosen
  rather than arbitrary.
- `editor/CLAUDE.md` — the scene editor app: the per-game contract (the `game` module), the engine
  components it knows by type, saving to the scene source, picking.
- `src/imgui/CLAUDE.md` — `imgui_integration`: ImGui on the engine's interfaces, its renderer and
  texture protocol, the reflected inspector.

`src/math/`, `src/utils/` and `src/config/` have no file of their own: nothing has been decided
about them that needed recording. Don't write one to fill the gap — add a file when a decision is
made, and add a line here with it.

### Root build files

- **`build.zig`** (root) — the package's build-time API. A downstream `build.zig` doing
  `@import("egg_9")` sees this namespace and **nothing else**, so anything a consumer needs must be
  re-exported here: currently `App`, and an `assets` namespace holding exactly three things —
  `Tools`, `registryCommand`, `assetNames`.
  - **`assets` is declared member by member, not forwarded as a file.** `build/assets/assets.zig`
    also holds `createArtifacts`, `createManifest`, `artifact_names` and `manifest_file_name`, which
    are `pub` only because `install.zig` and `internal/modules.zig` import it by relative path and
    Zig has no friend visibility. A consumer never calls those: `App.install` is what produces
    artifacts, and there is deliberately no separate asset step. Re-exporting the file handed all
    seven downstream; naming three keeps the header's claim true, and the compiler enforces it —
    `assets.createArtifacts` is *"struct 'build.assets' has no member named 'createArtifacts'"*.
  - **Each pipeline helper takes the one tool it uses**, not the `Tools` bundle: `registryCommand`,
    `createManifest` and `assetNames` take the `asset_tool` compile step, `createArtifacts` takes
    the shader compiler. Taking the bundle made every signature declare a dependency on both
    binaries, and made the asset graph look as though it needed the registry tool. `Tools` survives
    as what `Tools.get(dep)` hands a consumer and what `AssetInfo` carries. Modules and artifacts travel the other route —
  `dep.module("egg-9")`, `dep.module("asset")`, `dep.artifact("mr_glsl")`.
  - **The `b` you are handed is the caller's.** An exported function that does `b.path("src/…")` or
    `b.dependency("…")` resolves against the *consumer's* tree and `build.zig.zon`. Engine-owned
    packages must be resolved through the engine's own builder instead — which is why `App` carries
    an `engine_builder: *std.Build` (just `b` in-tree, `dep.builder` for a consumer) and
    `installMoltenVkMacOS` resolves MoltenVK against it. This was found the hard way: while the
    sandbox was a separate package, a dist build panicked with *"no dependency named 'moltenvk' in
    sandbox/build.zig.zon"*. This is also
    why `createModules` stays in `internal/`: its `b.path("src/…")` calls make it uncallable
    cross-package by construction.

- **Shader compilation** — `mr_glsl` (a pinned URL dep) is the one GLSL→SPIR-V compiler, used by
  the asset pipeline, the engine's internal shaders and `imgui_integration`'s. It builds glslang and
  SPIRV-Tools from source, so `zig build` needs no Vulkan SDK installed. It has no runtime role,
  but it **is** installed: `std.Build.Dependency.artifact` only searches a dependency's *install*
  steps, so an artifact that is never installed is invisible downstream. That is what makes
  `assets.Tools.get(dep)` possible. The cost is a compiler binary in `zig-out/bin/` even for a dist
  build — outside the `.app` bundle, so it isn't shipped with the app itself.
  - `build/internal/shaders.zig:compileShader` is the **single** place shader flags are decided, and every
    caller goes through it. They used to disagree: engine shaders were built `--target Vulkan-1.3`
    (SPIR-V 1.6) while asset shaders ran a different compiler entirely and silently got its Vulkan
    1.0 default.
  - It has to stay a separate executable. build.zig's own binary is linked before `build()` runs,
    so no restructuring lets a linked-in compiler be called from a build script or from a custom
    `Step`'s `make`.

### Design principles

- **The engine is a library shared by games and the editor; nothing in it is editor-specific.** A
  helper the editor motivated belongs in the engine only if another app would plausibly call it too —
  `math.Grid.cellAt` (the tile under the player), `PanZoom`'s anchor (a map view's zoom),
  `Store.insertCopies` (copies of a group under fresh uuids). Editor behaviour stays in `editor/` even when it looks
  generic: drawing an authored scene without its game, picking rules, carrying an edit across a
  selection, pausing and stepping a hosted game, serving a hosted game edited assets. Engine docs
  describe the general use, never "what an editor does with this". The test is one question: would an
  app other than the editor call it? (It was "would a game call it?", which drew the same line while
  a game and the editor were different kinds of program; both are apps now.)
  - **It was learned by getting it wrong.** One cleanup put `SceneDrawing`, `game.Art`,
    `AssetEdits`, `Scene.canonicalCopy`, `scene.copyChanged`, `scene.componentOfType` and `Hosted`'s
    pause into the engine and core, each with a reason that sounded general; the next moved them out.
  - **The sandbox is a use case of the engine, nothing more.** Nothing is written for it alone: no
    tools of its own, no engine API shaped to its level. A feature it needs scaffolding for is a
    missing engine API (`sandbox/CLAUDE.md`).
- Ownership stays explicit; no hidden global state, no engine-wide scene graph.
  - **The exceptions are named, and each is forced.** Handle minting (`utils.DistinctInt`) keeps one
    counter per handle type: identity, not state anyone reads, and atomic, since handles are minted on
    whatever thread calls an interface. A `logFn` has no context, so a log sink is global (the
    editor's `log.zig`); a signal handler has none either (`runtime/shutdown.zig`); and ImGui's
    context is ImGui's (one `Gui` per process).
- `Runtime` owns the main loop and the canvases the app declares: it makes their windows and surfaces,
  calls the app's `on*` callbacks and knows no game types. Scene and game data belong to whoever uses
  them — the game, or the host running it — never the runtime or engine core. It used to own the loop
  only, with every app making its own window; an app declaring what it needs is what lets another
  host provide the same things its own way (`src/application/CLAUDE.md`).
- **Composition is explicit; there is no layer stack.** A host calls what it hosts (`application.Hosted`)
  and decides when it updates, which events reach it and where it draws — the editor's pause, step
  and input routing are exactly those decisions. A stack of peer layers hands every layer every frame
  and every event in order, so each of them becomes a special case on the stack, and its usual
  "handled" flag stops a key release reaching what is beneath, leaving the key held there
  (`InputState.forwards` lets releases through for that reason). This line used to say the runtime owned
  "layer orchestration", and `onEvent` returned a "handled" `bool` the runtime discarded; neither
  described anything that existed. A stack would earn a place for several independent overlays that
  nothing controls — a console, a profiler — and then as an opt-in engine helper, not in the runtime.
- Subsystems may keep their own subsystem-local data stores instead of a central ECS.
- It's fine to shape an API for future expansion, but unsupported cases must stay explicit (prefer a
  compile-time failure over an API that implies support the implementation doesn't have yet).
- **A test that passes is not a test that works. Check it fails when inverted.** Two in the engine
  could not fail, and both carried comments claiming to pin exactly the thing they could not see:
  - `"draws do not survive the frame that recorded them"` called `reset()` directly, while the
    behaviour it documented was `render`'s `defer self.reset()`. Deleting that `defer` left all 68
    tests green. It drives `render`'s *error* path now, through a `Frame` that refuses to vend a
    command buffer — no device needed, because everything before the first fallible call is
    device-free.
  - `"a sub-rect does not shrink a quad's bounds"` asserted a property `quadBounds` cannot violate:
    its only parameter is a `Transform2D`, so there is no `source` to consult. It was replaced by the
    coverage actually missing — that the bound is *tight* — because the containment test beside it is
    one-sided and a `quadBounds` returning ±1e9 satisfied the whole file. (`quadBounds` is
    `math.Transform2D.bounds` now, and both tests went with it.)

  The shape to watch for: a test whose assertion restates the implementation in different arithmetic,
  or that reaches past the function named in its own comment to the helper underneath. Both pass
  forever and neither is load-bearing. `src/assets/format/AtlasLayout.zig`'s rotation tests were written
  this way deliberately — "checked to fail when inverted, not merely to pass" — and that is the
  standard.
- **"No callers" is not the test for dead code.** This is a game engine: it uses one corner of each
  vocabulary today and says nothing about the rest. `Format.Color`'s 220 variants, `BlendFactor`,
  `CompareOp`, `IndexType.u16`, `Filter.nearest`, `BlendState.additive`, the uniform/storage buffer
  bindings, the integer clear values — the backend implements every one, and `.nearest` is what pixel
  art needs the day someone draws some. A switch arm that works is an arm nobody has needed yet.
  Before deleting, ask the three questions that actually separate the cases:
  - Would a consumer of this interface plausibly reach for it, and does the backend honour it? **Keep.**
    Deleting makes the engine narrower, not cleaner.
  - Is it residue of a shape that was removed, or a second way to say something the interface already
    says? **Delete** — `ShaderConstants.DataType` duplicated `VertexDataType`;
    `RenderPass.DepthStencilUsage` duplicated `Format`'s own tag set; `TransferContext.uploadBuffer`
    was a second write path that skipped the validation the live one does.
  - Does it have no caller because its *shape* is wrong, or because it is unreachable by accident?
    **Fix.** `Target.attachmentUsage` had no caller and `RenderPass` had a latent stencil bug;
    `Target.sampled` was stored unread and `writeOffscreenTarget` was missing a check;
    `resizeSurface` had no caller because nobody had run Wayland.
  Two further traps, both hit during the sweep that produced these rules: `Gpu.Write` looked dead
  and backs the write store, which is generic over buffers and textures, so the kind-neutral name is
  the right one; and a symmetric pair of conversions is worth keeping whole even when one half is
  unused — the typed `toVulkanColor(.b8g8r8a8_srgb)` exists because the generic cannot infer an enum
  literal.
- Naming: `Gpu` for the backend-neutral device interface (`Gpu.Context`, `ctx.gpu()`, `Config.gpu`),
  `Frame`/`CommandBuffer` for frame-scoped recording (the old `Renderer` is retired), concrete backend
  names only where a concept is genuinely backend-specific, `*_integration` for modules bridging two
  concrete implementations. `root.zig` is reserved for the root of an actual build module, not just a
  directory's re-export file.
  - **`Gpu`, not `Graphics`, because the interface is the device, not its rendering.** It was
    `Graphics`, and by the time of the rename only `Surface`, `OffscreenTarget` and the graphics
    pipeline description were about drawing at all — buffers, textures, samplers, shader data,
    uploads, limits and readback are device-wide, and compute is planned to go through the same
    context, because it shares those resources. Vulkan, Metal and WebGPU all draw the line the same
    way: one device, several kinds of work.
  - **"Graphics" now means one thing: the graphics *kind* of pipeline or queue**, as opposed to
    compute or transfer — `createGraphicsPipeline`, `Pipeline.GraphicsDesc`, `graphics_queue`,
    `Queues.graphics()`, `EGG9_TRANSFER_QUEUE=graphics`. Those were deliberately left alone by the
    rename: once compute exists they are what tells a `GraphicsDesc` from a `ComputeDesc`, so a
    blanket rename would have erased the one distinction the word still carries.
- **`on*` is the callback convention, not a synonym for "render-ish".** It is reserved for the
  methods a host invokes on an app (`application.Hosted`) — `onInit`/`onUpdate`/`onEvent`/`onRender`
  — where the prefix is the signal that something *else* drives the call. A method the app calls
  itself is named for what it does: `Renderer2D.render`, and its passes' `render`s. Two of those were
  `onRender` and neither was ever a callback, which made `onRender` mean two different things
  depending on the receiver.
- **Don't spend a word twice.** `submit`/`Submission` means *queue* submission in this engine
  (`Queue.submit`, `SubmissionTicket`, `SubmissionState`), so the sprite pass's per-frame quad
  records are `Draw`/`draws` and the verb is `draw` — which is also the established immediate-mode
  verb (LÖVE, Raylib, Dear ImGui all defer rather than drawing at the call). The same rule retired
  `Appearance` for the grouped per-quad payload: it holds `transform`, and "appearance" claims the
  thing is only about looks. `QuadData` is duller and true.
- File and struct casing: **PascalCase** for types and for files whose struct has fields/members
  (`App.zig`, `Manager.zig`); **snake_case** for files and structs that act as namespaces
  (`modules.zig`, `install.zig`, `assets.zig`, `shaders.zig`). A quick check: if the file has
  top-level fields, it is a type.
- **Functions are named as verbs**: what they do — `findTagConflicts`, `loadAsset`,
  `resolveInstances`, `countMipLevels`. A noun-named function reads as a type or an enum tag even in
  camelCase: `tagConflict(tags)` beside a `TagConflict` type left it unclear which was the function and
  what it returned. A plural verb returns every match; a singular one, one. The exceptions, each
  forced:
  - **`on*` callbacks**, whose prefix says something else drives the call (below);
  - **functions returning a type**, which are PascalCase like the type (`Store(…)`, `Context(…)`);
  - **plain accessors** reading what a value holds, where the receiver makes them read as a property —
    `ctx.gpu()`, `assets.texture(handle)`, `ctx.canvas(.main)`. A function that computes or searches is
    never an accessor, receiver or not;
  - **a `bool` result is named as a question** — `isSrgb`, `hasCanvases`, `contains`.
- **Types are named as nouns**: what one value of the type is — `Canvas`, `Declaration`,
  `TagConflict`, `Request`. The two rules keep a function and its result apart:
  `findTagConflicts` returns `[]TagConflict`, and neither could be mistaken for the other.
  - **A type holding many of a thing is named for them**: the plural (`Prefabs`, a cache of prefabs)
    or a collection noun (`Store`, `SlotMap`). Never a verb (`Resolve`), and never a word for a role
    with no content (`Helper`, `Util`, `Data` or `Info` alone — `QuadData` says whose).
  - **An enum is named for the choice it makes, and its tags read as values** where they are written:
    `on_close: OnClose = .ask`, `filter: Filter = .nearest`, `return .quit`.
  - **An error names what is wrong, as a state**: `error.EmptyTag`, `error.NestedPrefab`,
    `error.UploadOutOfBounds` — not the step that noticed it (`error.CheckFailed`).
  - **A function returning a type is named for the type it makes**, PascalCase like it:
    `Store(Components)`, `Context(declaration)`, `CanvasName(declaration)`.
- Avoid scene-graph complexity in the core for now.
- `Runtime.fixed_time_step` must be built with `fromNanoseconds`, not `fromSeconds(1 / 60)`: both
  operands there are comptime integers, so that expression is `0`. It was, for a while — `onUpdate`
  saw a zero delta and the loop never limited its rate.

Architecture decisions worth preserving across refactors are recorded in the `CLAUDE.md` **beside
the thing they constrain** — the rationale bullets in each module's own file are that record, and
`### Where the rules live` above says which file is which. Read them before changing
renderer/GPU boundaries, resource ownership, or the app loop/threading model, and add to them
when a decision is made rather than leaving the reasoning in a commit message. A decision about one
module goes in that module's file, not here: this file holds only what is true repo-wide, plus the
root `build.zig`'s own rules, because there is nowhere lower to put those. A new module file means a
new line in the index above.

The pattern those bullets follow, and the reason they are worth the words: state what the code does,
then what the obvious alternative was and why it loses. A rule without its rationale gets
"simplified" away by the next person who cannot see what it was protecting against — which is how
`BatchRenderer`'s caller-owned depth target survived as long as it did.

## Next priorities

Done, kept for the rationale: asset tooling split into registry/manifest, with the pure-std
`src/assets/format/` shared by the build graph and everything uuid-shaped behind the `asset_tool`
executable; the registry authored *through* that tool (`zig build asset-reg -- add …`) rather than
declared in `build.zig`, with one path anchor and reflective flags; `Uuid(tag)` moved to `utils` for
serialized entities; a `.default` build that installs `manifest.json` alone and leaves its artifacts
in the cache; the runtime asset loader
(`src/runtime/AssetManager/`, reached via `ctx.assets()`); and the explicit GPU API —
`Frame`/`CommandBuffer` replacing `Renderer`, offscreen and depth targets, VMA,
a transfer queue with per-resource residency, `SceneTarget`/`FullscreenPass` ownership, and
per-frame dynamic buffers. Also done: depth sorting in `BatchRenderer` (always, stable, farthest
first, no knob) and the immediate-mode submission API that replaced its retained quad store, with
narrow-phase view culling — see `src/engine/CLAUDE.md` for all three rationales. Also
done: `BatchRenderer` capacity, now `Desc.max_quads` with amortised doubling instead of a hard
`error.TooManyQuads`.

Also done: `engine.scene` — a game's **authored** entity type in a uuid-keyed `scene.Scene`, saved and
loaded as JSON by reflection — and `engine.EntityStore` (now `SlotMap(.entity, …)`), an optional
generational container for **live** entities that knows nothing about scenes. Building the live world
from a scene is game logic; see `src/engine/CLAUDE.md`'s `scene/` and live-entities sections. Strings
and short lists in authored data are `BoundedString`/`BoundedArray`; raw slices, pointers and live
entity handles stay compile errors
by design. Scenes are an asset kind (`asset-reg -- add --scene=…`, `Assets.loadScene`/`sceneBytes`),
and the sandbox builds its live world from one (`sandbox/assets/scenes/level.json`). Prefabs are done
(below); next for scenes: prefabs of several entities, nested prefabs and per-field overrides, each
when a game needs it.

Also done: **authored entities are components** — a uuid plus at most one component of each type
(`entities.Store(Components)` now, format version 2), the engine's `Transform`, `Name`, `Sprite`,
`physics.BodyDesc` and `Tilemap` — at first beside a game's own, since closed to the engine's (below). It
is not a runtime ECS: the sandbox still builds a fat live struct from it. The editor knows the
engine's components by type and edits each under its own header, and tints became `math.Color` so a
colour is known by type too. A ground of many tiles is one entity with a `Tilemap` component, its
cells in a new `tilemap` asset kind (validated by the build), drawn as quads and collided as merged
rectangles — the sandbox's ground went from 69 entities and 23 bodies to one entity and 2 bodies.
See `src/engine/CLAUDE.md`'s `scene/` and `tilemap/` sections and `src/assets/CLAUDE.md`. The editor
round on top of components is done too; see the editor paragraph below.

Also done: **the game split from the program that hosts it** (`engine.game`; design and rejected
options in `docs/design/game-shell.md`). A game is a type: logic over a live world it
builds from a scene it is lent, handed `Services` (allocator, io, device, assets — no window system),
an `Input` and an output, and asking its host for what it cannot do (`Request.quit`). Its default
host is the `shell` module's `Shell`, the whole sandbox program now; the editor is a second host and plays
the scene being edited, unsaved edits included, with pause, step and stop. What it took: asset loads
are counted, so a game and the editor can hold one atlas (`src/core/CLAUDE.md`); the input fold moved
into `core` so a host can feed its own (`InputState`), and `Input.setCursorMode` went;
`Scene.constQuery`; a rule for routing events to what sits beneath a UI (`InputState.forwards`). The sandbox's split was checked
byte-identical by a 120-frame body probe. See `src/engine/CLAUDE.md` (`game/`) and `editor/CLAUDE.md`.

Also done: the sandbox reduced to engine calls plus game logic — `WindowView`, `AtlasSet`,
`SpriteRef`, `Scene.loadAsset`, `camera.PanZoom` and `time.seconds` replaced its plumbing (see
`src/engine/CLAUDE.md`'s helpers section). The sandbox is the engine's feature test bed: a feature
that needs scaffolding there is a missing engine API.

Also done: vertex pulling. The sprite pass binds no vertex or index buffer; it writes one 64-byte
record per quad into a per-frame storage buffer and the vertex shader reads it through the buffer's
GPU address (`CommandBuffer.gpuAddress`), pushed as a constant. That is the engine's answer to
per-frame data in shaders generally — an address, never a frame-scoped descriptor. See
`src/engine/CLAUDE.md` (`renderer2d/SpritePass.zig`) and `src/vulkan/CLAUDE.md` (dynamic buffers).

Also done: the scene editor (`editor/`) on Dear ImGui (`src/imgui/`, `imgui_integration`) — ImGui
driven by the engine's own event stream and drawn on `Gpu.Context` with vertex pulling, no stock
backends; a reflected inspector; picking; save to the scene source, verified byte-stable. Along the
way the window system gained framebuffer/window size, content scale, cursor shapes and the
clipboard (and the Retina half-resolution scene target was fixed), `CommandBuffer` gained
`setScissor`, the camera `screenToWorld`/`worldToScreen`, and each app's default-build manifest its
own directory.

Also done: **the editor round.**
- **The window:** the scene lives in a dockable viewport window, and play runs inside it. The default
  layout has three columns, the panels tabbed under the viewport, and is remembered in the user's
  settings directory. The theme is dark gray with red for whatever is active, and the font is Inter.
  There is a Log panel, and nothing unsaved is lost without asking.
- **Editing:**
  - Undo and redo work by diffing the scene, with tile strokes reported to the history instead.
  - Selection takes several entities; there are a clipboard of scene fragments and shortcuts.
  - The inspector has typed panels for the engine's components and pickers for assets, and edits the
    whole selection leaf by leaf.
  - ImGuizmo's handles move, turn and scale, with a grid and snapping onto it.
  - An Assets panel drags sprites and tilemaps into the scene.
  - A tile brush paints maps read from their sources, and the painted cells play without a rebuild.
- **The engine features it took:**
  - `Transform.scale`, applied everywhere.
  - One-way and inset tiles.
  - `Gui.imageRef` for offscreen targets, and `Gui.Desc`'s clear colour, style hook, font and image
    filter.
  - `RuntimeContext.userConfigDir` (over `utils.paths.userConfigDir`), and an app's `std_options`
    forwarded.
  - ImGuizmo behind a C shim.
  - `inspector.Inspector(Overrides)`.
  - `Scene.insertCopies` and `scene.eql`. (`copyChanged`, `canonicalCopy`, `componentOfType`,
    `SceneDrawing`, `game.Art` and `AssetEdits` came in this round too, and later left the engine by
    the shared-library rule below.)

The sandbox's platforms and foreground grass became two tilemap entities. See `editor/CLAUDE.md` for
each piece and how it was checked. **Next for the editor:**
- one editor binary for any project's scenes, which the closed scene format allows (playing them still
  needs the game, so play stays per-game);
- authoring prefabs: saving a selection as one, which needs the editor to register it, and editing one
  in place with its instances following;
- mixed values shown in a multi-selection;
- a brush that grows a map;
- detaching the view to the editor's camera during play.

Also done: `Renderer2D` — the 2D chain owned in one place (since made private; see the rendering
cleanup below) — and tiled parallax background layers behind the sprites. The sprite pass gained `filter`
(`.nearest` for pixel art) and an optional clear. The sandbox is now a small platformer level on
generated pixel art (by `zig build sandbox-art`, since removed: the sandbox is a use case, and has no
tools of its own). Along the way `destroyPipeline`, `destroySampler` and
`destroyShaderDataSetPool` were found destroying resources an in-flight frame still used, and now
wait. See `src/engine/CLAUDE.md`'s `Renderer2D` and `BackgroundPass` sections.

Also done: `engine.physics` — circle and box colliders authored on scene entities, a
sort-and-sweep broad phase, SAT narrow phase, deterministic handle-ordered contacts, and now
dynamics: static/kinematic/dynamic bodies, `step` as public phases with a per-contact `enabled`
veto, a sequential-impulse solver with friction and restitution, sensors, one-way bodies, and
`moveAndSlide` for characters. `camera.Follow` joined `PanZoom`. The sandbox plays as a platformer
on it. See `src/engine/CLAUDE.md`'s `physics/` section. **Next for physics:** rotation (contact
points, inertia, warm starting), raycasts and shape casts, interpolating rendered positions
between fixed steps for displays faster than the step rate, and crush reporting once a moving
platform exists. Speculative contacts, sub-stepping (`substeps`, the accuracy knob), internal-face
culling for tiled floors and a randomized invariant suite are done.

Also done: **the runtime↔program contract left `core`** — `Application`, `RuntimeContext`,
`Desc` and `Presentation` are the `application` module, and the default shell is a module of its own
(`shell`) above both it and the engine, so neither names the other. Not into `runtime`, as this list
once proposed: every program would then import the backends to name its context. That also means
`RuntimeContext` cannot hold the runtime's concrete types, so `Assets` stays an interface — see
`src/application/CLAUDE.md`.

Undone, roughly in the order they unblock each other:

1. **Text**, which is an atlas plus glyph metrics plus a layout pass. The atlas half now exists.
2. **Move `on_render` to its own thread.** The upload path is already independent of frames, which
   was the groundwork: a loading thread submits to the transfer queue without touching the render
   thread. What remains is per-thread transfer command pools (pools are externally synchronised, and
   `TransferContext` still has one), turning `upload_lock` from a `tryLock` spin into a real mutex,
   and deciding how the app's update and render work hand off. The *render* side of that is now
   localized: `RenderContext.command_pool` is the one place a per-thread pool has to appear, rather
   than every render system's `init`.
4. **Streaming and eviction.** Nothing decides *when* to load or unload, and `texture()` returning
   `null` is only a startup transient rather than a steady-state signal.
   - **This is where an `onSceneLoad` callback belongs, and not before.** It was proposed while scenes
     became assets and declined: `loadScene` is synchronous, so whoever asks — the game itself, now
     — has the scene on the line after, and a callback fired from inside that call adds a callback without adding
     information. An `on*` callback exists for a moment only the runtime can know — init, a tick, an
     event, a frame — and an *asynchronous* scene request is such a moment: the game requests, keeps
     running frames, and is told when the scene is ready. When that arrives, the runtime can also
     parse it, since it knows the app's type at comptime: the app declares its components and
     `onSceneLoad` receives a parsed `Scene(App.Components)` plus the asset handle. Until then the
     runtime stays the run loop, and building the live world stays game code.

Also done: the rendering cleanup. The device owns **one global bindless table** — every texture and
sampler has a stable index (`Gpu.Context.textureIndex`), sampled offscreen targets a run per frame
slot — at set 0 of every pipeline layout; per-system texture tables, slot maps and
`writeOffscreenTarget` are gone. The 2D renderer lives in `src/engine/renderer2d/`: `Renderer2D` is
public, its passes private, it owns its scene images and sizes them from the output it is handed
each frame (`render(frame, camera, output)`). `WindowView` and `SceneTarget` are gone; apps own their
window and surface. See `src/core/CLAUDE.md` (the global tables and why the old decision against
them reversed) and `src/engine/CLAUDE.md` (`renderer2d/`).

Also done: **an architectural cleanup**, checking that each concern sits in the module whose
knowledge it is.
- **Config left game code.** `core.Assets` is one type; GPU-only kinds fail with `error.NeedsGpu`. A
  game is a plain type, with its art scale declared on it (`game.Art` — since gone, the scale and the
  filter to the asset's metadata). GPU capabilities are not
  Vulkan tuning (`GpuConfig.rendering`/`presentation`).
- **Ownership:**
  - `Presentation` owns surfaces, and the runtime keeps them their window's size.
  - Changing a loaded asset is an app's capability (`AssetEdits`), not a game's — since removed: a
    loaded asset is immutable, and the editor serves its edits to its game itself.
  - Apps ask for a settings directory (`userConfigDir`), not the environment.
  - Handle minting is atomic, and the remaining globals are named.
- **One drawing of a scene:**
  - one `AssetSet` for every kind;
  - scenes kept in uuid order;
  - `SceneDrawing` for showing an authored scene in the order a game draws it (since moved to the
    editor, and the order is the renderer's key now);
  - `game.Hosted` for a hosted game's input and pause (the pause since moved to the editor).
- **Moves:**
  - value walks to `engine.scene`;
  - the gizmo's matrices to `imgui.gizmo`;
  - sprite thumbnails to `Gui.drawSprite`;
  - one input-routing rule (`InputState.forwards`);
  - the editor split by concern, owning its build `Project`;
  - the app's fixed time step.

Every move kept its tests, and the sandbox's 120-frame body probe stayed byte-identical throughout.
Per-game editor settings and a bundle id were left for later, and came with the placement pass.

Also done: **the structure pass** — boundaries, ownership and rules where conventions were kept by
hand, with no renames. Each piece's rationale is in the `CLAUDE.md` beside it.
- **The program around a game.** The runtime↔app contract is the `application` module and the
  default shell the `shell` module (above). Apps and games initialise in place (`onInit(self: *App,
  …)`, `init(self: *Game, …)`), so either may point into itself. `App.create` takes the install kind.
  `vulkan_glfw_integration` is the one place the two backends meet, and GLFW starts after the Vulkan
  loader, so it uses ours.
- **The editor owns its state, and editor code left the engine.** Parts that own what they hold
  (`Document`, `SceneView`, `PlaySession`, panels); `SceneDrawing`, `componentOfType`,
  `canonicalCopy`, `copyChanged` and `Hosted`'s pause moved to the editor by the shared-library rule
  (design principles). Loaded assets are immutable again: `TileEdits` serves the painted maps through
  an `Assets` overlay, and `AssetEdits` went. `Viewport`, drag payloads and the log ring moved to
  shared modules; inspector overrides hand fields back to reflection.
- **How a scene draws.** `AssetSet` is ownership only and sprites resolve in `engine.renderer2d.sprite`. The
  art's scale and filter are its metadata (`pixels_per_unit`, `filter`), per quad. Equal-depth
  stacking is a renderer key (`Quad.sort_order`, tiles the backdrop), so the editor stacks as Play
  does with nothing to imitate — checked over all 221 equal-depth pairs in the level. `game.Art` went,
  and the editor opens framed on the scene.
- **Shared vocabulary.** One generational container (`utils.SlotMap`) for live entities, physics
  bodies and staged writes; live handles refuse to be saved by their own `live_only` declaration,
  and the serializer's rules are one tested walk. One rotation (`math.rotate`, `Transform2D.apply`).
  Key names live with input; `Input` is a view of `InputState`, with key sets.
- **Robustness and the sandbox.** Debug drawing through the renderer as solid quads — placed wrong
  at first, as `engine.debug_draw` loose at the engine root; the placement pass made it the renderer's
  `Lines` and physics' `World.debugDraw`. Atomic saves. The sandbox has no tools of its own; the pipeline's fixtures and their test
  live in `tests/assets/`.
- **Reversals, each recorded where it applies:** the editor as namespaces over one struct; "an app's
  state is moved after `onInit`"; assets edited in place (`AssetEdits`); "no second user yet" for the
  editor's generic parts; one filter per renderer; "tiles first" as a submission convention;
  `Input`'s vtable "kept for replays"; "these cannot be unit tests" for the serializer's rules.
- **Checked** by the sandbox's 120-frame body probe, byte-identical after every commit; its
  first-frame quads, identical but for the new fields (every quad `nearest`, tiles at order −1);
  editor probes for play, the gizmo, the brush, undo and save; and each new test inverted once.

Also done: **the placement pass** — the code brought in line with the Structure section above,
after an audit of every module against it. Each move's rationale is in the `CLAUDE.md` beside it.
- **Engine:** components under the system that consumes them — `renderer2d/sprite/`,
  `renderer2d/tilemap/`, `physics/tilemap/`, `physics/BodyDesc.zig` — and the tilemap split into the
  renderer's `Tilemap` and physics' `TilemapCollider`, its cell size the map file's and its grid
  `math.Grid`. Lines the renderer's (`Renderer2D.Lines`) and the physics view physics' own
  (`World.debugDraw` through a drawer it declares). The camera's NDC map on the camera. The root
  namespace one entry per system plus the forwarded `math`, `utils` and `asset`; `time` a utility.
- **Vulkan backend:** its root the backend only — `device/`, `renderer/`, `transfer/`, `Resources/` —
  `common.zig` dissolved, each format question answered once in `format.zig`, and the transfer-queue
  preference handed in by the runtime that reads the environment.
- **Runtime and tests:** its services in `AssetManager/` and `presentation/`; its tests no longer
  importing the engine, the cross-module ones under `tests/assets/`; every test root built in
  `build/internal/modules.zig`. The settings directory the application contract's.
- **Editor:** its parts in `document/`, `scene_view/`, `play/` and `panels/`, three functions in their
  concern's file, and named for its game — no game named in its code.
- **Elsewhere:** `asset_tool`'s generator in `names.zig`; the gizmo in its directory; facades that
  define nothing; tests that borrow no game's identities.
- **Checked** by the 120-frame body probe (bodies identical throughout; the camera's resting point
  moved only when the display did, from a scale-1 monitor to a scale-2 one, and was identical on each),
  the first-frame quads, the editor's brush, undo, play and save probes, `level.json` migrated and
  re-saved byte-identical, and each new test inverted once.

Also done: **the app is the game** — apps declare what they need, and whatever runs them provides it
(`docs/design/app-is-the-game.md`). An app declares its outputs on its own type (`application.Needs`,
one window spec per tag of its `Output` enum) and refers to them by those tags; it never makes a
window. It is handed an `application.Context` any host can fill, returns a `Request` from `onUpdate`,
and is run as an `application.Hosted` — by the runtime, which makes each output a window and surface,
and by the editor, which makes each a viewport of its UI and serves the game the scene being edited
as its own asset. `engine.game`, the `shell` module, `RuntimeContext`, `Presentation` and `reflect`
went; the planned `applet` rename with them, since the hosted piece is just an app. Checked by the
120-frame body probe (byte-identical, camera included), editor probes for play, an unsaved edit
reaching the game and the close guard, a temporary second output (two windows, two panels), and each
new test inverted. **Not built, by the same principle:** windows made on demand (ImGui's
multi-viewport, for the editor) as a declared-dynamic capability only the runtime provides; network
endpoints as declared names a host binds from a deployment config; fullscreen and title changes on
the canvas.

Also done: **canvases and an explicit declaration.** An app's `Output` enum and `needs` became one
`pub const declaration: application.Declaration` with every field written out — its canvases as enum
literals (`.canvases = &.{.main}`, from which the engine makes the enum, so a typo is still a compile
error), whether it takes the GPU, its step (`application.hertz(60)`) and what closing means — and
`Output` became `Canvas`, the name for a place an app draws that has a size and takes input. A
window's title and size moved from the app to its program: `application.Desc(App)` is the platform
plus one window per canvas, and the editor sizes a game's panels itself. Checked by the 120-frame body
probe (byte-identical), the editor probes for play, an unsaved edit reaching the game and the close
guard, a temporary second canvas (two windows, two panels at 640×360), and each new test inverted.
Then the context: `Context(declaration)`, one shape for every app, reading what was declared through
`ctx.gpu()`, `ctx.clipboard()` and `ctx.canvas(.main)`, each a compile error where it was not
declared — not fields that turned `void` (`src/application/CLAUDE.md`).

Also done: **scenes hold only the engine's components** (`engine.scene`, over the storage now named
`engine.entities`;
`docs/design/closed-scene-format.md`). A game declares no `Components`, and a scene says what is there
while the game says what it means — a coin is a transform, a sprite and a body, and what touching it
does is game code. An entity's name is its tag, unique within its scene, and the build generates a
constant per named entity beside the asset names (`asset_names.level_entities.player`), so a game
finds its entities as it finds its assets and renaming one breaks its build. `EntityUuid` and the
scene envelope moved to `asset` for the generator. The sandbox decides its player, coins and saw by
name; the editor lost its per-game component contract, names what it adds (`crate_5`), and refuses to
save two entities named alike. The `Kind` component the first sketch proposed was rejected. Checked
by the 120-frame body probe (byte-identical), the build failing on a duplicate name and on a renamed
entity the game names, editor probes for naming, the save refusal and a byte-stable save, and each
new test inverted.

Also done: **mipmaps** (`src/runtime/CLAUDE.md`, the loader; `src/core/CLAUDE.md` and
`src/vulkan/CLAUDE.md`, the device). A texture is created with `mip_levels` and one write fills every
level; samplers blend between levels (`mipmap_filter`) and no longer clamp to level 0. The loader
makes the levels on the CPU from the pixels it decoded — averaged in linear light, colour weighted by
alpha — unless the art's metadata says `mipmaps: false`, and an atlas page only as deep as its
padding keeps sprites from bleeding (the sandbox's: two levels). **The old plan, "a blit chain on the
transfer queue", could not have worked**: `vkCmdBlitImage` needs a graphics-capable queue, uploads
run on a transfer-only family where a device has one, and the Mac this was planned on has none — so
it would have seemed to work here and failed on a discrete GPU. On the way: staging offsets aligned
as a copy region requires (a latent hazard after an odd-sized buffer write), and the background
shader sampling before its band discards. Checked by golden tests sampling a hand-written marker
level at half size, device tests of a chain and of the alignment (validation-clean, on both queue
choices), unit tests of the filter and the atlas cap, each inverted. Not built: anisotropic
filtering, levels made at build time (their home once textures are compressed), and uploading a
level on its own.

Also done: **prefabs** (`engine.scene`; `src/engine/CLAUDE.md`, `scene/`). A prefab is an asset
holding one entity's components without a place — a scene file of one entity — and an instance is an
entity naming it, with its place and whole-component overrides. `engine.scene.loadAsset` resolves
each instance at load (`scene.resolve`, which completes authored data and spawns nothing), so the
sandbox finds its coins as instances of `asset_names.coin` rather than by name; its coins and crates
are instances, the blue crate an override. The editor draws a resolved view of the authored scene,
places prefabs from the Assets panel, and overrides or reverts a component in the inspector. Before
it, the scene modules were renamed: `engine.scene` is what a game loads, and its generic storage
`engine.entities` (`Store`), after `engine.authoring` read as nothing. Checked by the body probe (byte-identical
throughout), a resolution test against the real manager, editor probes for placing, overriding,
reverting, duplicating and playing instances, and each new test inverted.

**Next: naming and residue.**
- **The engine's wording made neutral** — this is a real-time application engine, games among its
  uses: the headline's "game/graphics engine", and the about 230 uses of "game" meaning whoever builds
  on the engine (`docs/design/applet-rename.md` counted and sorted them; its rename half is moot).
- **Casing:** `sprites.zig`, `tilemaps.zig`, `Platform/`, `AssetManager/`, `Resources/`, and
  PascalCase files that are namespaces (`math/Vector.zig`).
- **Directories that no longer say what they hold:** `core/renderer/` and `vulkan/renderer/`, which
  hold recording.
- **Names that read as something else:**
  - `vulkan/device/core.zig`;
  - the editor's `handles.zig`.
- **Second spellings outside the engine:**
  - `core`'s `Atlas` and `Texture`;
  - `Gpu.SurfaceHandle`;
  - `rendering.IndexType`;
  - `Assets`' handle re-exports;
  - `Config`'s four spellings.
- **Residue and docs drift:**
  - `BatchRenderer` and `FullscreenPass` in comments;
  - history paragraphs in this file that read as current;
  - comments describing a general helper by its one caller, and engine comments that name the sandbox
    as a helper's history (`AssetSet`, `Orthographic`, `format/AtlasLayout.zig`, `dynamics_test.zig`).

Known gaps with no plan yet: audio (no subsystem at all), asset hot-reload — the manager reloading its
own files when they change, which needs no app interface — and
drawing an offscreen
target as a sprite — every sampled target has global indices now, so it is a quad carrying a target
handle resolved on the recorder, waiting for a user. Global table elements are reclaimed when a
texture is destroyed, but nothing decides *when* to destroy — that is eviction, and it belongs with
streaming above.
