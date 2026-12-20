# build/

Build-graph helpers, not runtime code, and **engine-only**: anything specific to a game belongs in its
project (the examples' `project.zon`, in their own repository).

- **`project/project.zig` — a project, and everything built from it.** `project.add(b, .{ .engine,
  .description = @import("project.zon") })` makes the game module and its `asset_names`, the program,
  the app (`run`, `install`, `-Dkind`), the export (`export`, a second app of the same program,
  installed `portable`, its install step `export-<name>` since `install-<name>` is the game's — `App`'s
  `install_step_name`), `editor` — egg-9's one editor (`editor/build.zig`), built in the project and run
  on it — and `asset-reg`. The examples are built through it exactly as any project is, by
  `Engine.fromDependency`. The engine's target and mode are read off its modules, which a consumer chose when
  it asked for the dependency.
- **`game-library`: the game as a dynamic library** (`project.add`), its root generated — `std_options`
  from `application.library`, and `exportGame(@import("game").Game)` — so a game is written the same
  whichever way it is built. It describes the game's own components for the editor
  (`engine.scene.GameComponents.describe(Game.GameComponents)`), so it imports `egg-9` too; a game
  with no `GameComponents` declaration — one written before it, the examples' today — is described as
  declaring none, read by `@hasDecl`, so it builds unchanged. A new project declares one
  (`src/tools/project_init/`). Installed to `lib/`. Only the editor loads it; `run`, `install` and
  `export` compile the game into the runtime.
- **The fingerprint (`internal/fingerprint.zig`'s `makeFingerprint`, `src/tools/fingerprint/`)**: a hash of
  the Zig version, the target, the mode and every file under egg-9's `src/`, as a Zig file — so the
  editor and every game library carry it, and the editor refuses a library whose fingerprint differs
  from its own (`src/application/CLAUDE.md`). Within one fingerprint, Zig's layouts and calling
  convention are trusted to match across the two binaries.
  - **Each binary's build makes its own**, for what it builds: `project.add` for the game library,
    whose generated root hands it to `exportGame`, and `editor/build.zig` for the editor, which
    compares with it. Not an import of `application`'s: that would make every build of the engine run
    the tool, a project's included, when only the two binaries that compare it need one.
  **Run on every build** (`has_side_effects`): its input is a source tree, which no step can list —
  a directory argument hashes only its path — and hashing its ten megabytes takes about 10 ms, the
  tool built in the tools' mode whatever the app's (ten times that in a debug build). Its output
  is the same bytes while nothing changed, so nothing that imports it is rebuilt: a no-change `zig build`
  leaves the game and the editor cached. `src/` and not the editor's sources: what the two binaries
  share is the engine's types.
- **A dependency configures the engine and nothing else.** egg-9's `build()` runs for every project
  depending on it; when it is not the root build (`b.dep_prefix` is not empty) it stops after the
  engine's modules and tools. The test and benchmark roots (`TestRoots`, `Modules.tests`) read
  `tests/assets/`, which a fetched package does not carry, and configuring them would cost every
  consumer's configure. The root builds no game at all: the examples are a project of their own.
- **A default install has `install-<app>-assets` too** (`install.zig`'s `installDefaultApp`): the
  manifest alone, which `install-<app>` depends on: for an app running while its assets are rebuilt
  (`Declaration.reload_assets`), whose executable a whole install would write over for nothing. The
  editor keeps that step and the library built (`install-<game>-assets game-library --watch`): it
  plays the game from its library, not its executable, and reads the manifest the step writes; its
  Run is `install-<game>`. Packaged kinds have none: their assets are inside them, and a packaged install
  never reloads.
- **The editor is built once, at egg-9's root** (`editor/build.zig`'s `add`): `zig build editor` there
  builds it and runs it on the project named after `--`, else the one opened last. A project builds
  no editor: one editor opens every project, and a second built in a project's graph would be a second
  copy of it and of everything it is built from. **Its unit tests are the root's** (`addTests`), with
  fixed values for its options: the tests need them to compile and read none.
- **The editor's own registry is `editor/assets/registry.json`, empty**: the editor serves the assets
  of the project it opens (`Assets.openRoot`), and the runtime needs a manifest to start.
- **`new-project` and `test-project` are the root's** (`build.zig`'s `addProjectSteps`); `test-project`
  also builds the examples (`examples_commit`). Both hand the generator (`Modules.project_init`,
  host-targeted, not installed) egg-9's root as a *string* (`--engine=`): a directory argument would
  hash the whole tree, `.zig-cache` included, into the step's key. `test-project` generates into the
  cache, then runs the installed editor's `egg9 build . install export game-library` in the generated
  directory and in the examples' clone — `egg9` run where the editor's install put it, since it finds the
  tools beside itself, so `test-project` needs the default `-Deditor-kind` and refuses another by
  name; that step's real inputs are the engine's sources, which it cannot list, so it always runs
  (`has_side_effects`) and the project's own build decides what is stale. It also runs plain
  `zig build install` in the generated project and expects the refusal. The generated project fetches
  into its own `zig-pkg/`, as Zig 0.17 does for every package.
  - **The examples are cloned, at `build.zig`'s `examples_commit`**, by `git clone --depth=1
    --revision=` into the step's output, once per commit; their build, like the generated project's,
    keeps its cache in `.zig-cache/test-project-examples/`. Not a dependency in `build.zig.zon`: they
    name egg-9, and Zig 0.17 resolves a lazy dependency it finds in its global cache, so the pair is a
    cycle — the examples' tree then holds two egg-9s, the commit they name and the one this names,
    both replaced by `--fork` with one checkout, and Zig refuses a file in two modules. Not `zig
    fetch`, which only stores a package's tarball. They name egg-9 by URL, so `egg9` builds them
    against this checkout (`--fork`).
  - **The generated project's build keeps one cache, `.zig-cache/test-project/`** (`--cache-dir`), not
    its own `.zig-cache` beside its sources. The project lands in a new directory each time the
    generator changes, and with a cache of its own each one started cold — a minute and a gigabyte or
    two left behind per directory. Kept inside this build's cache, deleting `.zig-cache` deletes it too.
- **The local cache grows by design, and is deleted whole.** Zig keeps each output under a hash of its
  inputs and prunes nothing, so every edit built leaves a copy of each binary it touched: about twenty
  debug test binaries and the editor, each with the object file a macOS debugger reads its debug
  information from — some 250 MB a build. **Deleting `.zig-cache` is always safe**; the next build is
  cold, about a minute for `install`, most of it glslang and SPIRV-Tools. **Never only part of it**: the
  cache keeps no record of which outputs belong to which step, so a directory deleted from `o/` leaves
  a record in `h/` naming an output that is gone. Nor a `clean` step: a build runs from its own cache,
  and Zig 0.17 has no step that deletes a directory.

The root `CLAUDE.md` holds the build commands, the root `build.zig`'s own public-API rules, and the
`mr_glsl` shader-compilation rationale. `src/assets/CLAUDE.md` holds the formats this graph shares
by relative path.

- `internal/modules.zig` — builds the module graph and returns `Modules`. It also attaches the
  engine's own committed shaders (`shaders.embedInternal`) to `egg-9` and `imgui_integration`,
  **because neither module compiles without them** — completing one anywhere else means handing out
  a broken module. `Modules` carries only
  fields with readers — `runtime` is absent, since `App.create` resolves it by name the way a
  consumer would, and so is the published `registry_ops` (the registry's operations for the app's
  target, which the editor writes through), which `editor/build.zig` resolves by name the same way.
  Besides the modules an app links (`engine`, `application`, `asset`, `utils`, `core`, `imgui`), it
  holds the build tools (`Tools`: `shader_compiler`, `shader_converter`, `asset_registry`,
  `asset_baker`, `fingerprint`) built for the host, the `project_init` generator, the host instance of
  the registry's operations, `math` and `mixer`, each only for a test step of its own, and `tests` —
  `TestRoots`, every test and benchmark root, which need `createModules`' private imports: `runtime`,
  `asset_pipeline`, `asset_set`, `committed_shaders`, `bench_physics` and `gpu` —
  each GPU backend's `DeviceRoots` (Metal's): the backend, its goldens and the live worlds on it. **Roots are
  built here; `build.zig` only wires steps to them** — the pipeline's fixture module and the
  benchmark's root included.
- `app/App.zig` — an app *and how it is installed*. Installation isn't a separate concern: every
  input packaging needs (exe, name, asset tree, bundle config) is already a property of the app,
  so `app.install()` is a method rather than a second namespace re-describing the same thing.
  **The installation kind is decided at `App.create`**, not at `install`: the executable is compiled
  for it — `create` attaches the `install_options` module the runtime reads (where the assets sit,
  the GPU backend, the window system and the audio output) — so an exe built by any step compiles.
  Supplied by `install`, an exe built by another step would fail from inside the engine, with nothing in the type system
  saying the two were coupled. Holding `name` as a field is what stops the executable name,
  `app_name` and `bundle_name` drifting apart. Re-exports the install vocabulary so callers need only
  this file.
  - **The GPU backend, the window system and the audio output are the target's**
    (`App.choosePlatform`): Metal on Cocoa, and Core Audio — never an option, since the platform has
    one of each — and `create` adds the window system's module, the backend's, the one where the two
    meet and the output's alone to the runtime's clone (`cocoa_api`, `metal_api`,
    `metal_cocoa_integration`, `coreaudio_api`): a module imported is a module whose libraries are
    linked, used or not. The `mixer` is every program's, in the runtime's template: portable Zig,
    linking nothing. **A target other than macOS is refused at configure time**
    (`createModules`, with `std.process.fatal`), naming the `vulkan-glfw` branch, where Windows and
    Linux build on Vulkan and GLFW; the selection points keep their shape with one arm each —
    `choosePlatform`, `GpuApi`, `WindowSystemApi` and `AudioApi`, and the runtime's switch on them — so the
    branch adds an arm rather than a mechanism. **One instance of darwin-zig's bindings serves both**
    (`modules.createPlatform`, called once per build): two would be two sets of types for one class,
    and the layer one makes would not be the layer the other takes. egg-9's own build registers its
    set by name; a project's build makes its own on the editor's darwin tools (below) and hands it to
    `App.create` (`platform_modules`), so the set egg-9's dependency builder would make is never
    compiled there. A program names no backend; `GpuApi` is `src/config/gpu.zig`'s,
    and `AudioApi` `src/config/audio.zig`'s, which the build reads by relative path.
- `assets/assets.zig` — the asset build graph; `internal/shaders.zig` — `compileShader` and the
  engine's own shaders (below); `internal/fingerprint.zig` — the fingerprint (above);
  `internal/imgui.zig` — Dear ImGui's C build and its bindings, and `internal/file_dialog.zig` — the
  file dialogs' C library (both below). `internal/`
  holds what a downstream consumer would never call directly (`createModules` isn't even
  cross-package callable: its `b.path("src/…")` would resolve against the *consumer's* tree).
- `app/install.zig` — the packaging implementation (plain install, and portable: a macOS `.app`
  bundle with Info.plist generation, and any `App.Options.resources` under its `Resources/`: what a
  packaged app reads at run time beside its assets — the editor's copy of egg-9 and its Zig). Imports only `std` and
  `assets.zig`; it must **not** import `App.zig`, or the two become an import cycle.
- **Every install kind installs `manifest.json`; only the packaged kinds install the artifacts.**
  A `.default` build leaves them in the build cache and names them by absolute path inside the
  manifest, so `zig-out` holds the executable and that one file — nothing else. Not a copy of the
  asset tree into `zig-out`: `createArtifacts` already produces a content-addressed `WriteFile`
  directory that is perfectly good to read from.
  - The manifest goes in for *every* kind, because otherwise the ordinary `run` workflow
    has nothing to load. This is the *only* place assets get built; a project's `build.zig` does not
    install an asset directory of its own, and shouldn't. Each *app* does get its own
    `createArtifacts` call through `App.install` — a project's game and its export share
    one registry, so identical graphs are configured — and that is harmless: a `WriteFile`
    directory's path is its content digest, so all resolve to the same cached directory and the
    copies run once. The cost is configure-time reading, below.
  - **`installAssetManifest` and `installAssetTree` are separate calls**, which is what makes the
    sentence above checkable from the call sites: a default install calls only the first. Not one
    `installAssets(…, kind)` with the packaged check inside it, which leaves a reader to open a
    function named for the broader job to learn that a dev build copies nothing.
  - **Asset *sources* are not installed, for any kind**, and the artifacts sit directly under
    `Assets/`, with no `artifacts/` level. Nothing at runtime reads sources; installing them is one
    `addInstallDirectory` when something wants them.
  - **The absolute paths are in the manifest, not in the binary.** `assetsSubpath` is the single
    definition of where artifacts sit relative to the installed executable, handed to the runtime as
    an `install_options` **string** — never an `addOptionPath`. That alternative loses twice: it bakes
    a cache path into the *executable*, and it makes every asset edit relink it. Rewriting a JSON
    file costs nothing, and `AssetManager.resolve` passes absolute paths through untouched.
  - What a `.default` build gives up is relocatability: copy `zig-out` elsewhere, or let the cache
    be collected, and it stops finding its assets. That is correct for a dev build and is exactly
    what `.portable` exists to be the opposite of.

- **A `.default` install puts each app's manifest under `Resources/<app>/Assets/`.** Every app in
  one graph shares one `zig-out`, and one `Resources/Assets/manifest.json` would be whichever app
  installed last — the other app then looks up its uuids in the wrong registry. `assetsDir` is the
  single definition and `assetsSubpath` derives the runtime's relative path from it. Packaged kinds
  keep `Resources/Assets`: each already installs into a root of its own, its `.app` bundle, so there
  is nothing to collide with.

## assets/ — the asset build graph

The build-graph side, and the payoff for the pure-`std` invariant in `src/assets/CLAUDE.md`:
`assets.zig` `@import`s `../../src/assets/format/format.zig` by relative path and uses
`Kind`/`MetaData`/`AssetSpec`/`makeArtifactPath` directly. It holds no copy of the entry shape and no
second artifact-path scheme. Only the *formats* are shared this way: `Registry` and `Manifest` import
`utils` for the uuid, which build.zig's own compilation cannot see, so the build drives them through
the `asset_registry` executable — one definition of every format, not a second, untyped one written
in `std.json.Value` calls.

- **It reads `registry.json` as `[]AssetSpec`, with `ignore_unknown_fields`.** `AssetSpec` is
  precisely a `Registry.Entry` minus its `uuid`, so that one option drops the key the build has no
  type for and the build gets a *typed* view of the file while never handling an identity. That is
  what keeps `src/utils/uuid.zig` an ordinary file with no purity constraint on it. The
  alternative — a build-local struct mirroring `Entry` — is the second shape this whole
  arrangement exists to avoid.
- **`manifest.json` and `asset_names.zig` are `Run` outputs of `asset_registry`, not configure-time
  strings.** They have to be, because both need uuids. The manifest's `Run` is keyed on
  `registry.json`'s *contents* plus the tool binary, so it regenerates only on a real change. The
  names' `Run` is side-effecting instead (below). `registry.json` is still *read* at configure time once per `assetNames` call and once per
  `createArtifacts` call — one per app a project installs — and each atlas layout once per
  `createArtifacts`. A few kilobytes of JSON; worth caching per path only if a registry grows large.
- **A generated Zig module whose bytes survive its inputs' changes is a side-effecting `Run` that
  writes only new bytes** — `asset_names.zig`, the fingerprint. A cached `Run`'s output directory is
  a digest of its inputs' paths and contents, so an asset edit that changes no name would put the
  same bytes at a new path, and the compiler keys a module on its root's path as well as its bytes:
  the whole game would compile again. A side-effecting `Run`'s directory is keyed on its string
  arguments alone — `assetNames` passes the project's registry and the tool's path as `--key` — so
  the file stays where it is, and the tool leaves bytes already there alone, keeping their stat. Its
  file arguments stay file arguments, so `--watch` still sees them.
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
- **A project's build runs the editor's tools** (`project.zig`'s `findEditorTools`): the editor and
  `egg9` pass each as `-D<tool>=<path>`, the full path of its executable beside the editor, named by
  `artifact_names` — one name for the executable, the option and what the editor is told by its build
  (`editor_options.tool_names`). A project builds no tools: each project's cache would otherwise
  compile glslang and SPIRV-Tools again, a minute and gigabytes each. **Caching needs nothing of its
  own**: a `-D` option is part of the configure cache key, and a `Run` keys on the contents of the
  tool it runs, so a rebuilt editor reruns exactly the steps a changed tool ran.
  - **A tool not passed is a path whose step fails** (`b.addFail` behind a `WriteFile` the path is
    generated by), naming the options missing and where the tools come from. Only a step that runs one
    fails — the configure succeeds, so `zig build -l` still lists the steps.
  - **Not a search** (`--search-prefix`, `findProgramLazy`): that falls back to `PATH`, and a stray
    `mr_glsl` there would build the assets. Not a directory option: the build would assume the
    editor's layout. Not the arguments after `--`, which a build script never sees and which
    `asset-reg` already takes.
  - **egg-9 as a dependency makes no tools**, and `mr_glsl`, `spirv_cross`, `clap`, `zigimg` and the
    baker's C packages, which
    only the tools and the root's tests use, are lazy: the root build asks for them first (`modules.fetchToolPackages`) and configure runs again
    once they are fetched. Zig 0.17 still unpacks a lazy package into a project's `zig-pkg/` when its
    tarball is in the global cache, but never fetches or compiles one.
- **Every tool is run by path** (`Step.Run.create` then `addFileArg`), never `addRunArtifact`: what a
  step runs is a `LazyPath`, whether a compile step's output or an executable built elsewhere, and a
  `Run` keys on the file's contents, so a rebuilt tool reruns exactly the steps that ran it.
- `assetNames` renders a Zig file of kind-typed handle constants
  (`pub const test_texture: asset.TextureHandle = .fromInt(0x…);`) and returns it as a
  `LazyPath`; `project.add` makes it **one** `asset_names` module, imported by the game and by its
  program, which names the scene it starts on (`Desc.start_scene`), so renaming or deleting an asset
  breaks the build instead of failing at run time. One module, never
  an `addAnonymousImport` on each importer: two anonymous imports of one generated file are two
  modules with one root file, a compile error in any compilation that reaches both — the editor's,
  which reaches the game and its program. Kind-typed rather than the `Handle` union, so names pass
  straight into `Assets.texture`/`shaderCode` and using a shader name where a texture is wanted is a
  compile error. Lives here, **not** in `src/assets/`: nothing at runtime consumes it, unlike the
  registry and manifest formats. The generated file does `@import("asset")`, so the caller must
  supply that import — it is not inherited.
  - **Each scene's tagged entities are in it too** (`pub const level_entities = struct { pub const
    player: asset.EntityUuid = … }`), so an app finds its entities as it finds its assets. Each
    registered scene's source is a **file argument** of the `Run`, as each atlas layout is, so editing
    a scene — retagging an entity — regenerates the constants; a tag two entities share, or an empty
    one, fails the step, naming the entities. The tool reads only the envelope and the tags
    (`asset.scene.readEntityTags`). Each prefab's named entities likewise (`coin_entities`), its
    source a file argument too (`asset.scene.readPrefabEntityNames`). Each animator's, rig's and rig
    clip's source is one as well, for their parameters, parts and events.
- `addArtifacts` uses **plain build primitives, one per entry**: a shader is a
  `Run` of the compiler and one of the converter, its MSL beside its SPIR-V (`makeShaderMslPath`), a
  texture one of the baker (`asset_baker texture`), an atlas its layout copied and a bake per page —
  its page and its normal map, the layout a file argument of each, which says how deep they are mipped
  (`addTextureBake`) — a font one of the baker (`asset_baker font`, both its outputs
  copied to their artifact paths), a mesh one too (`asset_baker mesh`, below), a sound one
  (`asset_baker sound`, its clip copied to `sounds/<stem>.sound`), anything else an
  `addCopyFile` of the source. Each is cached
  per-artifact by the build system itself, so editing one shader recompiles that shader and
  nothing else. Resist wrapping these in a shared "create one artifact" routine — `Step.make`
  does no caching of its own (it just calls `makeFn`), so a custom step would mean hand-rolling
  a `Cache.Manifest` to get back what `Run` and `WriteFile` already do. `registry.json` is never
  an input to any artifact step, so editing one entry can't invalidate another's cache.
- **A mesh is baked into a directory of its `Run`'s own** (`addOutputDirectoryArg2`), copied into
  `meshes/` (`WriteFile.addCopyDirectory`): the baker writes a layout, a buffer and a page per image,
  how many only the model knows, all named after the source's stem (`format.meshName`), so meshes in
  one directory cannot collide while their stems differ, which the registry checks. **Every file the
  model names beside it is an input of the `Run`** (`addFileInput`), read from the model at
  configure time (`readModelFiles`, `asset.gltf.findExternalFiles` — the names the baker opens), so
  a changed buffer or image re-bakes it; a file argument alone would track the model and nothing it
  names, and the mesh would go stale with no error. Read under `gltf.max_model_bytes`, since a `.glb`
  carries its buffer and perhaps its images.
- **A tilemap, a rig and a rig clip are parsed at configure time** (`checkSource`), so a malformed one
  fails the artifacts with the format's own error rather than the app at load: their formats are pure
  `std`. What one names by uuid — a clip its rig — is not resolved here, since the build never handles
  a uuid: a clip is checked against its rig by `asset_registry names`, whose step fails naming the
  clip, the rig and the name (`src/tools/asset_registry/CLAUDE.md`). A scene's and a
  prefab's are the engine's, which the build cannot import, so those are copied as authored and
  checked where they are read.
- **`registryCommand` is the one step with side effects, and the one with nothing to cache.**
  `zig build asset-reg -- …` is a `Run` of the tool with `has_side_effects = true`: it writes a
  committed source file, so it must execute every time, and the flag is also what makes stdio
  `.inherit` so `list` and `add`'s echo reach the terminal. That is the opposite call from the
  `manifest` and `names` runs beside it, which are pure functions of `registry.json` and are
  cached — the difference being that an imperative command's output *is* its side effect.
  - **The `--` is forced, not a style choice.** Only arguments after `--` are passed through
    (`Run.addPassthruArgs`); anything else on the line is read as a step name or rejected as an
    unknown build option. So `zig build asset-reg add --texture=…` fails twice over, and no amount
    of step naming fixes it. Same shape as `zig build run -- args`, `npm run x -- args` and
    `cargo run -- args`.
  - Not a committed wrapper script (`gradlew`, binstubs) in front of it: it would buy little, and
    the repository has no committed scripts.
  - The user's arguments go first so the subcommand stays the first one the tool sees;
    `--registry=` is appended after, which is safe because clap does not care about flag order.
  - The step depends only on the tool compiling, so it does not drag in the app build.

## Shader compilation (`internal/shaders.zig`)

- **`compileShader` is the one entry point** for engine, ImGui and registry shaders alike, so their
  flags — the `--target Vulkan-1.3` environment, the optimization level from the mode — cannot drift
  apart.
- **A shader's stage is passed explicitly**, from the registry entry's metadata, never left for
  `mr_glsl` to infer from the extension: inferring would make the stage a property of the filename,
  and shaders are commonly named `.glsl`.
- **`compileShader` takes its include directories as an argument**, never `b.path(...)`: the asset
  pipeline calls it with a *consumer's* builder, where `b.path("src/…")` would name the consumer's
  tree. Engine and ImGui shaders pass `src/core/gpu`, where `bindless.glsl` (the global tables'
  declaration) lives beside the interface it describes, and the engine's also
  `render_parts/shaders/` (what every renderer includes) and each renderer's own `shaders/`; registry
  shaders pass none yet.
  - **The directories are one namespace**: an `#include` finds the first file of its name in any of
    them, so a name is unique across the engine's include directories — a renderer's own `color.glsl`
    would be one of two, chosen by the order of a list.
- **The engine's own shaders are committed SPIR-V and MSL** (`shaders.internal`, one table read by all
  three below): the renderer's and `imgui_integration`'s, compiled into `spirv/<variant>/` beside
  each source and that SPIR-V converted into `msl/<variant>/` beside it (`Form`) — the form each
  backend reads — a `debug` variant — unoptimized, with the debug information a shader debugger reads,
  the source text included — embedded by a debug build and a `release` one by any other
  (`Variant.of`). So a build of the engine runs no shader compiler or converter for them.
  - **`zig build engine-shaders` rewrites them** (`addInternalUpdate`, `addUpdateSourceFiles`), at
    egg-9's root, opt-in like `imgui-bindings`. Run at the root, the source path the debug variant
    records is relative to it (`./src/…`), so the bytes are the same in every checkout.
  - **`zig build test` checks them** (`tests/shaders/committed.zig`): each form and variant made by
    the test step's build beside the committed file, compared byte for byte, naming each stale file. A
    source edited without the step fails it — a comment too, since the debug variant carries the text.
  - **`ReleaseSmall` embeds the `release` variant**, compiled `--optimize-perf` without
    `--optimize-size`: the size pass on a dozen small shaders is not worth a third variant.
- **The conversion to MSL is SPIRV-Cross's command line** (`internal/spirv_cross.zig`, a plain source
  package pinned by the commit of the Vulkan SDK tag of the glslang `mr_glsl` builds, lazy like it), its options in
  one place (`convertShader`):
  - **Each global table an argument buffer of its own**, in device memory, at tier 2 — the tier the
    Metal backend writes resource ids into (`src/metal/CLAUDE.md`): a table's length is unknown,
    and SPIRV-Cross refuses an array of unknown length in a constant-memory argument buffer, or two
    of them in one (`src/core/gpu/bindless.glsl`, a set each). Sets 0 and 1 are buffers 0 and 1; the
    push constants follow at 2.
  - **y flipped at the end of every vertex shader**: Metal's clip space is y up, where the interface's
    target pixels count down (`src/core/CLAUDE.md`), so each triangle lands where the interface puts
    it, wound the same (`src/metal/CLAUDE.md`).
  - **Every entry point renamed `main0`** (`asset.shader.msl_entry_point`), since MSL reserves `main`:
    one name a backend asks for, whatever the SPIR-V's is.
  - **A mesh shader is compiled to SPIR-V 1.5, every other stage to 1.6** (`compileShader`): at 1.6
    glslang declares a mesh shader's group size by `LocalSizeId`, which SPIRV-Cross — this tag and its
    main alike — reads as `uint3(0)` for a mesh shader, and the loops it writes over the shader's outputs
    step by that size and never end. At 1.5 glslang declares a literal `LocalSize`, which it reads, and
    which the Metal backend takes the group size from (`gpu_parts.spirv.findLocalSize`). Nothing the
    engine's mesh shaders use is 1.6's. Back to 1.6 once SPIRV-Cross reads the size through
    `get_execution_mode_argument`, as it does for every other stage.
- **With includes, it asks `mr_glsl` for a dependency file** (`--write-deps` +
  `addDepFileOutputArg`). A directory argument hashes its path, not its contents (see the hazard
  above), so without it an edit to `bindless.glsl` would recompile nothing.

## Dear ImGui (`internal/imgui.zig`)

- **ImGui is compiled here from its source** (`imgui`, the docking branch, a plain source package
  pinned by tag, `v1.93.0-docking`), with the C wrapper dear_bindings made of it and the Zig bindings generated from that
  wrapper's description at build time (`imgui.createDearImgui`): real Zig — typed enums, packed-struct
  flags, methods on the structs. The wrapper, its description, the generator and the config are
  committed in `src/tools/imgui_bindings/`, which holds why they are ours and how ImGui is moved to a
  new version (`src/tools/imgui_bindings/CLAUDE.md`). Not cimgui plus translate-c, which needs two
  dependencies pinned in lockstep (cimgui's tag names the imgui it was generated from), a `WriteFile`
  staging imgui's sources in the layout `cimgui.cpp` expects, and a tool rewriting `[*c]` pointers to
  the internal structs translate-c demotes to opaque.
- **`internal/imgui.zig` is the one place that knows how ImGui is built**: the flags, the layout of
  `src/tools/imgui_bindings/`, and which headers are wrapped (`wrapped`), read alike by the build and
  by the step that regenerates the wrapper — so a renamed directory or a third wrapped header is one
  edit. `modules.zig`'s `createImgui` makes the public `imgui_integration` module on top of it, and the
  root `build.zig` only names the `imgui-bindings` step.
- **The generator is a host tool** (`imgui_bindings`, `b.graph.host`), run when its inputs change;
  its output is cached like any `Run`'s. **`zig build imgui-bindings`** (`imgui.addBindingsUpdate`)
  is the one step that writes the committed wrapper: dear_bindings run into the
  cache, its files copied back into the source tree (`addUpdateSourceFiles`), opt-in like `asset-reg`.
  dear_bindings is a lazy dependency, so a project depending on egg-9 never fetches it; the root build
  asks for it, so a fresh checkout fetches it once.
- **`imgui.zig`'s `flags` are the one definition of how ImGui is compiled** — ImGui, its wrapper and ImGuizmo
  alike: `IMGUI_USER_CONFIG` names `imconfig_zig.h`, which routes ImGui's asserts to
  `std.debug.assert` and its log to `std.log.scoped(.imgui)`; `[imgui-error]` messages log at `.err`,
  so a test that provokes one fails, which is the point.
  - **ImGui's asserts are on wherever Zig's are.** Zig defines `NDEBUG` for C in ReleaseFast and
    ReleaseSmall only, so `imconfig_zig.h` checks under `#ifndef NDEBUG`; the other way round turns
    every ImGui check off in the builds that run them and into undefined behavior in the ones that
    do not (`std.debug.assert` is an optimizer hint there).
- **ImGui and everything built against it compile `ReleaseSafe` in a debug build**: C++ in debug is
  slow, and ImGui's own asserts are what matter. ReleaseSafe keeps C's undefined-behavior sanitizer,
  which is what traps a shift ImGui gets wrong.
- Engine-owned, so it resolves against the engine's builder and a consumer reaches it as
  `dep.module("imgui_integration")`.
- **ImGuizmo** (`imgui.createImGuizmo`, MIT) is a plain source package pinned by commit — it has no
  `build.zig` — compiled into a static library with the C shim `src/imgui/gizmo/shim.cpp` and linked
  into `imgui_integration`. **It is built against our ImGui with the same `flags`**: ImGuizmo includes
  `imgui_internal.h` and reads ImGui's structs directly, and a mismatch in `IMGUI_USER_CONFIG`,
  `IMGUI_DISABLE_OBSOLETE_FUNCTIONS` or `IMGUI_USE_WCHAR32` would change their layouts with no error.
  Linking the ImGui library supplies the headers. The pinned commit compiles against 1.93.0-docking
  unmodified; an ImGui bump may need ImGuizmo moved too.

## The file dialogs (`internal/file_dialog.zig`)

- **nativefiledialog-extended** (zlib), a plain source package pinned by tag, compiled into a static
  library and linked into the public `file_dialog` module (`src/file_dialog/CLAUDE.md`), as
  ImGuizmo is into `imgui_integration`: whatever imports the module links it. The editor does, by
  name; nothing in the engine does.
- **macOS's source, as its own CMake build picks it**: `nfd_cocoa.m` and AppKit, compiled with
  `NFD_MACOS_ALLOWEDCONTENTTYPES=0` — no type filters are asked for, so those of macOS 11 and their
  framework go unused; `ReleaseSafe` in a debug build, as ImGuizmo.

## Zig 0.17's build system

- **Configure is cached, so configure-time file reads are declared.** The configure phase's output
  is serialized and reused while its inputs are unchanged. `readRegistry`, `readAtlasLayout`,
  `readModelFiles` and `checkSource` read source files during `build()`, so each calls
  `b.dependOnFileContents` on what it reads — without it, `zig build asset-reg -- add …` would edit
  `registry.json` and the next build would keep the stale artifact graph.
  - **Declared once read, never before**: a declared file that does not exist fails the whole
    configure (`configuration failed: FileSystemFailure`, from the cache hashing it), whatever
    `dependOnFileContents`' doc says of a file created later.
  - **A source an entry names that cannot be read or used fails the artifacts, not the configure**
    (`assets.zig`'s `failArtifacts`: a `b.addFail` the merged directory depends on, and the cache
    poisoned so the next build reads it again). `install`, `run` and the manifest fail naming the file;
    `asset-reg` and `zig build -l` still run — which is what repoints an entry at a source that moved,
    since the old one is gone by then. The registry itself still panics: nothing runs without it. An input the cache cannot track (an environment variable)
  calls `b.graph.poisonCache()` instead.
- **There is no custom step kind.** Steps are a fixed set of tags serialized for the make phase.
  `App.install`'s grouping step is therefore a named top-level step, `zig build install-<App>`
  (`install-Platformer`, `install-Editor`) — a usable command in its own right.
- **Arguments after `--` reach a `Run` through `addPassthruArgs`**; there is no `b.args`.
- **A dependency is fetched by git commit (`git+https://…#<commit>`, its tag as `?ref=`), never as a
  host's archive of it.** Zig hashes an archive with its top directory stripped but caches it with
  that directory kept, so the first checkout to fetch it builds and every later one, unpacking the
  cache, meets a tree its hash does not name. A git fetch has no top directory, and its cache unpacks
  to what the hash names. It holds for whatever names egg-9 by URL as well (the examples).

## Known build-system hazards

Ways this build graph breaks under a plausible future edit, recorded because none of them is a
compile error: each is an invariant a copied line silently violates.

- **The runtime module is a template, and `App.create` clones it — the clone must stay faithful.**
  Binding `"app"` onto the shared module would rebind it for every app in one graph, each app then
  silently built with the last one's code; so each app roots its own copy. The clone copies
  `root_source_file`, `target`, `optimize` and the import table, which is everything the template
  sets. `Module.CreateOptions` has eighteen more fields — `link_libc`, `single_threaded`, `strip`,
  `sanitize_thread`, … — so adding one to the template without adding it to the clone means the app
  silently builds with the default.
  - Cloning rather than rebuilding by name: every import is `addModule`'d in the engine and lives in
    `engine_builder.modules`, so either would work, but copying `import_table` needs no list of names
    kept in step with the template's, and nothing a consumer lacks. Sharing the imported module
    pointers is correct — none is app-specific, and module-level linkage rides along, which is what
    keeps a module's own `linkLibrary` attached.
- **C goes in a library of its own, never into a module with tests** (`createAssetBaker`'s `truetype`,
  `vorbis`, `gltf`, `meshopt` and `bc7`, as ImGuizmo and nfd are). `zig build test --fuzz` rebuilds a test's own compilation with coverage,
  its C sources included, and the fuzzer defines none of the hooks C's coverage calls: the link fails
  with undefined `__sanitizer_cov_*` symbols. A library is built once, uninstrumented, and linked as
  it is. A `root_module.addCSourceFile` beside tests compiles and passes `zig build test`; only the
  fuzz run fails.
- **Generated files one module embeds have names of their own** (`shaders.zig`'s `Internal.compile`
  and `make`: each shader's output named by its embed name and variant, `post_2d_frag.debug.spv`).
  Under `zig build test --fuzz`, a test module embedding two generated files of one basename from
  two cache directories — `post.frag.spv` of each renderer, or one shader's debug and release
  variants — reads one of them for both, a different one each run, so `tests/shaders/committed.zig`
  reports a scattered half of the committed shaders stale. Plain `zig build test` and
  `--release=safe` read each, so only the fuzz run fails.
- **The app's target and optimize mode come off `exe.root_module`, never from fields beside it.**
  A `target` on `App` or an `optimize` on `AssetInfo` would be a second copy of what the executable
  is built for, free to disagree — shaders compiled `--debug` against a `ReleaseFast` binary. Read
  through the exe, the mode `install.zig` builds the assets in and the mode the executable is
  compiled in are the same value by construction.
- **darwin-zig is the Metal backend's one dependency** (`createModules`), and Cocoa's and the audio
  output's (`coreaudio_api`): a lazy package, and its bindings — Foundation, Metal, QuartzCore, AppKit,
  CoreGraphics, AudioToolbox, CoreAudio and CoreAudioTypes — are generated only when something
  importing them is compiled. **A framework is generated whole only when it is named**; one another
  refers to only as far as it is referred to, so CoreAudioTypes — the stream format, the buffer list —
  is named although AudioToolbox refers to it. Every module on the bindings links every framework named
  that has a binary; CoreAudioTypes is headers alone, and darwin-zig links it to nothing. It generates
  from the SDK through Xcode's libclang, so a build on a Mac needs Xcode or its command line tools;
  `clang-target` is the target's architecture at macOS 15, the backend's floor (`src/metal/CLAUDE.md`).
  The SDK's `SDKSettings.json` is an input of its configuring and its extracting, so an SDK updated
  in place generates again; a change of `DEVELOPER_DIR` alone is not seen.
  - **The editor carries darwin-zig's two tools**, `apple-api` and `darwin-zig-generator`, with its
    others, and a project's build runs them rather than compiling them in every project's cache —
    twelve seconds of `ReleaseSafe` compile on every new cache. **Not the generated bindings**: those
    would be the SDK of whoever built the editor, and a game built against an older SDK would fail
    to link the first call egg-9 makes that the SDK lacks; the tools generate from the SDK of the Mac
    building the game, as darwin-zig does itself. darwin-zig takes them as `.extractor` and
    `.generator`, and builds them for the editor's target with `.@"tool-target"`.
  - **A project's dependency on egg-9 cannot see the options the editor passes**: they are the
    project builder's, and a dependency is handed only its arguments. So `project.add` makes the
    platform's modules itself, from egg-9's builder (`modules.createPlatform`), rather than every
    project's `build.zig` forwarding the tools to `b.dependency`.
- **Build tools a build runs must be host-targeted.** `mr_glsl`, `spirv_cross`, `asset_registry`, `asset_baker`, `project_init`,
  `imgui_bindings`, `fingerprint` and darwin-zig's two (with their `clap`, and the baker's `zigimg`, stb_truetype, stb_vorbis, cgltf, MikkTSpace, meshoptimizer and bc7enc)
  are built with `b.graph.host`, not the app's `target`. They *run* during the build, so
  targeting the app's platform makes every cross-compile fail with "unable to execute binaries from
  the target" before any of your own code is compiled. This is easy to reintroduce by copying the
  surrounding `.target = target` lines.
  - **The tools the editor carries are built for the editor's target** (`modules.createTools`, the
    editor's `App.Options.helpers`), installed beside its executable — `bin/`, or a bundle's `MacOS/` —
    since they run where it does. Built for the host they are the build's own (`Modules.tools`), not
    a second set; cross-compiled, a set of their own for that target.
  - **They are built in one mode, `tool_optimize` (`internal/modules.zig`): `ReleaseSafe`, whatever
    the app's.** Not the app's `optimize`, which every line around them passes: a debug baker slows
    every font baked, a debug fingerprint every build, and each tool would be built again for each mode
    a project builds in. mr_glsl builds glslang and SPIRV-Tools `ReleaseSafe` in a debug build itself
    (its `optimize_external`); the mode decides its own Zig. Not `ReleaseFast`: the baker and the registry tool read what a user hands
    them, and their safety checks are what turn a bad font or registry into an error instead of a wrong
    artifact. Their own tests run in that mode too, being their modules' — with every safety check and
    the testing allocator's leak check, but no allocation traces.
  - **Their modules are private instances too, one set per tool target** (`createToolModules`: `asset`,
    `utils`, `clap`, `zigimg`), made with `b.createModule` — never a second `b.addModule("asset", …)`, which would
    overwrite the public entry a consumer resolves. A `Module` carries its own `resolved_target` and
    emits a per-module `-target`, and **nothing checks that an imported module's target matches the
    compilation's root**: handing a host tool the app-targeted `asset` does not fail, it miscompiles
    quietly (LLVM "not a recognized processor/feature" warnings, wrong codegen). It only bites on a
    real cross-compile, because a native `standardTargetOptions` query emits nothing. Untargeted
    modules would inherit correctly, but `addTest` panics on a root module without a target and
    `asset`/`utils` both have test steps — so the public pair keeps `.target` and the tools get their
    own.
