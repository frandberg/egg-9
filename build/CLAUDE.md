# build/

Build-graph helpers, not runtime code, and **engine-only**: anything specific to a game belongs in its
project (`examples/platformer/project.zon` for the platformer).

- **`project/project.zig` — a project, and everything built from it.** `project.add(b, .{ .engine,
  .description = @import("project.zon") })` makes the game module and its `asset_names`, the program,
  the app (`run`, `install`, `-Dkind`), the export (`export`, a second app of the same program under
  `-Dexport-kind`, its install step `export-<name>` since `install-<name>` is the game's — `App`'s
  `install_step_name`), the project's editor (`editor/build.zig`) and `asset-reg`. Every example under
  `examples/` is built through it exactly as any project is, by `Engine.fromDependency` on this
  checkout by path. The engine's target and mode are
  read off its modules, which a consumer chose when it asked for the dependency.
- **`game-library`: the game as a dynamic library** (`project.add`), its root generated — `std_options`
  from `application.library`, and `exportGame(@import("game").Game)` — so a game is written the same
  whichever way it is built. Installed to `lib/`. Only the editor loads it; `run`, `install` and
  `export` compile the game into the runtime, as ever.
- **The fingerprint (`internal/modules.zig`'s `makeFingerprint`, `src/tools/fingerprint/`)**: a hash of
  the Zig version, the target, the mode and every file under egg-9's `src/`, as a Zig file the
  `application` module imports — so the editor and every game library carry it, and the editor refuses
  a library whose fingerprint differs from its own (`src/application/CLAUDE.md`). Within one
  fingerprint, Zig's layouts and calling convention are trusted to match across the two binaries.
  **Run on every build** (`has_side_effects`): its inputs are a source tree, which no step can list —
  a directory argument hashes only its path — and hashing a few megabytes costs ~40 ms. Its output is
  the same bytes while nothing changed, so nothing that imports it is rebuilt: a no-change `zig build`
  leaves the platformer and the editor cached. `src/` and not the editor's sources: what the two binaries
  share is the engine's types.
- **A dependency configures the engine and nothing else.** egg-9's `build()` runs for every project
  depending on it; when it is not the root build (`b.dep_prefix` is not empty) it stops after the
  engine's modules and tools. The test and benchmark roots (`TestRoots`, `Modules.tests`) read
  `tests/assets/`, which a fetched package does not carry. The root builds no game at all: the
  examples are projects of their own.
- **A default install has `install-<app>-assets` too** (`install.zig`'s `installDefaultApp`): the
  manifest alone, which `install-<app>` depends on. For an app running while its assets are rebuilt
  (`Declaration.reload_assets`) — the editor's Build runs `install-<game> install-Editor-assets` —
  since reinstalling its executable then would write over a running program for nothing. Packaged
  kinds have none: their assets are inside them, and a packaged install never reloads.
- **The editor's unit tests are the root's** (`editor/build.zig`'s `addTests`), with fixed values for
  the options a project's editor is built with: the tests need them to compile and read none, so
  running them needs no project.
- **`new-project` and `test-project` are the root's** (`build.zig`'s `addProjectSteps`); `test-project`
  also builds each example (`build.zig`'s `examples`). Both hand
  the generator (`Modules.project_init`, host-targeted, not installed) egg-9's root as a *string*
  (`--engine=`): a directory argument would hash the whole tree, `.zig-cache` included, into the
  step's key. `test-project` generates into the cache, then runs `zig build install export` in the
  generated directory as a system command; that step's real inputs are the engine's sources, which it
  cannot list, so it always runs (`has_side_effects`) and the project's own build decides what is
  stale. The generated project fetches into its own `zig-pkg/`, as Zig 0.17 does for every package.

The root `CLAUDE.md` holds the build commands, the root `build.zig`'s own public-API rules, and the
`mr_glsl` shader-compilation rationale. `src/assets/CLAUDE.md` holds the formats this graph shares
by relative path.

- `internal/modules.zig` — builds the module graph and returns `Modules`. It also attaches the
  engine's internal shader imports (`renderer2d/shaders/`: `batch_*`, `fullscreen_*`,
  `background_frag_shader`) to `egg-9`, **because that module does
  not compile without them** — completing it anywhere else means handing out a broken module.
  `Modules` carries only fields with readers — `runtime` is deliberately absent, since `App.create`
  resolves it by name the way a consumer would. Besides the modules an app links (`engine`,
  `application`, `asset`, `utils`, `core`, `imgui`), it holds the `shader_compiler`, `asset_registry` and `asset_baker` the asset
  pipeline drives, the `project_init` generator, `registry` — the registry's operations built for the app's target, which the editor
  writes through — and every test and benchmark root — they need `createModules`' private imports
  (`registry_ops`, `math`, `runtime_tests`, `asset_pipeline_tests`, `asset_set_tests`, `bench_physics`,
  `gpu_tests`). **Roots are built here; `build.zig` only wires steps to them.** The pipeline's
  fixture module and the benchmark's root were built inline in `build.zig`'s `addTests` beside the
  step wiring, while every other root was built here.
- `app/App.zig` — an app *and how it is installed*. Installation isn't a separate concern: every
  input packaging needs (exe, name, asset tree, bundle config) is already a property of the app,
  so `app.install()` is a method rather than a second namespace re-describing the same thing.
  **The installation kind is decided at `App.create`**, not at `install`: the executable is compiled
  for it — `create` attaches the `install_options` module the runtime reads (where the assets sit,
  whether Vulkan comes from a bundle) — so an exe built by any step compiles. Supplied by `install`
  instead, an exe built without its install step failed from inside the engine, with nothing in the
  type system saying the two were coupled; that was a recorded hazard here, and checked gone by
  building the platformer's exe from a step that depends on nothing else.
  Holding `name` as a field is what stops the executable name, `app_name` and `bundle_name`
  drifting apart. Re-exports the install vocabulary so callers need only this file.
- `assets/assets.zig` — the asset build graph; `internal/shaders.zig`
  — `compileShader`. `internal/` holds what a downstream consumer would never call directly
  (`createModules` isn't even cross-package callable: its `b.path("src/…")` would resolve against
  the *consumer's* tree).
- `app/install.zig` — the packaging implementation (plain install, portable, macOS `.app` bundle
  with Info.plist generation and Vulkan SDK/MoltenVK bundling). Imports only `std` and
  `assets.zig`; it must **not** import `App.zig`, or the two become an import cycle.
- **Every install kind installs `manifest.json`; only the packaged kinds install the artifacts.**
  A `.default` build leaves them in the build cache and names them by absolute path inside the
  manifest, so `zig-out` holds the executable and that one file — nothing else. Copying the whole
  asset tree into `zig-out` bought a dev build nothing, since `createArtifacts` already produces a
  content-addressed `WriteFile` directory that is perfectly good to read from.
  - The manifest still goes in for *every* kind, because otherwise the ordinary
    `zig build run` workflow has nothing to load. This is the *only* place assets get built;
    `examples/platformer/build.zig` does not install an asset directory of its own, and shouldn't. Each *app*
    does get its own `createArtifacts` call through `App.install` — the editor shares the platformer's
    registry, so two identical graphs are configured — and that is harmless: a `WriteFile`
    directory's path is its content digest, so both resolve to the same cached directory and the
    copies run once. The cost is configure-time reading, below.
  - **The split into `installAssetManifest` and `installAssetTree` is what makes the sentence
    above checkable from the call sites.** It was one `installAssets(…, kind)` called identically
    from all three, with the `if (!packaged) return;` buried inside — so the only way to learn
    that a dev build copies nothing was to open a function named for the broader job.
  - **Asset *sources* are not installed, for any kind**, and there is no `artifacts/` level
    either — that level existed only to separate built artifacts from the installed `src/` tree,
    so it went when `src/` did. Sources were groundwork for hot-reload, which does not exist;
    nothing at runtime ever read them, and carrying them cost an `AssetInfo` field, a
    `strip_sources` parameter, an `assets.sourceTree` helper and the `kind` argument to
    `installPortableAppWindowsLinux`. Putting them back is one `addInstallDirectory` when something
    wants them.
  - **The absolute paths are in the manifest, not in the binary.** `assetsSubpath` is still the
    single definition of where artifacts sit relative to the installed executable, handed to the
    runtime as an `install_options` **string** — still never an `addOptionPath`. That was the
    obvious alternative and it loses twice: it bakes a cache path into the *executable*, and it
    makes every asset edit relink it. Rewriting a JSON file instead costs nothing, and
    `AssetManager.resolve` already passed absolute paths through untouched, so the runtime needed
    no change at all.
  - What a `.default` build gives up is relocatability: copy `zig-out` elsewhere, or let the cache
    be collected, and it stops finding its assets. That is correct for a dev build and is exactly
    what `.portable` exists to be the opposite of.

- **A `.default` install puts each app's manifest under `Resources/<app>/Assets/`.** Every app in
  one graph shares one `zig-out`, and both the platformer and the editor writing
  `Resources/Assets/manifest.json` meant the last to install won — the other app then looked up its
  uuids in the wrong registry. `assetsDir` is the single definition and `assetsSubpath` derives the
  runtime's relative path from it. Packaged kinds keep `Resources/Assets`: each already installs
  into a root of its own (a `.app` bundle, or a directory named for the app), so there is nothing to
  collide with.

## assets/ — the asset build graph

The build-graph side, and the payoff for the pure-`std` invariant in `src/assets/CLAUDE.md`:
`assets.zig` `@import`s `../../src/assets/format/format.zig` by relative path and uses
`Kind`/`MetaData`/`AssetSpec`/`artifactPath` directly. It holds no copy of the entry shape and no
second artifact-path scheme.

- **It reads `registry.json` as `[]AssetSpec`, with `ignore_unknown_fields`.** `AssetSpec` is
  precisely a `Registry.Entry` minus its `uuid`, so that one option drops the key the build has no
  type for and the build gets a *typed* view of the file while never handling an identity. That is
  what keeps `src/utils/uuid.zig` an ordinary file with no purity constraint on it. The
  alternative — a build-local struct mirroring `Entry` — is the second shape this whole
  arrangement exists to avoid.
- **`manifest.json` and `asset_names.zig` are `Run` outputs of `asset_registry`, not configure-time
  strings.** They have to be, because both need uuids. The side benefit is the caching: each is
  hashed on `registry.json`'s *contents* plus the tool binary, so they regenerate only on a real
  change. Before, both were re-rendered on every configure. `registry.json` is still *read* at
  configure time once per `assetNames` call and once per `createArtifacts` call — three times today,
  with the editor sharing the platformer's registry — and each atlas layout once per `createArtifacts`.
  A few kilobytes of JSON; worth caching per path only if a registry grows large.
- **`createArtifacts` must not put `manifest.json` in the merged directory.** A `.default` build
  names those artifacts by that directory's absolute path, and a `WriteFile` directory's path *is*
  a digest of its contents — a manifest living inside it would change the hash it is trying to
  name. `createManifest` is a separate step, installed as a single file.
- **`addDirectoryArg`/`addPrefixedDirectoryArg` hash the resolved path *string*, never the
  directory's contents** (`Run.zig` `.decorated_directory` does `man.hash.addBytes(resolved_arg)`
  with no `addFilePath`). Passing `createArtifacts`' directory as `--artifact-root` is safe only
  because a `WriteFile` directory's path already is its content digest. Pointing a `Run` at a
  *source* tree the same way compiles, looks right, and silently never re-runs.
- The tool resolves a relative `--artifact-root` against its own working directory, because the
  build system renders a `Run` path argument relative to the child's cwd whenever the cache root
  is relative — which it is by default (`.zig-cache`). Without that the manifest ships paths like
  `./.zig-cache/o/…`, which the runtime would join onto the installed asset directory.
- `Tools.get(dep)` is the consumer-facing accessor: given an egg-9 `*Dependency` it returns the
  build tools the asset pipeline needs, so a downstream build.zig never has to know which
  artifacts exist or what they're named.
- `assetNames` renders a Zig file of kind-typed handle constants
  (`pub const test_texture: asset.TextureHandle = .fromInt(0x…);`) and returns it as a
  `LazyPath`; the platformer makes it **one** `asset_names` module, imported by its game
  (`examples/platformer/build.zig`), so renaming or deleting an asset breaks the build instead of failing at run
  time. One module, never an `addAnonymousImport` on each importer: two anonymous imports of one
  generated file are two modules with one root file, a compile error in any compilation that reaches
  both — as the game's and its program's did while both imported it, in the editor's compilation,
  which reaches the game. Kind-typed rather
  than the `Handle` union, so names pass straight into `Assets.texture`/`shaderCode` and using a
  shader name where a texture is wanted is a compile error. Lives here, **not** in `src/assets/`:
  nothing at runtime consumes it, unlike the registry and manifest formats. The generated file
  does `@import("asset")`, so the caller must supply that import — it is not inherited.
  - **Each scene's tagged entities are in it too** (`pub const level_entities = struct { pub const
    player: asset.EntityUuid = … }`), so an app finds its entities as it finds its assets. Each
    registered scene's source is a **file argument** of the `Run`, as each atlas layout is, so editing
    a scene — retagging an entity — regenerates the constants; a tag two entities share, or an empty
    one, fails the step, naming the entities. The tool reads only the envelope and the tags
    (`asset.scene.readEntityTags`).
- `addArtifacts` uses **plain build primitives, one per entry**: a shader is an
  `addRunArtifact` of the compiler, a font one of the baker (`asset_baker font`, both its outputs
  copied to their artifact paths), a texture an `addCopyFile` of the source. Both are cached
  per-artifact by the build system itself, so editing one shader recompiles that shader and
  nothing else. Resist wrapping these in a shared "create one artifact" routine — `Step.make`
  does no caching of its own (it just calls `makeFn`), so a custom step would mean hand-rolling
  a `Cache.Manifest` to get back what `Run` and `WriteFile` already do. `registry.json` is never
  an input to any artifact step, so editing one entry can't invalidate another's cache.
- **`registryCommand` is the one step with side effects, and the one with nothing to cache.**
  `zig build asset-reg -- …` is a `Run` of the tool with `has_side_effects = true`: it writes a
  committed source file, so it must execute every time, and the flag is also what makes stdio
  `.inherit` so `list` and `add`'s echo reach the terminal. That is the opposite call from the
  `manifest` and `names` runs beside it, which are pure functions of `registry.json` and are
  cached — the difference being that an imperative command's output *is* its side effect.
  - **The `--` is forced, not a style choice.** Only arguments after `--` are passed through
    (`Run.addPassthruArgs`, which replaced reading `b.args` in Zig 0.17); anything else on the line
    is read as a step name or rejected as an unknown build option. So `zig build asset-reg add --texture=…` fails
    twice over, and no amount of step naming fixes it. Same shape as `zig build run -- args`.
  - The user's arguments go first so the subcommand stays the first one the tool sees;
    `--registry=` is appended after, which is safe because clap does not care about flag order.
  - The step depends only on the tool compiling, so it does not drag in the app build.

## Shader includes (`internal/shaders.zig`)

- **`compileShader` takes its include directories as an argument**, never `b.path(...)`: the asset
  pipeline calls it with a *consumer's* builder, where `b.path("src/…")` would name the consumer's
  tree. Engine and ImGui shaders pass `src/core/gpu`, where `bindless.glsl` (the global tables'
  declaration) lives beside the interface it describes; registry shaders pass none yet.
- **With includes, it asks `mr_glsl` for a dependency file** (`--write-deps` +
  `addDepFileOutputArg`). A directory argument hashes its path, not its contents (see the hazard
  above), so without it an edit to `bindless.glsl` would recompile nothing.

## Dear ImGui (`createImgui` in `internal/modules.zig`)

- **ImGui comes from `dear_imgui_zig`** (Games-by-Mason), one pinned dependency that compiles Dear
  ImGui from source and generates Zig bindings from dear_bindings' metadata at build time. It
  replaced cimgui plus translate-c, which needed two dependencies pinned in lockstep (cimgui's tag
  names the imgui it was generated from), a `WriteFile` staging imgui's sources in the layout
  `cimgui.cpp` expected, and an `opaque_pointer_fixup` tool rewriting `[*c]` pointers to the internal
  structs translate-c demoted to opaque. The package does all of that, and its output is real Zig:
  typed enums, packed-struct flags, methods on the structs.
- The package routes ImGui's asserts to `std.debug.assert` and its log to `std.log.scoped(.imgui)`;
  `[imgui-error]` messages log at `.err`, so a test that provokes one fails, which is the point.
- Engine-owned, so it resolves against the engine's builder and a consumer reaches it as
  `dep.module("imgui_integration")`.
- **ImGuizmo** (`createImGuizmo`, MIT) is a plain source package pinned by commit — it has no
  `build.zig` — compiled into a static library with the C shim `src/imgui/gizmo/shim.cpp` and linked
  into `imgui_integration`. **It is built against dear_imgui_zig's ImGui with that package's exact
  flags** (`@import("dear_imgui_zig").flags`, the one definition): ImGuizmo includes `imgui_internal.h`
  and reads ImGui's structs directly, and a mismatch in `IMGUI_USER_CONFIG`,
  `IMGUI_DISABLE_OBSOLETE_FUNCTIONS` or `IMGUI_USE_WCHAR32` would change their layouts with no error.
  Linking the `dear_imgui` artifact supplies the headers. Like ImGui itself, it builds `ReleaseSafe` in
  a debug build. The pinned commit compiles against 1.92.5-docking unmodified; a future ImGui bump is
  where a fork would become necessary.

## Zig 0.17's build system

- **Configure is cached, so configure-time file reads are declared.** The configure phase's output
  is serialized and reused while its inputs are unchanged. `readRegistry` and `readAtlasLayout`
  read source files during `build()`, so each calls `b.dependOnFileContents` on what it reads —
  without it, `zig build asset-reg -- add …` would edit `registry.json` and the next build would
  keep the stale artifact graph. An input the cache cannot track (an environment variable) calls
  `b.graph.poisonCache()` instead, which is what the portable macOS install does for `VULKAN_SDK`.
- **There is no custom step kind.** Steps are a fixed set of tags serialized for the make phase.
  `App.install`'s grouping step is therefore a named top-level step, `zig build install-<App>`
  (`install-Platformer`, `install-Editor`) — a usable command in its own right.
- **Arguments after `--` reach a `Run` through `addPassthruArgs`.** `b.args` is gone.

## Known build-system hazards

Ways this build graph breaks under a plausible future edit, recorded because none of them is a
compile error: each is an invariant a copied line silently violates.

- **The runtime module is a template, and `App.create` clones it — the clone must stay faithful.**
  It used to `addImport("app", …)` onto the shared module, so a second app in one graph rebound
  `"app"` for both; measured before the fix, the *first* app's binding pointed at the *second* app's
  module. The clone copies `root_source_file`, `target`, `optimize` and the import table, which is
  everything the template sets today. `Module.CreateOptions` has eighteen more fields — `link_libc`,
  `single_threaded`, `strip`, `sanitize_thread`, … — so adding one to the template without adding it
  to the clone means the app silently builds with the default. This is the remaining hazard, smaller
  than the one it replaced: a wrong-codegen risk on a future edit rather than a silent clobber today.
  - Cloning rather than rebuilding by name is forced: eight of the nine imports are `addModule`'d in
    the engine and live in `engine_builder.modules`, but `zigimg` belongs to the zigimg
    *dependency's* builder and is not registered there. Copying `import_table` is the only route
    that gets all of them, and it needs nothing a consumer lacks.
- **The app's target and optimize mode come off `exe.root_module`, not from fields beside it.**
  `App` carried a `target` and `AssetInfo` an `optimize`, each a second copy of what the executable
  was actually built for — so shaders could be compiled `--debug` against a `ReleaseFast` binary,
  and a macOS bundle could have been wrapped around a Linux executable. Both are now read through
  the exe, which also makes `install.zig`'s configure-time platform check and
  `vulkan/device/Loader.zig`'s compile-time `builtin.os.tag` the same value by construction.
- **Build tools must be host-targeted.** `mr_glsl`, `asset_registry` and `asset_baker` (with their
  `clap`, and the baker's `zigimg` and stb_truetype — shared host instances, `createHostModules`) and
  vulkan-zig's generator are
  built with `b.graph.host`, not the app's `target`. They *run* during the build, so targeting the app's
  platform makes every cross-compile fail with "unable to execute binaries from the target" before
  any of your own code is compiled. This is easy to reintroduce by copying the surrounding
  `.target = target` lines.
