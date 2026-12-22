# editor/

The scene editor: an app like any game, built on `imgui_integration` (`src/imgui/`). It edits a
project's scenes — 2D and 3D — builds, runs and exports its game, and plays the scene being edited with the game's
own code. The root `CLAUDE.md` holds the build and smoke-test commands; `src/imgui/CLAUDE.md` holds
the ImGui integration's rules.

- **One editor for every project.** `zig build editor` at egg-9's root builds it and opens the project
  named after `--`, else the one opened last; a project has no editor of its own, and builds with
  its tools (below). `zig build install` installs it as `zig-out/bin/Editor`, which takes a project's directory as its argument, with the
  build tools beside it, built for the editor's target (`build/CLAUDE.md`). Smoke-test the installed binary with the same
  interrupt-within-seconds rule as any app.
- **Its tests are egg-9's** (`editor/src/tests.zig`, run by the root's `zig build test`): every file of
  the editor, through a root of its own, since `root.zig` is a whole app, which a test binary cannot
  be.

## An app, in parts

- **The editor is an app like any other** (`application`, `src/application/CLAUDE.md`). It declares
  one canvas, `.main`, which its UI draws to, the device, audio — which it lends the game it plays a bus
  of, and previews a sound through on a bus of its own — `on_close = .ask` and `reload_assets`; its program
  (`root.zig`) makes that canvas a 1280×800 window, "egg-9 Editor", and the runtime makes the
  window and its surface, and its mixer and output. It plays its game the way the runtime runs one — as an app it hosts
  (`play/`, below). It owns one `Renderer2D` of its own, which draws the edit view into the viewport's
  target.
- **The editor is parts that own their state.** `Application.zig` is the composition and the four
  callbacks, holding only what every part shares: its context and the UI, the `RegistryIndex`, the
  scenes, prefabs and animators served from source (`SourceAssets`), the editor's `AssetSet`, the `Status` line
  and the game's library. The parts:
  - `document/document` — `Document(format)`, one per kind of scene: the scene, the selection, the history, and,
    in its kind's part (`Parts2D`), the tilemaps being painted (`TileEdits`), the animators being edited
    (`AnimatorEdits`) and a brush stroke under way, and what changes them as a whole: the clipboard, undo, redo, save, revert, opening another scene, seeding
    the tilemaps and animators it draws — each file read and written by what keeps it: `TileEdits` and
    `AnimatorEdits` their sources, `Collections` and `Authoring` the files beside the scene;
  - `scene_view2d/SceneView2D` — a 2D scene seen through the viewport: the edit view's renderer and
    drawing, the camera, picking, box selection, the gizmo, the grid, the brush's settings — drawing
    into the application's one `imgui.Viewport` (shared with the 3D view and a game playing) by the
    toolbar's choices (`ui/ViewOptions`: the grid and its step, snapping, lighting, the gizmo's tool and
    axes), the same whichever kind of scene is open;
  - `scene_view3d/SceneView3D` — a 3D scene seen through the same viewport, as the 2D view is: its
    renderer and drawing, the camera flown and orbited, picking by triangles, the gizmo, the grid and
    the overlays (the 3D view, below);
  - `play/PlaySession(host)` — the game playing the scene, through its `GameApi`, paused or stepped,
    with what it is lent: its canvases and the scene served to it (`ServedScene`), held together as
    one `Playing`;
  - `project/Project` — the project: its game built, run as its own program and exported, and new
    projects made and others opened, each a `zig build` it watches (below);
  - `rig_document/RigDocument` — a rig opened to edit, beside the scene: its file as the engine reads
    it, its editor file, its selection and history, and what changes it; `rig_view/RigView` — the rig
    seen, by a renderer of its own; and `panels/RigPanel`, the tab both are shown in (the rig document,
    below);
  - `panels/` — the `Hierarchy` tree, the `Inspector` with its widgets, the `Log`, and the Assets panel
    (`AssetBrowser`), each owning its own state (which rows are closed and a rename under way; the
    sprite filter; the log's lines and its debug toggle; the unregistered files, the form and the sound
    previewed);
  - `ui/` — the UI over every part, and so the only code that takes `*Application`: `Commands`, every
    action the editor offers with its state each frame (below); `Palette`, the command palette;
    `menus.zig`, the menu, the toolbar, the status bar and the confirm dialog, drawn from the commands;
    the naming and project dialogs. A panel never takes the application: it is handed `*Commands` and
    asks.
- **Each part takes what it reads of the others on each call** — a panel that edits the scene takes a
  `*Document`, the 2D drawing its tile and animator edits in what it draws (`SceneDrawing2D.Drawn`) —
  or, where it keeps one, a pointer set at init (the `*Status`, the registry index), which in-place
  init makes safe (`src/application/CLAUDE.md`). Nothing keeps a pointer into a document, which is
  replaced by one of another kind when a scene of the other kind opens.
- **Code every kind of scene uses names no kind.** What only one kind has — its state, its steps, its
  UI — is in that kind's file (`document/Parts2D`, `Parts3D`; `panels/inspector2d`, `inspector3d`;
  `scene_view2d/`, `scene_view3d/`), and shared code asks it through a hook both kinds answer. A kind is
  chosen where the open document is switched on — `Application.Opened`, `inline else` — and in what is
  per-kind data read there: `Application.view`, `registering`'s kinds, `payload_kinds`, the Palette, the
  Hierarchy's icons, `Spec.only_2d`.
- **Each part sits in its directory, with the helpers it owns** (root `CLAUDE.md`, Structure):
  `document/` (`Document`, its kinds' parts `Parts2D` and `Parts3D`, `Selection`, `history` — `History(Scene)`, over either kind's store — `clipboard`, `tags`, `instances`, `parenting`,
  `TileEdits`, `AnimatorEdits`, `Collections` — a scene's named lists of entities — `Authoring` —
  what the editor keeps beside a scene or prefab — and `fitting`, bodies fitted to what they draw),
  `rig_document/` (`RigDocument`, its `history`, `RigAuthoring` — what the editor keeps beside a rig —
  `angles`, `sides` and the `starter` a new rig is), `rig_view/` (`RigView` and its `picking`), `scene_view2d/` (`SceneView2D`, `SceneDrawing2D`, `framing`, `grid`, `Brush` — the tile
  brush's settings — and `gizmo` — the grid snap and carrying a selection, which ImGuizmo's handles
  hand back), `scene_view3d/` (`SceneView3D`, `SceneDrawing3D`, `framing`, `overlays`, `picking`,
  `MeshTriangles`, `gizmo`), `play/` (`PlaySession`, `ServedScene`, `GameLibrary`, and `GameLibraries` — the one loaded and those a play still runs on), `project/`
  (`Project`, `Process`, and `tools`, the build tools every build of a project runs), `panels/` (with `widgets`, the inspector's overrides; `inspector2d` and `inspector3d`, what it shows of one kind alone; `game_components`, a 2D entity's own game components drawn by the game's description of them; `ScenePanel`, what it shows with nothing selected; `MetaDataForm`, the registration
  form; `SoundPreview`, a sound heard from the Assets panel; and `log_sink`, the `logFn` and the ring the Log panel shows). What every part shares has a
  directory by concern: `assets/` — the `RegistryIndex`, `SourceAssets`, `registering`, `unregistered`
  and `assets_overlay` (the one way the editor serves an `Assets` over another, for `TileEdits`,
  `AnimatorEdits`, `ServedScene` and `SourceAssets` alike); `settings/` — what the editor remembers between runs:
  `Settings`, `RecentProjects`, the recent list's one rule (`Recent`) and the files they are kept in
  (`file`); and `ui/` — `Commands`, `Palette`, `menus`, `layout`, `panels`, `theme`, `icons`, the
  dialogs and the welcome, `collection_menus`, the `Status` line and `payload_kinds`, the drag kinds the Assets panel
  offers and the viewport, the Hierarchy and the inspector accept. The root holds the programs alone:
  `root`, `Application`, the test root and `cli`, the editor's command line (`egg9`, below).
  - **`log_sink` is not `panels/log.zig`**, because a case-insensitive disk takes that for `Log.zig`.

## Built once (`editor/build.zig`)

- **One editor, built for no project; it opens one at run time** (`project/Project.zig`). egg-9's root
  builds it, for `zig build editor` there, and nothing else does.
- **What the build tells the editor** (`editor_options`) is the editor's own alone: its name, egg-9's
  root, where New project runs the generator, and the `zig` that built it, which every build of a project runs,
  so the game library it builds carries the editor's fingerprint. Nothing of a project.
- **Its own manifest is built from its own empty registry** (`editor/assets/registry.json`), wherever
  it is built (`build/CLAUDE.md`), and is only read at startup: the editor serves the manifest of the
  project it opens (`Assets.openRoot`) from then on. Every app has a manifest; the editor's needs only
  to exist.
- **"egg-9 Editor"** (`editor/build.zig`'s `name`, passed as `editor_options.name`): its window, its
  one settings directory (the layout, the panels, the recent scenes and projects) and its bundle,
  whatever it has open. The executable is `Editor`.
- **Installed on the system: a portable editor carries what it builds with** (`-Deditor-kind=portable`,
  `editor/build.zig`'s `portableResources`). Its bundle's `Contents/Resources/` holds egg-9's sources
  — exactly the package's `.paths`, so a project built against them hashes to the editor's fingerprint
  — and the official Zig release (`zig_toolchain`, a lazy dependency only this asks for), so the app
  needs nothing outside itself. `editor_options.engine_root` and `zig_exe` are then relative to the
  executable's directory, resolved at startup by `tools.resolveFromExecutable` (`cli.zig`,
  `Project.findCli`); a default install's stay absolute. A portable editor opens and makes nothing
  inside its bundle: with no project open it offers the home directory, and New project is refused
  there until projects can be made on egg-9 by URL — the generator makes them by path, and a path
  into the bundle would break at the next update.
- **Installing it** (`system_install.zig`, through `egg9`). `zig build system-install
  -Deditor-kind=portable` runs the built app's own `egg9 system-install`: refused for a checkout with
  changes not committed unless `-Dallow-dirty`, it copies the bundle beside the installed one
  (`/Applications`, or `-Dapp-dir`), swaps the two in one rename (`renamex_np`'s `RENAME_SWAP`), so a
  running editor is never half replaced, and records the commit in `Contents/Resources/install.json`.
  The installed editor is updated by running it again: it does not update itself. Locally built, so
  never quarantined: the linker's ad-hoc signature is all macOS asks for.
- **It imports four modules the engine facade does not re-export**: `asset`, for the registry the
  index reads and a project's `project.zon`; `utils`, for the leaf tests that carry an edit across a
  selection; `registry_ops`, the registry's one write path; and `file_dialog`, the platform's folder
  picker (`src/file_dialog/CLAUDE.md`), which brings its C library with it.

## The project (`project/`)

**The editor opens a project at run time**: the directory on its command line (`Context.args`), else
the one opened last while it is still a project (`RecentProjects`), else its welcome
(`ui/welcome.zig`): New project, Open project and the projects opened last, nothing else drawn. A
project is read from its directory — its `project.zon` (`asset.Project`), and where its build installs
the game by the build's own convention (`asset.Project.findInstalled`) — into `Project.Paths`, absolute.

- **What is a project's is opened and closed together** (`Application.openProjectNow`,
  `closeProject`): its game's assets served (`Assets.openRoot` on the game's installed assets — the
  editor reads the manifest the game's own build installed), its registry read, its scenes and prefabs
  served from source, its last scene in it or its first opened, its game's library loaded. Closing
  stops play, closes the library, and releases everything that holds one of its assets — the editor's
  `AssetSet`, the document's maps and prefabs, the drawing's caches — so the next root can be served:
  `openRoot` refuses while anything is loaded, which is what catches a holder forgotten here. While no
  project is open, every part of one is undefined and every callback draws or does the welcome alone.
- **Opening a project is in place**, from File → Open project — the platform's folder picker, nothing
  typed — File → Recent projects or the welcome:
  unsaved edits asked about first, play stopped. One never built is built first (`Project.buildToOpen`
  — its game and its library, into its own `zig-out`), the open project staying as it is meanwhile;
  edits made during that build are asked about again before the switch (`Confirm.switch_project`).
- **Folders are picked with the platform's own picker** (`file_dialog`, `src/file_dialog/CLAUDE.md`):
  Open project is the picker alone, and New project's and Export's folder fields have Browse… beside
  them — still fields, for a pasted path. **The picker runs between frames**: it is modal, so a
  button only asks (`Application.folder_pick`) and the top of the next `onUpdate` runs it — never
  inside `onRender`, mid ImGui frame and mid recording.
- **New project** asks for a name and the folder to make it in, then three steps, each waiting on the
  one before: the generator (`zig build new-project` in egg-9's root, `src/tools/project_init/`), the
  new project built, and opened in place.
- **The game is kept built, and Run and Export are `zig build`, each as a program of its own** (`project/Process.zig`), in the
  project's directory, watched on a thread that logs each line of its stderr as it comes — under
  `build` or `game`, at the level it was written at, so a compiler's error is an error in the Log — and
  keeps how it ended for the next `onUpdate` (`Project.poll`), which says so in the status line and
  does what follows. Each program is its own process group, and an interrupt goes to the group: a
  build's compilers stop with it, and a Ctrl+C in the editor's terminal reaches the editor alone.
- **The game is kept built while its project is open** (`Project.watcher`): `zig build --watch` over
  what Play runs, `install-<name>-assets` and `game-library` — the manifest and the library — started
  when the project opens and stopped when it closes. Zig watches every input of those steps — the
  game's sources, the engine's, the assets' sources and the registry — and the build itself, which it
  configures again when `build.zig` or a file it reads changes, so nothing the editor lists can go
  stale, and the editor loads what it rebuilds (below). There is no Build command: the watcher is it.
  - **It ends when the build itself cannot be compiled** — Zig 0.17 watches nothing until it is started
    again ("TODO set up fs watching even when build.zig compilation fails") — so the editor says so and
    starts it again once `build.zig`, `build.zig.zon`, `project.zon` or the registry is newer
    (`Project.keepWatching`, once a second). An egg-9 build file of the engine's is not among them: a
    broken one is restarted from by reopening the project.
  - **A compile error leaves it watching**: the error is in the Log, and the game plays on the last
    library that built.
- **Each other build builds what its action needs, of the game's own steps**, into the project's own
  `zig-out` — never `install`, which would also build an editor. Opening a project never built is
  the watcher's steps once. **Run** is the game as its own program: `install-<name>`, then its
  executable started directly — never `zig build run`, so Stop's interrupt reaches the game, which
  shuts down as it does under a terminal's Ctrl+C. **Export** asks for a folder, then runs
  `zig build export --prefix <folder>`: packaged as the project's build packages every export.
- **A build reloads what it changed.** The editor declares `reload_assets`, so its runtime reads the
  game's assets again when a build reinstalls them. `Application.watchAssets` sees the revision move and
  drops what was built from assets — the drawing's map and text quads and map bodies
  (`SceneDrawing2D.forgetBuilt`), the parsed prefabs (`Prefabs.forgetAll`) — and, if the game plays,
  stops and starts it, since a game builds its quads when it starts.
- **Every build of a project runs through `egg9`, the editor's command line** (`src/cli.zig`),
  installed beside it and found from where the editor's executable is at startup (`Project.findCli`):
  the watcher's, Run's, Export's and opening's alike are `egg9 build <project> <steps…>`; New project
  runs `zig build new-project` at egg-9's root, which is no project. A platform that will not say
  where the editor is is logged, and each build is then refused in the status line. `egg9` hands the
  build what the editor's are owed:
  - **The editor's build tools** (`project/tools.zig`): the seven installed beside it, passed as
    `-D<tool>=<path>` before what it is given, since what follows a `--` is a step's own
    (`asset-reg -- …`). A project's build compiles no tools of its own, so a new project's first build
    is the game's own compile, seconds.
  - **For a project naming egg-9 by URL, the editor's egg-9** (`tools.findForkFlag`): its
    `build.zig.zon` read, and `--fork=<egg-9's root>` passed. Built from the commit it names, its game
    library would carry another fingerprint and Play would refuse it. Only then, because Zig refuses a
    `--fork` that matches no package, which a project naming egg-9 by path is — that path is the
    editor's egg-9 already, or the project was made from another checkout and its fingerprint is that
    one's either way.
  - **An end with the editor's**: once its parent is gone — the editor crashed or was force quit, and
    nothing of it is left to interrupt anything — `egg9` interrupts the build as Ctrl+C would
    (`interruptOnOrphaned`, `getppid` watched for a change). `zig build` becomes the build runner it
    starts, so an interrupt reaches the runner; one that reaches nothing leaves `zig build --watch` watching the project for good, and the
    next editor's watcher and it rebuild it in turn, each seeing the other's build as a change. Through
    `egg9` rather than the editor because a crashed process runs no code: what ends the build has to
    outlive the editor.
- **`egg9` is also for a terminal**: `egg9 build <project> [zig build arguments…]` for CI and scripts,
  exiting as the build does. A program of its own rather than the editor run headless: the runtime
  opens every canvas an app declares, so a windowless editor would need the app contract to allow
  none.
- **One build at a time beside the watcher**: Run, Export, New project and Open project are off while
  one runs, and run beside the watcher, which Zig's cache allows; a running game can always be
  stopped. Closing the editor interrupts all three and waits.
- **A project is a directory with a `build.zig` and a `project.zon`** (`Project.isProject`), asked
  once wherever a directory is offered — the command line, the recent list, Open project — and by
  `Project.read`.
- **The projects opened last** are kept in `projects.json` in the editor's settings directory
  (`settings/RecentProjects.zig`, `settings/file.zig`'s `findPath`); a project is remembered when it is
  opened. The scene a project reopens on is the newest recent scene inside its directory. The recent
  list's rule — first, once, the oldest dropped — is written once (`settings/Recent.zig`), for recent
  scenes too.

## The game, from its library (`play/GameLibrary.zig`)

The editor plays the open project's game from its `game-library` (`application.library`,
`build/CLAUDE.md`), installed in the project's `zig-out`, so a change to the game's code needs no new
editor.
`GameLibrary` loads it:

- **from a copy in a directory of its own** (`.loaded/<n>/` beside it, the file's own name, opened
  with `std.DynLib`), since macOS hands back the library it already has open for a path, however the
  file changed. The directory is deleted on unload, and stale ones from a crashed editor at start;
- **refused unless its fingerprint is the editor's** — the same compiler, target, mode and engine
  sources, the editor's made by its own build (`build/CLAUDE.md`) — with both named in the log and the reason in the status line; within one fingerprint,
  Zig's layouts are trusted to match;
- **installed with the editor's error names and log**, so the editor's errors read right in the game
  and the game's lines reach the Log under `game`;
- **unloaded only once play has stopped**: nothing of the library may outlive it.
- **On macOS a closed library stays mapped**: a Zig library has thread-local variables
  (`__thread_vars`), and dyld does not unload an image with them. Each load in a session maps another
  copy — about 4 MB of mostly untouched file pages for the platformer's — until the editor exits; its
  directory is still deleted on unload. Correctness does not depend on unloading: each load is a fresh
  copy at a new path. Ten rebuilds in a row while playing each load and play on, and the game leaves
  nothing allocated; the editor's footprint moves by tens to hundreds of megabytes between samples
  whether or not anything reloads (the GPU driver's), so a footprint is no measure of a reload's cost.

**Reloaded when it is rebuilt** — by the watcher, or by a terminal: the editor looks at the library's time
once a second of the steps' time (`Application.watchGame`, `GameLibraries.loadRebuilt`) and loads the rebuilt one before the running one goes, so one
that cannot be loaded leaves the game as it was. Each build is tried once, so a refused one is not
retried every second. **While the game plays, its code is swapped under its state** when the rebuilt
library lays the state out the same and declares the same canvases, step, device and audio
(`PlaySession.swap`, `application.library`'s `state_layout`): the game goes on where it was on the new
code, its `onReload` run once, and the library it ran on is kept loaded until play stops
(`GameLibraries.retired`), since its state may point into it. Otherwise play starts again on the new
code, and the status line says why. **Restart play** (Ctrl+F5) is the developer's answer to a state
the new code reads differently. The scene, its unsaved edits, the history, the selection and the
panels are never touched.

**What the editor edits is not the game's.** A scene holds the engine's components only
(`engine.scene2d`, `engine.scene3d`, `src/engine/CLAUDE.md`), so editing needs nothing of the game; only Play does. Nor is
there anything to be told about how to show the art: the scale and the filter are the asset's
(`pixels_per_unit`, `filter`), so the editor draws the art as the game does, and it frames the scene
itself (below).

## Play (`play/`)

**Play runs the game on the scene being edited, unsaved edits included** — the game's own code, from
its library, an app hosted the way the runtime runs one alone. Game → Play, or F5 to play and stop,
F6 to pause and resume, F10 to step once while paused. A game that asks to quit (`Request.quit`) is
stopped: what that means is the host's to decide. A game that asks for a capture (`Request.capture`)
has its first canvas written as its viewport shows it: the viewport's target copied after the game
draws (`PlaySession.render`, viewports are made `readable`) and read back before the next frame records
(`PlaySession.finishCapture`), its path the session's own copy (`application.capture.Captures`); a
play stopped first drops it with a warning.

- **`play/play_session.zig` is the session**: the game behind its `GameApi`, paused or stepping, a
  start or stop waiting for the next `onUpdate`, and what the game is lent. **Run-time, not generic
  over the game**: a game loaded as a library is known only at run time, so its canvases are names
  (panels titled "Game: <name>"), and what it declares is checked when play starts — its step must be
  the editor's (`error.TimeStepMismatch`), its device, audio and canvases the host's to lend. A game's failure
  crosses as its error's name, copied into the session when it arrives (`failure`, shown in the status
  line): nothing the session keeps points into the game's library, which may be closed. Its tests play fake games through
  the same api with no library (`Library(Fake).entry()`). **One `?Playing` holds the game and
  everything lent to it** — the served scene, the primary viewport, the extra panels — since they come
  and go together.
- **The game's allocations are the play's** (`Playing.heap`, a `utils.TrackingAllocator` over the
  editor's): not the editor's allocator itself, so what a game forgets to free is counted when it stops
  (`leaked`, a warning in the Log with the count and bytes) and freed with the play, instead of
  staying in the editor for the rest of its run. The game's own struct (`GameApi.allocate`) is the
  editor's, freed after it.
- **The game is handed the editor's versions of what it declared**: `start` takes the editor's own
  `application.Context` — its I/O, device and clipboard — plus its assets, with the maps being
  painted and the scene being edited served as they are, and its canvases as viewports of the editor's
  UI. The game's context is built through `Context.init`, which checks the game was given what it
  declared — in the game's library, from the `application.library.Lent` the session builds, its
  canvases by name.
- **The game starts on the scene being edited, and loads it; the editor serves it the edits
  (`play/ServedScene.zig`).** A game declaring `start_scene` (`src/application/CLAUDE.md`) is handed
  the edited scene's handle — found in the registry by its source file (`RegistryIndex.findBySource`) —
  where under the runtime it is handed its program's. A scene is an asset, so the game loads it as it
  does under the runtime, and the editor's assets answer that handle with the scene's save, taken when
  Play starts, and pass every other scene on to `SourceAssets`, which reads its file. So a scene that
  cannot be saved does not play either, with the save's diagnostics in the status line; a scene the
  registry lacks cannot be started on, and Play says to register it (`error.SceneUnregistered`); and
  a scene the game has no code for is the game's to refuse, its error in the status line. A scene the
  game goes on to while it plays is served the same way, from its file. A game declaring no start
  scene loads whatever it loads, and the edits reach it only if that is the scene open.
- **The game's canvases are viewports (`imgui.Viewport.asCanvas`, `src/imgui/CLAUDE.md`)**: its first
  in the scene view's viewport, where the edit view draws, and each further one in a panel of its own
  while it plays (`Game: <name>`), first opened at the editor's own 640×360 (`panel_size`) and resized
  between frames like the scene view's. The game is rendered only once every canvas has a target. **The
  size is the editor's**: a window's size is the game's *program*'s (`Desc.windows`), which the editor
  never sees.
  - **A panel needs a first size**, or it opens at ImGui's 32×32 minimum. The user's layout file then
    remembers whatever size a panel had, which `first_use_ever` obeys over `panel_size`: a panel opened
    to try something leaves its entry there until it is removed.
- **Pause and step are the session's, not `Hosted`'s** — holding a game still is this host's decision,
  and the runtime never makes it. Paused, a tick calls `Hosted.idle` (edges cleared, no update); a step
  is one `tick`.
- **The game's audio is a bus of the editor's mixer** (`PlaySession.GameBus`), made when play starts,
  under the mixer's root, for a game declaring audio, and lent as a view rooted at it
  (`Audio.viewAt`): everything the game makes and plays is under a bus the editor holds.
  - **Pausing the game pauses its bus** (`setBusPaused`), so its sounds hold where they were and go
    on from there; **a step leaves it paused** — one update, a few milliseconds, which a sound resumed
    for would only click through. A pause the mixer has no room to queue leaves the game as it was, and
    the status line says so.
  - **Stop is `onDeinit`, then the bus destroyed**, taking every voice and bus the game left under it:
    a game that forgets a looping sound is not heard after Stop. A bus the mixer has no room to destroy
    then is kept, with a warning, and destroyed at the top of a later update (`destroyKeptBus`, every
    `onUpdate`, playing or not) — one kept at most, since only an output that stopped calling keeps the
    queue full across two plays' ends, and then nothing is heard.
  - **The game's listener is its bus's** (`setListener` places the view's root's), so a placed voice
    of the game's is heard from the game's camera, and the editor's own sounds — a preview — keep the
    editor's.
  - **A code reload keeps its voices**: the mixer is the editor's, not the library's, so a swap
    (`swap`) leaves the bus and what plays under it alone.
- **The game's gamepads are the editor's.** Their input reaches it as the keys' does
  (`PlaySession.route`): a pad's press while one of its viewports is focused, its releases, sticks and
  connections always — the editor reads no pad, and ImGui's gamepad navigation stays off, so a stick
  moving the game while the inspector has focus takes nothing from the editor. **The pads connected
  before play are replayed to it** as connected, from the editor's own input, since the game's was not
  fed when they came; a button already held is not, as a key is not. **Its motors are lent through
  `PlaySession.LentPads`**, which records each pad the game rumbles and stills them when the game is
  paused and when its play stops, as its bus is.
- **Stop is `onDeinit`.** Ownership is explicit and nothing is global, so there is no state to reset by
  hand. The assets the game loaded are counted (`src/core/CLAUDE.md`), so its atlases going do not take
  the editor's with them. The panels go after the game, which drew into them, and the scene view's
  viewport forgets the game's cursor, and its audio's bus with what it left playing (above).
- **Starting and stopping are applied at the top of `onUpdate`, never where they are asked for.** The
  menu is built in `onRender`, mid-recording; stopping there would destroy the game's renderer while
  the frame being recorded still uses it, since `destroy*` waits only for submitted work. `onUpdate` is
  between frames. A failed `update` stops play at once; a failed `render` asks for a stop at the next
  `onUpdate`.
- **The game reads its own input, routed by `engine.InputState.forwards`** (`PlaySession.route`) as to
  a consumer with the keyboard while one of its viewports is focused and the pointer while that one is
  hovered: key presses and text while focused, button presses and the wheel under the cursor, and
  every release, cursor move and focus change — so keys typed into the inspector never reach it, and a
  key released over a panel still comes up. Not `Gui.captures`: with the scene in a window, ImGui wants
  the keyboard whenever that window has focus, and would keep every key from the game. Each event goes
  to the canvas under the pointer (or the focused one, or the first), about that canvas's id and with
  the cursor in its view (`Viewport.mapEvent`), so `ctx.findCanvas` answers in the game as under the
  runtime. The editor's own window events — its closing, resizing and display scale — are not the
  game's. The routing uses the previous frame's hover and focus, since events arrive before the frame's
  UI is built. Its edges are cleared after every tick, paused or not (`application.Hosted`).
- **Play focuses the viewport window**, so the game has the keyboard at once — choosing Play from the
  menu would otherwise leave the focus wherever it was. The play shortcuts are routed globally so they
  work while the game has the keyboard; the game sees them too, and ignores them.
- **The game draws itself, through its own camera, into its canvases**; overlays and picking are off
  while it plays, and clicks are the game's. The panels stay editable on the authored scene, but every
  command that edits it is off (commands, below); edits apply at the next Play.
- **Limits.** What plays unsaved is the scene's components, the painted tiles and the edited animators;
  any other asset edit
  reaches play after a build, since the game loads built artifacts. Two `Renderer2D`s are live while
  playing, each with full-size scene images per frame in flight (roughly 150 MB extra at 2560×1600 and
  three frames), held until the frames using them finish once Stop destroys the game's renderer.
  Detaching the view to the editor's camera during play is not built. A
  cursor the game captures is hidden over its viewport, not locked.

## The document (`document/`)

- **One document type per kind of scene, from one file** (`document.zig`'s `Document(format)`, by
  `asset.scene.Format`): what every kind has — the scene, its selection, history, collections,
  clipboard, tags, parents, fitted bodies (`authoring`), opening, saving and reverting — is written
  once in `document.zig`, which names no kind. What only one kind has is its **part** (`parts`, of
  type `Parts2D` or `Parts3D`, chosen by the format): `Parts2D` holds prefab instances (`resolved`,
  `prefabs`, `resolution`), the document's role — a scene, or a prefab's file (`Role`) — the tilemaps
  painted and the stroke, and the animators edited, with the steps only they take; `Parts3D` what a 3D
  scene's save refuses, its refit and where a copy lands. So a 3D path reaching for a 2D field is a
  compile error, not a branch that does nothing. What the view and the panels read is `drawn()`:
  `resolved` in 2D, the scene itself in 3D. Not a runtime union inside one document, whose every 2D
  feature would be an arm a 3D scene must refuse at run time; nor a 3D document of its own, a second
  undo, selection and clipboard.
  - **The document asks its part at fixed points, and both parts answer every question**: what is
    drawn and its refresh, an entity refused before it is added, the save — a prefab's by its rules, a
    scene's refused by the kind's checks, then what the kind keeps beside the scene — a revert, the
    refit, what the history diffs, a stroke ended; and the questions about prefab instances
    (`isInstanceEntity`, `findOwn`, `ensureOwn`, `removeOwn`, `isFromPrefab`, `isOverride`), which a 3D
    part answers as a scene with no prefabs. A hook one part lacks is a compile error at the document's
    call. Prefabs in a 3D scene are then `Parts3D`'s to answer, with no change to the panels.
  - **A part takes what it works on as arguments** — the scene, the history, the authoring — never the
    document: one that took the document would make the two types define each other and could reach
    anything the document holds. What a part keeps of its own is set at init (the registry index, the
    status), as any part's pointer is.
  - **A 3D save refuses what a 3D load would** (`engine.scene3d.check`, `Parts3D.refuseSaving`): beside
    the tags, transforms and parents every kind checks, a starting camera that is no camera, two suns, a
    turn that is not unit length.

- **It edits the scene *source* file and saves back to it.** Loading the built artifact through
  `Assets` would edit a copy in the build cache; the next `zig build` turns the saved source into the
  artifact the game loads.
- **The application holds a document of the open scene's kind** (`Application.Opened`, a pointer per
  kind, tagged by `asset.scene.Format`): opening a scene reads its file's kind (`asset.scene.readFormat`)
  and opens it in the document if the kind is the same — keeping a 2D scene's painted maps and edited
  animators — or makes a document of the other kind, whole, before the old one goes, with the editor's
  references (`owned`) and the drawing's caches made again through it (`replaceDocument`). Each document
  is on the heap, so nothing points into a union that changes kind. **A scene is opened at the top of
  the frame after it is asked for** (`openScene` records it, `applySceneChange` opens it, beside
  `applyPrefabChange`): the frame reads its document once, before the menus and panels that ask, and
  one of the other kind frees that document — opened where it is asked, the rest of the frame drew a
  freed one. The panels, the commands, the menus and the palette are handed the document in front by
  its kind (`inline else => |document, format|`).
  File → New 3D scene makes one; a prefab is a 2D scene's, edited over one.
- **Which scene is the document's (`Document.scene_path`), not the build's.** The editor starts on the
  scene opened last, while its file is there, or the project's first scene (`project.zon`'s
  `first_scene`), and opens any other: File → Open scene lists the registry's scenes, File → Recent scenes
  the project's among the last eight opened in any project (`Settings.findScenesIn`,
  `settings/Settings.zig`, beside the layout), and a scene double-clicked in the Assets panel opens.
  Opening asks first while there are unsaved edits — the confirm dialog holds the path — resets the
  history and the selection, which were about the old scene, keeps the painted maps and the edited
  animators, which are theirs, and frames the view afresh. A file that cannot be read leaves everything as it was,
  the reason in the status line and the edits still unsaved. Not while the game plays.
- **Saves are atomic** (`utils.file.writeAtomically`): the scene, its editor file (fitted bodies,
  below), every painted map and every edited animator are written to a
  temporary file beside the source, synced and renamed over it, so a crash or a full disk mid-save
  never leaves a level half written. Across files it is one file at a time: a map that fails to save
  after the scene did is named in the status line.
- **A save refuses a scene the build or a game's load would**: tags two entities share (each named in
  the log with every entity using it, `engine.scene.findTagConflicts`), an untagged entity, one without
  a transform, and a parent naming nothing or a cycle. An empty tag fails the save itself
  (`error.TagEmpty`, `engine.scene.storage`).
- **An unchanged save is byte-identical to the file**: the scene writer is deterministic and the
  committed scenes are in its output form, so changing one tint and saving diffs exactly that line.
- **The scene is the single source of truth, redrawn every frame.** The inspector writes straight into
  the `scene2d.Scene2D`'s entities and the viewport resolves each one afresh, so an edit is on screen the
  frame it is made and there is no second copy to keep in step. Resolution failures (a sprite name the
  atlas lacks) skip that entity and show the error under the inspector rather than failing the frame.

### Undo by diffing (`document/history.zig`)

Every change can be undone — Edit → Undo/Redo, Ctrl+Z, Ctrl+Shift+Z or Ctrl+Y (Cmd on a Mac).

- **Changes are found by diffing the scene, not reported by whoever made them.** A session snapshots
  the whole scene and, on commit, records every entity that was created, destroyed or edited as one
  command of before/after `Scene.Entity` values — and the scene's settings before and after, when
  they changed. Nothing that edits the scene has to remember the
  history — the inspector, New, Duplicate, Delete, and every editing feature that comes later are
  undoable by being edits. The cost is a copy and a compare of every entity per gesture, which an
  editor-sized scene affords many times a frame. The alternative, each action recording itself, is the
  kind of bookkeeping that is forgotten exactly once per new feature.
- **Tile strokes are the exception: reported, not diffed.** A map's cells live outside the scene
  (`TileEdits`), and copying every map each gesture to diff it would be the one cost that grows with
  the level. The brush knows when a stroke starts and ends, so it hands over the cells before and
  after (`History.recordTiles`) and they join the open session — a stroke is one step, and one that
  also moved an entity is still one. Undo and redo write them back through `TileEdits.setCells`.
- **Animators are diffed, as the scene is.** An animator being edited lives outside the scene
  (`AnimatorEdits`), but it is a few kilobytes, nothing like a map's cells: a session snapshots each
  one and a commit compares it (`History.Subject`, what a session diffs), so an inspector edit to one
  is undone, redone and counted unsaved with nothing reporting it. One read during a session is in no
  snapshot, being no change, so the document reads them before the frame's session begins
  (`Parts2D.seedAnimators`).
- **So is the editor file** (`Authoring`, fitted bodies below), a fourth thing a session snapshots and a
  commit compares beside the entities, the settings and the collections — a prefab's document's too.
- **A session is a gesture**: opened as the frame's UI starts, committed once no widget is held
  (`ig.isAnyItemActive`) and no gizmo handle is (`imgui.gizmo.isUsing`), so dragging a value for two
  seconds is one step back. A session that changed nothing records nothing — compared by
  `engine.scene.storage.eql`, since an unchanged name with a different undefined tail is no change. Its
  test pokes the tail by hand: Debug fills `undefined` with one pattern, so two equal names would
  otherwise agree byte for byte anyway.
- **Undo restores under the same uuid**: a value becomes `replace`, a missing entity `put`, `null`
  `destroy`. An entity brought back by undo returns to its place: a scene is kept in uuid order
  (`src/engine/CLAUDE.md`), which is stable and the file's.
- **"Unsaved" is a position in the history, not a flag** — undoing back to the save point makes the
  scene clean again, past it dirty. A save commits the open gesture first, so the save point includes
  it. A revert or an opened scene starts a new history: undoing into edits made against the discarded
  scene would apply them to one they were not made against. The 256 newest steps are kept.

### Selection, clipboard, tags, parents

**What is every kind's is generic over the scene's store**: the history (`History(Scene)`), the
selection's pruning, the clipboard, tags, parents and collections take the store's type —
`scene2d.Scene2D` or `scene3d.Scene3D` — as the engine's tag rules and `Hierarchy` do, so a 3D scene is
undone, copied, tagged and reparented by the same code as a 2D one.

- **Several entities can be selected (`document/Selection.zig`)**: an ordered set plus a *primary* —
  the last picked — which the inspector shows and outlines more heavily. In the Hierarchy a click
  selects one, Ctrl (Cmd) toggles one and Shift selects the range from the anchor, which stays put so
  the range can be extended again; in the viewport Shift adds and Ctrl/Cmd toggles, and a left drag
  past ImGui's threshold draws a box selecting every entity whose drawn center it holds (any modifier
  adds to what was selected). A click on empty space clears. The selection is pruned of whatever the
  scene lost — a revert, a cut, an undo of a paste.
- **Copy, cut and paste carry a scene file (`document/clipboard.zig`)** — the selected entities and
  their descendants saved in the scene format, put on the system clipboard as text. So a copy survives
  a trip through a text editor, pastes into another scene or another run of the editor, and is checked
  on the way in by the parser that loads a level: text that is not a scene is refused with the
  parser's own error, in the status bar. Not a private clipboard of `Entity` values, which would do none of that.
  - **Pasted entities are copies**: fresh uuids (`Scene.insertCopies`), with references among the
    pasted entities following them and references to anything else kept. Pasting twice gives two sets.
  - **Copies land beside their originals** (`Document.copy_offset`, the part's: half a unit right and down in 2D, along x and z in 3D) and
    become the selection, so a paste is seen rather than hidden exactly on top, and can be dragged away
    at once.
  - **Duplicate is copy-and-paste that leaves the clipboard alone** — the same fragment, never handed
    to the system — so duplicating does not destroy something copied from another program.
  - Each is one undo step, by being an edit.
- **Tags stay one entity's each (`document/tags.zig`).** A tag is what the build makes a constant of, and
  every entity of a scene has one (`engine.scene.findUntagged`), so every way the editor adds an entity
  takes a free one: a drop the asset's name, New `entity`, a paste or a duplicate its original's,
  numbered past what is taken from the tag's stem (`crate_2`'s copy is `crate_5` when `crate_3` and
  `crate_4` exist), cut to fit without splitting a character — a name longer than a tag is cut and numbered only once
  the cut is taken. Tagging what a person adds is editing
  behavior, so it is the editor's; whose a tag is, is the engine's question
  (`engine.scene.findTagOwner`), asked by `tags.free` and the inspector alike.
  - **The inspector edits a tag on the primary only** — never carried across a selection — and flags
    one another entity has, or an empty one, rather than refusing it as it is typed, which would stop
    a tag being cleared and retyped.
- **Parents (`document/parenting.zig`)**: a child's transform is relative to its parent
  (`src/engine/CLAUDE.md`), so the editor works in two spaces. What is drawn, picked, outlined, framed,
  painted and dragged is in the world, through `Document.hierarchy` — the engine's `scene.Hierarchy` of
  `resolved`, rebuilt with it each frame, a broken parent drawn as a root. What is written is each
  entity's own transform.
  - **A child goes where its parent goes**: copy, cut, duplicate and delete take each selected
    entity's descendants (`collectWithDescendants`). A pasted copy whose parent was copied with it is
    its copy's child (`insertCopies`' remap); one whose parent stayed behind lands beside its original
    under the same parent; one whose parent the scene lacks — pasted from another scene — becomes a
    root. The paste offset is in the world, applied to the fragment's roots only (`settleCopies`).
  - **Reparenting keeps each entity where it is on screen** (`Document.reparent`), rewriting its
    transform relative to the new parent, and refuses a cycle. It is reached through the inspector's
    Parent picker, a Hierarchy drag and "Move to the top" — never by editing the uuid as a field, which
    would leave the child jumping to its offset from the new parent, so `parent` is not a component
    header and not in "Add component".
  - **New entity is placed at the center of the view**, so it is seen; New child at its parent's
    origin.

### Collections (`document/Collections.zig`)

**A scene's collections are the document's, kept beside its scene** — named, ordered lists of its
entities, from the file the scene's registry entry names (`asset.Collections`,
`src/assets/CLAUDE.md`). Not the scene's: the runtime never asks what collection an entity is in, so
the scene file holds none of it, and keeping the lists in step with the scene is the editor's work.

- **Read with the scene and saved after it** (`Document.init`, `open`, `revert`, `save`). What the
  file lists that the scene lacks — an entity deleted elsewhere — is dropped with a warning on
  opening, so the next save writes lists the build accepts; so is a name that is no identifier, taken,
  or an entity listed twice. The first save of a scene with collections writes
  `<stem>.collections.json` beside it and records it in the scene's registry entry, through the
  registry's one write path (`registering.setSceneCollections`). Saved one file after the other, a
  crash between them leaves a list naming what the saved scene may lack: the build names it, and the
  next open drops it. A prefab document has none.
- **A third thing the history diffs**, beside the entities and the settings: a session snapshots
  them (`Collections.clone`) and a commit compares (`eql`), so every edit to them — from the Scene
  panel, the menus, a deletion — is undone, redone and counted unsaved like any other, with nothing
  reporting itself. `Document.beginEdit`/`commitEdit` are the session over both.
- **Kept in step with the scene**: deleting or cutting an entity takes it out of every list; a
  duplicate joins its original's collections right after it (`clipboard.paste` hands back each copy
  with the original it copies); a paste joins none, since the clipboard's entities may be another
  scene's. An instance's inner entities and override entries are listed by none.
- **The UI**: Edit → Add to collection ▸ and Remove from collection ▸ (`ui/collection_menus.zig`,
  also in the Hierarchy's menu), each collection chosen adding or taking out the selection, and
  New… (`new_collection`, through the naming dialog) making one of it; the Scene panel's Collections
  section, each collection renamed, removed, its members moved up or down or taken out; and a selected
  entity's collections under its name in the inspector. A name is checked as a Zig identifier, which
  the generated array needs.

### Prefab instances (`document/instances.zig`)

**Prefab instances are edited as authored and drawn whole.** The document keeps two scenes: `scene`,
as authored — an instance is its prefab, its place and its overrides — which is what is edited, saved,
diffed for undo and copied; and `resolved`, every instance made whole by the engine's own resolution
(`engine.scene2d.resolveInstances`, the same call a game's load makes), rebuilt each frame before any
panel reads it, never edited, never saved. One rule and one resolution, so the editor shows what the
game will load. Prefabs are loaded once through the editor's assets — from their source files
(`SourceAssets`, below) — and kept parsed in the engine's cache (`engine.scene2d.Prefabs`); one that fails
to load is logged once, and its instances drawn as their own components (`.keep_own`, where a game's
load uses `.fail`). `instances.zig` keeps what is the editor's: overriding and reverting a component.

- **An instance's entities are edited like the instance** — the entities its prefab's entities make
  under it, nested prefabs' too (`src/engine/CLAUDE.md`, `scene/`). They are in `resolved` only, under
  uuids derived from the instance, and the resolution's origins (`Parts2D.resolution`) say what their
  prefabs give each. Each entity's **own** components are on an authored entity of the scene
  (`instances.findOwn`): the entity itself, or, for an instance's entity, its **override entry**, made
  the first time one of its components is overridden or added to, and removed once it overrides
  nothing. Overrides, Revert, Apply, "Add component" and the gizmo all go through it, so an instance's
  light is recolored or moved as the instance is.
  - **Its place in the tree is its prefab's**: Delete, Cut, Copy, Duplicate, Rename, New child, Move to
    the top, a drag of its row and a drop onto it are refused for one (`Document.hasInstanceEntitySelected`,
    `refuseInstanceEntity`), named in the Hierarchy by its prefab entity's name, in the instance color.
  - **A click takes the whole first**: the outermost instance, then, clicked again, the entity under it
    (`Document.findPicked`); a box selects instances, once each.
  - **Override entries go where their instance goes** — copied, duplicated and deleted with it
    (`instances.appendEntriesOf`) — and are never selected, listed or moved: paste leaves them out of
    the selection and out of its offset, since an entry's transform is its entity's, relative to where
    the prefab hangs it.
  - **Apply offers each prefab on the entity's way down** (`Parts2D.findApplyTargets`): "Apply to lamp"
    writes an override entry into the lamp over its torch's flame, "Apply to torch" the flame itself in
    the torch — where each prefab defines the entity. A path's elements are `PrefabEntityUuid`s; a
    prefab document keys the same entities as `EntityUuid`s, and `as` is where one is read as the
    other.

- **Rebuilt every frame rather than patched**: a scene of a few hundred entities is a few hundred
  plain copies, and a cache would have to know every way the scene and the prefabs change.
- **Placed from the Assets panel's Prefabs**, dropped as `{ transform, prefab }`, tagged after the
  prefab (`tags.free`). A duplicate or a paste keeps its prefab.
- **The inspector shows what the prefabs give under "From <prefab>"**, read-only, each with
  "Override", which copies it into the entity's own (whole: `scene2d.resolve`'s rule); an own component
  the prefabs also give carries "Revert to prefab" and an Apply per prefab. Only while every selected
  entity has prefabs giving it values; "Edit prefab" there opens the one defining the primary. "Add
  component" offers neither `prefab` — an instance is made by placing — nor what the prefab gives,
  which is "Override". The `prefab` field is a registry picker.
- **An override is applied to its prefab** ("Apply to <prefab>", beside "Revert to prefab", with one
  entity selected; `Parts2D.applyToPrefab`), so every instance without an override of its own
  follows at once and in play, prefabs being served from source. What is written is checked by the
  rules a prefab's load applies (`engine.scene2d.parsePrefab`). **The file is not the history's**, which
  diffs the scene alone: an undo is the scene's, as for Save as prefab below.
- **A selection is saved as a prefab** (Edit → Save as prefab, or the Hierarchy's menu;
  `Application.saveAsPrefab`): one entity, not already an instance — that would be a variant — and
  everything under it, named in a dialog (`ui/Naming.zig`), so it looks the same and now follows the
  prefab. The dialog says how many entities become the prefab's (`Document.countEntitiesUnder`, as the
  save counts them): code naming them by the scene's names names them through the prefab from then
  on. The scene's change is one undo step; the file and its registry entry stay.
- **File → New prefab makes one from nothing** (also the Assets panel's right-click): named in the
  dialog, `prefabs/<name>.json` written holding a root alone, registered, and opened to edit as Edit
  prefab opens one (`Application.createPrefab`) — its root takes components in the Inspector, New
  entity puts entities under it. Not a scene's alone: made while another prefab is open, that one's
  unsaved edits are asked about first, as for Edit prefab.
- **A prefab is edited over its scene** (Edit prefab: a double-click on it in the Assets panel, its
  context menu, or the button under "From <prefab>"): its file opened as a document of its own
  (`Parts2D.role`, `Application.prefab_document`), its root drawn, framed and picked at the world's
  origin, which only `resolved` holds, its entities under it, and saved to the prefab's file by a prefab's rules
  (`Parts2D.writePrefab`, the same write Apply makes). **The scene stays open behind it**, its unsaved edits,
  selection and undo as they were and its camera put back on Back; `Application.editing` is the
  document in front, which the panels, the commands, the palette and the frame's history are about,
  and what is the project's — the view's tile edits, `owned`, play — stays the scene's.
  - **Opening and leaving happen between history sessions** (`applyPrefabChange`, at the top of
    `onRender`), so a frame's session begins and commits on one document. Leaving forgets the prefab
    in the scene's cache, so its instances show the file as saved; with unsaved prefab edits, Back
    and opening another prefab ask first (`Confirm.leave_prefab`, `.open_prefab`), and closing asks
    once for everything open and saves both (`saveAll`).
  - **A prefab is entities under one root with no place, so its document keeps that**: an entity
    added, pasted or dropped is one of the prefab's, under the root when it names no parent
    (`Document.add`, `findPrefabRoot`); a prefab dropped in is a nested instance, refused when it
    would include the prefab itself (`engine.scene2d.includesPrefab`); the root is the prefab — never
    copied, deleted, renamed or moved — and nothing moves beside it, so Move to the top, Save as
    prefab, New 2D or 3D scene, Play, the brush and the project commands are a scene's alone
    (`Spec.only_scene`, below) and the Parent picker offers no "None". Opening another scene or
    project waits for Back. Instances do not follow while the prefab is unsaved: the scene is behind
    it, unseen.
- **Not built:** variants (a prefab whose root is another's instance), and structural overrides — an
  entity added, removed or moved in one instance.

## Assets

- **Names come from the registry (`assets/RegistryIndex.zig`)**, read from the open project's source
  registry (`Project.Paths.registry_path`) when it opens, after the editor registers something, and whenever the
  file changes — its modification time looked at once a second (`Application.watchRegistry`), so an
  asset added with `asset-reg` while the editor runs is listed at once. Reread in place: everything
  holds a pointer to the one field. The manifest a build installs maps uuids to files and knows no
  names. No registry, no names — a warning, and uuids where names would be.
  - **Every string is copied out of the registry's bytes**, which are freed once parsed: `std.json`'s
    leaky parse leaves a string pointing into its input wherever it can, and a source path read from a
    freed buffer is a `FileNotFound` for every tilemap. The test parses from a buffer it frees first.
- **The editor holds a reference to each atlas, tilemap and font it draws** (through an
  `engine.AssetSet`), and decides whether to load by what it holds, not by whether the asset is loaded.
  Loads are counted (`src/core/CLAUDE.md`): a tilemap a hosted game loaded is gone when the game unloads
  it, so "already loaded" is never the editor's to rely on. The game's registry is the editor's too, so
  the editor draws with the game's own atlases at the game's own scale.
- **Scenes, prefabs and animators are served from their source files (`assets/SourceAssets.zig`)**:
  an `Assets` over the runtime's whose scene, prefab and animator entries read the file the registry
  names, and pass everything else on — what the document draws with and the game it plays loads through. A scene's, a
  prefab's and an animator's artifact is its source copied verbatim (`build/CLAUDE.md`), so reading the
  source gives the same bytes without a build: a scene or an animator made new, or a prefab just saved,
  is drawn, resolved and played at once. Textures, atlases and fonts are built — a page uploaded, a font baked — and still come from the
  runtime's manager, so a new one is drawn after the next build. Loads are counted here as the manager
  counts them. `engine.scene2d.Prefabs.forget` drops a prefab the editor has just written.
- **What the editor registers goes through the registry tool's one write path** (`registry_ops`,
  `src/tools/asset_registry/CLAUDE.md`) — the same calls `asset-reg -- add` makes, built for the app's
  target — so a name is checked and a uuid minted exactly as the command line does. A failure is a
  sentence in the status line, never the end of the editor.
- **A rig double-clicked in the Assets panel opens in the Rig tab** (the rig document, below), and
  Rig → New rig makes one; both are also on its context menu and the panel's right-click.
- **File → New 2D scene and New 3D scene** each write an empty `scenes/<name>.json` of their kind
  beside the registry's others, register it and open it (asking first over unsaved edits); a file already there is refused. New prefab is the
  same for a prefab (Prefab instances, above), and New animator for an animator (Animators, above). The
  Assets panel offers the four on a right-click in its list.
- **Import: the Assets panel's Unregistered** lists the files under the registry's directory that no
  entry names (`assets/unregistered.zig`) — not an atlas's page or its normal map, which the atlas
  reaches, nor a model's buffers and images, which a mesh's model names (`asset.gltf.findExternalFiles`,
  the build's own reading), nor a file no kind fits (a license, a note) — each with the kind its extension and, for JSON,
  its directory suggest — a JSON file whose `"format"` is a rig's or a rig clip's is one, wherever it
  sits; a `.wav` or an `.ogg` is a sound, built by the next build and then a source's to
  play. One chosen opens a form (`panels/MetaDataForm.zig`): its kind, a name (empty
  takes the one derived from the file) and the kind's metadata, each field by its type, as `asset-reg --
  add` takes them as flags — enums, bools, numbers, strings and optional strings, a compile error for
  any other type, so a new field cannot be left out. Not the inspector's reflection, which refuses the
  slices metadata holds strings in. **An image registered as a texture is suggested as sRGB**
  (`MetaDataForm.resetFor`): a picked PNG or JPEG is color art, which declared linear — the format's
  default, right for data — draws washed out; linear stays a click away for a normal map or a mask. The
  form, not the format, makes the suggestion: the command line keeps the default and echoes it
  (`src/tools/asset_registry/CLAUDE.md`). Register goes through the one write path; scenes, prefabs,
  tilemaps and animators are used at once, and textures, atlases, fonts, shaders and meshes after the next build, which the
  form says. Scanned when the panel opens, on request and after a registration, never each frame.
- **The Assets panel (`panels/AssetBrowser.zig`) lists the game's scenes, atlases, textures, tilemaps,
  prefabs, fonts, animators, meshes, collision meshes and sounds** from the registry, and an atlas's sprites as thumbnails, filtered by
  name, at a size the slider sets, or a texture chosen, as large as the panel allows with its size. A
  scene double-clicked opens. The panel loads an atlas or a texture the first time it is shown, through
  the editor's `AssetSet`, so the editor holds one reference per atlas and texture it has shown. A
  texture that cannot be loaded — not built yet, or not decodable — says why and is tried again only
  once the assets reload (`AssetBrowser.loadTexture`), as a refused backdrop is.
  - **A sound is heard from its row** (`panels/SoundPreview.zig`): a Play button before its name plays it
    once through the editor's own mixer — Stop while it plays — loaded through the editor's `AssetSet`,
    as a texture shown is, so the editor holds a reference to each sound it has played. One plays at a
    time. It plays on a bus of the preview's under the mixer's root, made the first time something
    plays, never the bus a played game is lent: pausing or stopping the game, which pauses or
    destroys that bus, leaves a preview playing, and closing the project destroys the preview's bus
    with the panel. A press that cannot play or stop — a sound not built yet, the mixer's queue full —
    says why under its row until one succeeds; out of memory fails the frame, as anywhere. **Headless,
    or with no output device, it plays silently**, ending when it would, through the runtime's silent
    output (`src/runtime/CLAUDE.md`); a device that stops calling mid-run holds it, showing Stop until
    it is stopped (`src/mixer/CLAUDE.md`).
  - **Its assets are dragged, not clicked into place**: a sprite, a texture, a tilemap, a prefab or a
    font dropped on the viewport becomes an entity under the cursor — a texture, a sprite of the whole
    texture — (snapped to the grid while snapping is on), named
    after what was dropped, at depth 0 — in front, where it is seen — and selected; dropped on a
    Hierarchy row, a new child of it; dropped on a field of its kind in the inspector, it sets that
    field. Either is one undo step, by being an edit. `Document.addAsset` is the one way an entity is
    made from a dropped asset, and `payload_kinds.acceptAsset` the one reading of the drop. An animator
    makes no entity alone, so it is dropped on an Animation's Animator only, and a sound on a source's
    Sound only.
  - **A dropped tilemap gets both its components** — the renderer's `Tilemap` and physics'
    `TilemapCollider` — naming the one map: a map is usually both, and taking the collider off scenery
    is one click. A map's cell size is the map file's (`cell_size`), like an atlas's
    `pixels_per_unit`, since both components need it; editing it from the inspector, with undo, would
    be a feature of its own.
  - **A drag carries a value (`imgui.payload`, the kinds in `ui/payload_kinds.zig`)** — the `SpriteRef`
    or the handle — copied by ImGui when the drag starts, never a pointer into the panel. It is read
    back by copying out of ImGui's buffer, not by pointing into it: the buffer has no alignment promise
    and a `SpriteRef` holds a `u128` (`src/imgui/CLAUDE.md`).

## The viewport and the 2D edit view (`scene_view2d/`)

- **The scene is in a dockable window, the viewport (`imgui.Viewport`, `src/imgui/`)**: an offscreen
  target the size of the window, which the edit view (and the playing game) renders into and the
  window shows with `Gui.imageRef`. The UI is the only thing drawing to the surface, so
  `Gui.Desc.clear_color` clears it.
  - **Every mapping goes through the image's rectangle and the target's size** (`Viewport.toPixel` /
    `toScreen`), never the framebuffer scale alone: while a resize settles, the image is the old target
    stretched, and only rectangle-and-size keeps a click on what it hits.
  - **The target follows the window once its size has held for six frames** (`Viewport.Resize`). Each
    recreate allocates every image remade — the target, and the renderer's scene images (color,
    depth, the unlit mask), its light image and its bloom chain — the old ones held until the frames
    using them finish, so following a splitter drag frame by frame would allocate and free them all
    every frame; the old image stretches meanwhile. The recreate happens in `onUpdate`, between
    frames, because a frame takes the target once and draws into it all the way through.
  - **Overlays draw on the viewport window's draw list**, while the window is current, so they are
    clipped to it; the scene's quads are submitted there too.
- **The scene is drawn, outlined and picked through `scene_view2d/SceneDrawing2D.zig`** — the editor's, not
  the engine's: it interprets the scene a second time, beside the game's own, which is a tool's job and
  not a game's. Each kind is walked in uuid order, as the game walks it. Which of two things at one depth
  is on top is the renderer's key (`Quad.sort_order`, a tilemap's tiles the backdrop) and then that
  order, so the edit view stacks equal-depth things as Play does.
  - **Each drawn map's quads, each colliding map's bodies and each text's glyph quads are cached per
    entity** and rebuilt only when that component or its world placement changes, or the map's revision,
    so a bad tileset name is reported once (in the inspector) rather than logged every frame. A string
    being typed rebuilds per keystroke, a few dozen quads. A sprite is resolved afresh each frame, but
    one that fails keeps its failure (`SceneDrawing2D.refused`) until its sprite or animation changes or
    the assets reload, for the same reason: the engine logs a name its atlas lacks each time it is
    asked. The caches are pruned with their entities.
  - **Every collider is outlined through its shape's own outline** (`physics2d.Placed.outline`), as a
    game's debug view draws it, but on the UI's draw list so it stays a hairline at any zoom; a
    `TilemapCollider`'s merged rectangles are outlined like any body.
- **Picking is against the drawn rectangle, ranked as the renderer stacks** (`SceneDrawing2D.pick`,
  `Topmost`): nearest `z`, then the higher `sort_order`, then the later-drawn. Every entity is drawn,
  not every one collides, so colliders are the wrong thing to click. Smallest `z` is what is on top,
  since the renderer draws farthest first; a crate standing on the ground is picked over it at the same
  depth. A tilemap, a text and a shape are picked anywhere in the rectangle they cover, gaps included —
  a circle by its square, an outline by its hole: each is one entity, and selecting it by its gaps
  would be a hunt for a tile or a stroke. A click in the viewport goes through the image to a target
  pixel, then `Orthographic.pixelToWorld`; outlines go the other way through `worldToPixel` and the
  image.
- **The editor opens framed on the scene** (`scene_view2d/framing.zig`): once the viewport has a size and
  the first draw has loaded what the bounds need, the view is centered on everything the scene draws
  (`engine.scene2d.measureDrawnBounds`, over the scene as drawn) and zoomed until it fills the view with a
  quarter's margin. The scene, not a game's starting zoom, which describes the game's camera and leaves
  an off-center level half out of view. An empty scene opens at `SceneView2D.default_scale`, which the
  zoom range is relative to. F frames the selection the same way, but only ever zooms out.
- **The camera is the viewport's**, a `Camera` the editor makes orthographic and uses only through
  the union's methods, so the view, picking, framing, the gizmo and the cameras' frames ask what any
  kind can answer: the wheel zooms about the cursor (`PanZoom2D`'s pivot), a middle- or
  right-button drag carries the view with the cursor (`PanZoom2D.drag`), the arrow keys pan while the
  viewport window has the keyboard, a left click picks. Not WASD: W, E and R choose the gizmo's
  handles, as in every editor that has them. Read from ImGui's own state while the window is current —
  hovered, focused — rather than gated on `Gui.wantsMouse`, which is always true over a window.
  Dragging a window's body does not move it (`config_windows_move_from_title_bar_only`): a drag in the
  viewport is the scene's.

### The 3D view (`scene_view3d/`)

- **A 3D scene is drawn as its game draws it, through a `Renderer3D` of the view's own**
  (`SceneView3D`), into the same viewport: every mesh and light drawn for the frame alone
  (`SceneDrawing3D`, `Renderer3D.drawMesh`/`drawLight`) from the scene as authored, each where its
  hierarchy places it, on a renderer group that holds only how it looks — the scene's environment and
  clear color. Nothing is kept of what was drawn, as in 2D: an edit shows the frame it is made. A mesh
  that cannot be drawn is refused once, until its entity names another or the assets reload. **Nothing
  is waited for**: a mesh, and a collider's collision mesh, is started loading the first frame it is
  named and drawn from the frame its load is done (`SceneDrawing3D.isLoaded`), because a frame waiting
  on a load holds the whole window — AppKit gets no turn, and the editor hangs blank until every mesh
  of a large scene is loaded. **Unlit**
  (the toolbar's Lighting off) is a white ambient and no light, the rest of the environment kept. A
  second sun is not drawn; a save refuses the scene and says why.
- **Overlays are hairlines on the viewport window's draw list** (`overlays.zig`), each world segment
  projected through the camera and cut where it passes the near plane — a line half behind the eye is
  drawn from where it comes into view, never thrown across the screen: the ground grid on y = 0 round
  the point below the eye, its lines the snapping step doubled until about thirty-two span the eye's
  height (`findGridGap`), the lines through the origin red along x and blue along z; each camera's view
  as a short frustum — the starting camera's stronger; each light's handle, a disc of its color, and a
  sun's way as a short line along it; each source's handle, a blue disc, and its reach
  (`SceneDrawing3D.SourceReach`) — `min_distance` and `max_distance` each a level ring round it,
  always, and while it is selected the whole spheres, their two upright great circles added. Rings
  alone unselected, because two spheres per source drawn flat over the scene turn a level of ambience
  into a web of lines, where a level ring reads as how far across the ground it carries; and each
  selected entity's box — its mesh's bounds as placed, or a
  small box round an entity with none — the primary's heavier.
- **The view is moved as in other 3D tools**: the right button held flies it (`engine.camera.Fly3D`,
  its intent built from ImGui's keys) — W, A, S, D along the view, Q and E down and up — and, while it
  does, those keys are the view's: only a chord with Ctrl or Cmd reaches a command (`Commands.readKeys`),
  so W does not pick the move handles mid-flight. Alt and the left button orbit, the middle button
  slides, the wheel dollies — `engine.camera.Orbit3D`, about the center of what was last framed, or
  the point ahead as deep as the middle of what the scene places, kept ahead of the view. A gesture is the press that began it over the viewport until its button is up.
- **Every body's collider is outlined through the view's renderer** (`SceneDrawing3D.drawColliders`,
  `Renderer3D.drawLines`), where the game's body would be (`physics3d.BodyDesc.placeAt`,
  `Placed.outline`, what the debug view traces), a selected entity's in its own color, a point and a
  half wide — and hidden behind what is nearer, unlike the overlays: a level's colliders crossing each
  other on a flat draw list read as nothing. A collision mesh is loaded through the editor's `AssetSet`,
  one that cannot be refused once, as a mesh is. C toggles them in either view (`ViewOptions`).
- **A click picks by triangles, not boxes** (`picking.zig`): first a light's, a camera's or a source's handle within
  its radius on screen — the nearest the eye — since each is a point nothing else lets a click reach;
  else the mesh whose triangles the ray through the cursor meets nearest the eye, the ray carried into
  each mesh's own space by its inverse placement, direction and all, so a distance there is one along
  the ray. By boxes, a ground would swallow every click beside what stands on it, and a stretched or
  turned mesh would be picked where its box is, not where it is drawn. **The triangles are loaded
  through the assets** (`MeshTriangles`, `engine.Assets.loadMeshTriangles`, the mesh's surface in memory
  beside the one drawn) the first time a click is tested against them, held until the assets reload or
  another project opens — given back then, so the next root can be served; a mesh not built is passed
  over, said once. Not a GPU pass drawing ids to read one pixel back, which would be an
  editor's pass in the renderer, or a second renderer of the editor's. A drag boxes every entity whose
  box's center is inside; Shift adds, Ctrl or Cmd toggles, a click on nothing clears. What is picked
  becomes what the view orbits.
- **A body is inspected by reflection** — its shape a union, a collision mesh a registry picker
  (`payload_kinds.collision_mesh`, dropped from the Assets panel's Collision meshes), a collider's turn
  in degrees as a transform's is.
- **A mesh is placed by dragging it from the Assets panel's Meshes** (`payload_kinds.mesh`): dropped in
  the 3D view it lands where the ray under the cursor does (`picking.findDropPoint`) — on the nearest
  mesh it meets, so a crate dropped on a table stands on it, else on the ground ahead, else ten units
  along the view — its x and z on the grid while snapping; dropped on a Hierarchy row, a child of it at
  its origin; dropped on a mesh's Mesh, that mesh. A mesh's field is a registry picker, and "Add
  component" names the registry's first mesh. Not a 2D scene's to drop into: it names no mesh.
- **The gizmo is the 2D view's rules in three dimensions** (`scene_view3d/gizmo.zig`, `imgui.gizmo.compose3D`/
  `apply3D`): W, E and R pick three axes' moves, turns about each axis and the view's ring, or three
  axes' stretches; the primary's drag carries the rest of the selection — moved by as much, turned by
  the same quaternion about the primary's position, stretched along the primary's axes — and each is
  written back relative to its parent, only what the drag changed, so an untouched field keeps its
  exact value. A move snaps each axis it moved onto the grid; turns and stretches snap through
  ImGuizmo. Not while the view is being moved: Alt and the left button orbit. A selected entity whose
  ancestor is selected moves with it, once. **The grid and the outlines are drawn over the scene**, on
  the UI's draw list with no depth, so a grid line crosses a crate in front of it — what keeps them a
  hairline at any distance.
- **Framing backs the view off along its own forward until every corner of the box round what is chosen
  is in view** (`framing.zig`), its outermost corner 85% of the way to the edge: the view's direction
  is kept, so F never swings it round. Not the sphere round the box, which for a wide flat level reaches
  far past what the view shows and leaves the level small in the middle. F frames the selection.
- **A 3D scene opens where its game starts**: at its starting camera's eye and turn, at once, with
  the view's own projection (`SceneView3D.startAtCamera`); one with none opens framed on everything
  it has, once what it draws has loaded. Not framed on everything regardless: a scene's extent says
  little about where it is looked at from — a sea or a sky dome reaching kilometers past the land
  puts the view kilometers out.

### The gizmo and the grid

- **The primary selection has a gizmo** — ImGuizmo's move, rotate or scale handles (`imgui.gizmo`,
  `src/imgui/CLAUDE.md`), chosen in the toolbar or with W, E, R; moving and turning along the world's
  axes or, with "Local", the entity's own. A drag of the primary carries the rest of the selection with
  it, moved by as much or turned and stretched about the primary's position (`gizmo.carry`).
- **It works on world placements and writes back relative to the parent.** The handles sit where the
  entity is drawn (`imgui.gizmo.compose2D`/`apply2D` take a world placement), and `gizmo.localize` writes
  the answer back as the entity's own transform: only the parts the drag changed — position, turn or
  scale, compared in the world — so an untouched field keeps its exact value instead of a rounding from
  the world and back. A selected entity whose ancestor is selected is left to move with it
  (`Selection.containsAncestorOf`); moved as well, it would go twice as far.
- **Only what the drag changes is written, and never z (`imgui.gizmo.apply2D`).** ImGuizmo hands back a
  whole matrix; decomposing it would round every field each frame and lose two things a matrix cannot
  hold — a flip, and turns past a circle. Those are ImGuizmo's conventions, so the write-back lives with
  `gizmo.matrices` in `src/imgui/`; `scene_view2d/gizmo.zig` keeps what is the editor's: the grid snap and
  carrying the selection.
- **ImGuizmo activates only where no ImGui item is hovered**, so the viewport is a plain `ig.image`,
  which is not an item; an `invisibleButton` there would keep every handle dead. A click on a handle is
  not a pick (`gizmo.isOver`), and the gesture ends when the handle is let go (`gizmo.isUsing`) as well
  as when no widget is held — ImGuizmo is not an ImGui item, so `isAnyItemActive` cannot see it.
- **A move snaps to the grid, not by the step** (`gizmo.snap`). ImGuizmo's own snapping counts steps
  from where the drag began, so an entity at 0.3 moves to 0.8 and 1.3 — never onto a line the grid
  draws. A move is handed to ImGuizmo unsnapped and its answer put on the grid, on the axes it moved:
  a drag along X leaves Y where it was, on a line or not. Turns snap to 15° and stretches to 0.25
  through ImGuizmo's snapping, which counts those from the start, which is what a step of either
  means. Holding Ctrl or Cmd during a drag inverts Snap.
- **The grid is drawn at the snapping step, and thinned by doubling** as the view zooms out
  (`grid.findLineGap`: lines at least ten points apart), so every line shown is one a move can land
  on. The lines through the origin are in the axis colors. G toggles it.

### The tile brush (`document/TileEdits.zig`, `scene_view2d/Brush.zig`)

Paint in a tilemap's inspector panel, or B, and the left button paints the tile picked from its
palette's thumbnails, the right button or Shift erases, the cell under the cursor outlined in the color
of what a press would do. Picking, the gizmo and right-button panning give way while it is on; the
middle button still pans. Painting is inside the map: it does not grow.

- **Each map is read from its source file the first time the editor draws it**, and that is what the
  editor's drawing and the game it plays are served (`TileEdits.assets`). The loaded artifact is
  whatever the last build made, and the source may be newer: painting on the artifact and saving would
  write the stale copy plus the edits over it. So what is shown, painted, played and saved are the same
  cells. A map whose source cannot be read is drawn as built and is not paintable, with a warning
  naming why.
- **Painted cells reach the viewport, the outlines and Play with no rebuild, and nothing is pushed
  anywhere.** The editor's `AssetSet` and the game it plays are both served through
  `TileEdits.assets()` (the game through `ServedScene` over it): an `Assets` over the editor's sources
  whose `tilemap` answers a map being painted from the edits — the same `Map`, kept where it is through
  a re-read, so a pointer stays valid — and forwards everything else, loads and unloads included, so
  counting is the runtime's. A loaded asset never changes under its holders; the host decides what its
  game sees (`src/core/CLAUDE.md`).
- **Each map has a revision** bumped by every change, which the drawing's tile cache compares — so an
  undo, a redo, a revert and a first read refresh it with no notification to forget.
- **Save writes every changed map to its source** (`tilemap.write`, one row per line), and Revert reads
  them back. Unsaved is the history's, as for entities: a stroke is a command.

### Animators (`document/AnimatorEdits.zig`)

An animator is an asset of its own, shared by every entity whose `animation` names it
(`src/engine/CLAUDE.md`, `animation/`), so it is edited as one: in place, every entity it animates
following at once, and saved to its own file.

- **Read from its source the first time a scene's sprite is drawn by it** (`Parts2D.seedAnimators`),
  as a map is: what is shown, edited, played and saved is the committed file, whatever the last build
  made of it. One whose source cannot be read is drawn as built and not edited, with a warning.
- **Edited in the inspector, under a header of its own** below the selected entity's components
  (`Inspector.showAnimator`) — the primary's animator as drawn, so an instance's is its prefab's: its
  states, parameters and transitions by reflection, each list's items added and removed there
  (`src/imgui/CLAUDE.md`); a state's animation picked among the frame tags of the entity's sprite atlas
  (`Widgets.sprite_atlas`, the drawn sprite's) — a directional state's name typed, each direction's
  animation picked so, with its angle and whether it is mirrored — a transition's states among the
  animator's own ("Any" for none), a condition's parameter among its parameters, the animator's
  facing among its float parameters ("None"); and a preview of its first state at its speed, facing
  as its facing parameter starts, mirrored where that direction is (`panels/widgets.zig`). The edit
  view draws an animated sprite so too (`SceneDrawing2D`).
- **Served as edited** (`AnimatorEdits.assets`, which `TileEdits.assets` passes on to): the drawing
  reads the edited value, and Play is served its file's bytes, written again only when it changed, so
  an unsaved edit plays. Beneath it `SourceAssets` reads every registered animator from its file, so a
  new one plays with no build.
- **Undone by diffing and written by Save** (undo by diffing, above): Save writes each changed animator
  (`engine.scene2d.saveAnimator`) after the maps, and Revert reads them back. One left unchanged is not
  written, so a file in another form stays as it is.
- **A scene's alone.** A prefab's document is drawn through the scene's edits, and its inspector says
  the animator is edited from a scene it animates — selecting a coin edits the coin's. Not a store per
  document, whose two copies of one animator would each save over the other's edits.
- **File → New animator** (also the Assets panel's right-click) writes `animators/<name>.json` with
  nothing in it and registers it (`registering.createFile`); an entity's Animation then names it — its
  picker, or the animator dragged from the Assets panel's Animators onto it — and that entity's
  inspector edits it.

### Fitted bodies (`document/fitting.zig`, `document/Authoring.zig`)

A body can be fitted to what its entity draws: the Body header's "Fit to" row — in 2D Shape and
Sprite, one ticked at most, in 3D Mesh. While one is ticked, the collider is the shape's — a
rectangle's box of its size, a circle of its radius, centered — the sprite's — the box around its
trimmed content, offset by the trim, the whole frame for an untrimmed export — or the mesh's — the box
round it, or a sphere or capsule kept as one, the sphere its largest half, the capsule along its y as
tall as it and as round as its larger half across, a character's (`fitToMesh`), centered in it and
square to it, so it stretches and turns as the mesh does. Its shape, size, offset and turn are shown,
not edited (`imgui.inspector.BodyOptions`; a 3D body's rows disabled): the body changes by editing
what it is fitted to.

- **The body keeps its own numbers.** The game reads its `BodyDesc` and knows nothing of fitting; what
  is fitted to what is the editor's alone. Not a link the scene stores and a game's load resolves:
  physics cannot be told about a shape or a sprite, a load-time link would leave the body's own collider
  a number nothing reads, and a collider is usually meant to differ from its art, which a fit only
  starts.
- **Kept in a file of the editor's beside the document's**, `<stem>.editor.json`
  (`Authoring`: `{"format":"egg9.editor","version":1,"fitted_bodies":[…]}`, in uuid order, one per
  line): committed with the scene or prefab, never registered, never read by a build or a game, read
  with the document and saved after it — written once it holds anything, never made empty. The Assets
  panel's Unregistered never offers one.
- **Refitted once a frame, after everything that edits** (`Document.refitBodies`, after the commands
  run and before the history commits), so a body following its shape is part of the edit's undo step:
  dragging a shape's size and undoing takes both back. A body found fitted is written as it was, which
  the history's diff sees as no change, so the refit after an undo leaves the redo.
- **A mesh is read as the edit view holds it** — the bounds of its layout, loaded by the view's draw —
  so a mesh not built yet is fitted once it is; a fit to a shape or a sprite in a 3D scene's file, or
  to a mesh in a 2D one's, fits nothing there and is dropped.
- **What is fitted to**: the entity's own shape or sprite, or what its prefabs give it, which cannot
  change while its scene is edited (`fitting.findSource`). The sprite is the one its `Sprite` names —
  an animated sprite is not fitted to the frames it plays; a texture sprite, to the whole texture
  (`fitToTexture`) — read from an atlas or a texture the edit view has already loaded, so nothing is
  loaded or logged; one not loaded yet is fitted the frame it is.
- **A fit goes with what it fits**: one whose entity has no body of its own or nothing to fit to is
  dropped by the refit — a deleted entity, a removed shape, a reverted override. Delete takes it out at
  once, a duplicate or a paste of a fitted body is fitted as its original, and each is undone with the
  edit.
- **A tick is the selection's**: Shape is offered only while every selected entity draws a shape, and
  Sprite a sprite; ticking one fits each selected entity to its own. An entity is keyed as it is
  selected — an instance's entity by its derived uuid — and a body its prefab gives has no header of
  the instance's, so it is fitted in the prefab's own document, its file beside the prefab's.

### What the edit view shows

- **Animated sprites play in the edit view**, on the view's own clock (`SceneDrawing2D.clock`, advanced
  each frame): a sprite with an `animation` is drawn as its animator shows at that time
  (`SceneDrawing2D.resolveSprite`: `Animator.findStartFrame` at the clock, each animator as edited —
  below — or, one that is not, read once from its file and cached until the assets reload), so a scene
  being edited moves as it will in play — its animator's first state, since nothing sets its
  parameters while editing. No live state is kept: the time is all a frame needs.
- **The edit view shows the scene's settings as the game does**: its clear color and backdrops behind
  it (`background.resolve`, as `engine.World2D` resolves them; a texture not built yet, or one that
  cannot be read, draws nothing, the Scene panel saying why under its backdrop — tried once and kept
  until the assets reload, `SceneDrawing2D.resolveBackdrop`, as a refused sprite is), and **each camera entity's view as a frame** — what it shows at its depth at the viewport's size, which is
  what the game shows when played here — the starting camera's stronger. A camera is picked in the
  Hierarchy; it draws nothing to click.
- **The edit view is lit as the game lights it**: the scene's environment (its settings, as drawn) set
  each frame on the view's one renderer group (`SceneView2D.look`), which holds nothing else — the
  view draws everything for the frame alone — and every `light` cast
  (`SceneDrawing2D.placeLight`, `Renderer2D.drawLight`) — so a dusk level is edited at dusk. The toolbar's
  **Lighting** toggle (and L, and View → Lighting) shows every sprite at its own color instead, which
  placing things in a dark corner needs; off, the view's environment is the default, and the renderer
  drops the lights an unlit frame is handed.
  - **A light in an unlit scene says so** (`panels/Inspector.zig`): an environment with no ambient
    draws no light at all, so the inspector of a scene's light entity says the scene is unlit and
    offers **Light the scene** — a white ambient, which draws everything as it was with the lights
    added on top. Not lighting the scene silently when a light is added: a white ambient is a choice
    about the whole scene's look, and an unlit scene with lights is a legal file. A prefab's light
    shows nothing: a prefab has no settings, and its light shows in whatever scene it is placed in.
  - **A light is outlined by its reach and picked by a handle**: a faint circle of its radius, and at its
    center a disc of its color a fixed 14 pixels across, whatever the zoom. Handles are picked ahead of
    anything drawn (`SceneDrawing2D.pickHandle`): a light inside a sprite is still reachable, and one with
    nothing else on its entity has only its handle. Picking by its reach instead would make a light the
    topmost thing across most of the screen around it. Its bounds for framing and box selection are the
    square its radius reaches. `light` is inspected through reflection.
  - **A source is shown as a light is** (`SceneDrawing2D.findSourceReach`): two faint blue circles round
    where its entity is in the world — its `spatial` `min_distance`, inside which it is heard whole, and
    its `max_distance`, past which it is heard no quieter — in world units whatever its entity's scale,
    as the mixer hears it, and always, as a light's radius is; and at its center a blue handle of the
    same 14 pixels, picked with the lights' (`pickHandle`). Its bounds for framing and box selection are
    the square it is heard whole in. On the screen layer, which a world plays unplaced and heard the
    same everywhere, it has its handle where its entity shows and no circles.
  - **Normal maps need nothing of the editor**: the edit view draws through the same renderer, sprite
    resolution hands each quad its atlas's normal page, and a light's `height` is inspected by
    reflection.
- **Shapes are drawn as the game draws them** (`renderer2d.shape.draw`, `src/engine/CLAUDE.md`), made
  afresh each frame — four quads at most, nothing worth a cache — and outlined, picked and framed by
  their rectangle. A shape is added from "Add component" on any entity; it has no asset to drag.
- **What is on the screen layer is shown as the game shows it** — an entity with a `screen_anchor`,
  and what is under it: drawn over the viewport at its corner and the UI's content scale, whatever the
  edit camera does, as the game playing in the viewport draws it. Where it shows is its pixels seen
  through the camera (`SceneDrawing2D.findPlacement`), and that is what it is picked, outlined, framed,
  boxed and dragged by, as a world placement is; a drag is written back in points from its anchor
  (`findOwnPlacement`). It is picked over the world, being drawn over it, and the grid does not snap
  it. Not drawn inside the starting camera's frame: that frame shows the world at the viewport's size,
  and a HUD in it would zoom with the edit view, which play never does.
- **Text is drawn, picked and placed like any other drawable** (`renderer2d.text`,
  `src/engine/CLAUDE.md`). A text that cannot be drawn (a font the build has not baked) says why under
  the inspector. The Assets panel lists the registry's fonts; one dropped on the viewport is
  `{ transform, text }` writing "Text" in it, tagged `text`, and dropped on a text's Font it sets that.
  The font is a registry picker; the string, size, color and alignment are reflection's.

## The rig document (`rig_document/`, `rig_view/`, `panels/RigPanel.zig`)

**A rig is edited in a tab of its own, the Rig panel, beside the scene** — opened from the Assets
panel's Rigs, made new by Rig → New rig — with its own selection, undo and save, while the scene, its
panels and its unsaved edits stay as they are behind it. One rig at a time (`Application.rig`, on the
heap); opening another saves the open one first.

- **A document of its own, not a third kind of `Document(format)`.** `Document` is generic over a
  scene's *store* — entities of components keyed by uuid, which its selection, clipboard, tags,
  parents, collections and history all are about; a rig is bones, slots and parts named in lists, so
  each of those would be an arm a rig refuses, the "runtime union" the scene document avoids. What it
  shares is the editor's machinery, not the scene document's code: the frame's session — begun at the
  top of `onRender`, committed once no widget and no drag is held — undo by diffing, the commands, the
  panels' declaration, the registry's one write path, the status line and the editor file beside what
  it edits.
- **Undo diffs whole copies** (`rig_document/history.zig`): a session copies the rig and its editor
  file and compares, at its end, the bytes each saves; a change is one command of the copy before and
  after, restored whole — a reparent that reorders the bones included. A rig is a few kilobytes, so the
  copy per gesture costs nothing a finer scheme would save. Unsaved is a place in the history, as a
  scene's is.
- **The rig as the engine reads it, edited in place** (`asset.Rig`, every slice in the document's
  arena): a widget writes into a bone, a list that grows is a new slice, and each commit takes the rig
  from the history's copy (`asset.plain_data.copy`, the one deep copy the formats, the engine's
  skeletons and the editor share), dropping what the edits left behind. Whatever holds an index into
  the bones across frames — a drag in the view, a click to cycle — holds the document's `revision`
  with it, moved whenever the bones may be replaced, reordered or fewer, and lets go when it moved. Every edit is made whole or not at all —
  the lists an edit needs made before any is set — so out of memory leaves a rig the engine reads.
- **Saved in the engine's own form** (`asset.Rig.write`, `src/assets/CLAUDE.md`), refused — the file
  left as it was, the reason by name in the status line — when the engine would refuse to read it
  (`Rig.validate`). A rig saved unchanged writes the bytes it was read from once it is in that form.
- **Autosaved two seconds after its last change** (`RigDocument.tick`, between frames, with no gesture
  open), as well as by Save: the editor's unsaved-edit guard asks before it closes, but nothing of it
  covers a crash, and a rig is what someone builds for an hour at a time. One the engine would refuse
  is tried once and again after the next change; closing the tab or opening another rig saves first,
  and asks only when the save is refused (`Confirm.close_rig`, `.open_rig`). Closing the editor or
  switching projects asks over every document with unsaved changes, the rig named among them
  (`Application.hasUnsavedEdits`, `describeUnsaved`), and Don't save drops the rig's too. Revert asks
  (`.revert_rig`). A save the build watches reloads the assets, as any save does.
- **Never written over what changed on disk** (`RigDocument.checkDisk`, the bytes last read or written
  hashed): the art studio's scripts rewrite rigs. Once a second, between frames, a file changed by
  something else is read again at once while the rig has no unsaved change; with one, every save —
  autosave or Save — waits, and the Rig tab asks, in the tab rather than a dialog that stops
  everything: **Reload from disk** or **Keep mine**. The editor file is watched the same way.
- **An editor file that cannot be read is never written over** (`RigDocument.authoring_refused`): a
  typo, an unknown field or a newer version opens it as empty — its poses and references not shown —
  and the rig still saves, the status line and the tab saying the file is left as it is, until it is
  fixed and read again, or the user chooses **Write over it**. Not opened as empty and saved: the next
  autosave would have written the defaults over what it held.
- **What the editor keeps beside a rig** — whether sides are linked, the test pose and the named
  poses, the reference images, the ruler's head height and the previews' scale — is
  `<stem>.editor.json` (`RigAuthoring`, `{"format":"egg9.rig_editor","version":1,"data":{…}}`), as
  fitted bodies are beside a scene: committed with the rig, read with it, saved after it, written once
  it holds anything, never read by a build or a game. The rig file stays exactly the engine's.
  Edits to it are undone with the rig's.
- **Its own tree and properties, in its tab** (`panels/RigPanel.zig`), not the Hierarchy and the
  Inspector, which stay the scene's: the bones as a tree — a click selects, a drag onto a bone hangs it
  there, onto the space below makes it a root — the rig drawn in the middle, and on the right the
  selected bone, its part, the slots' draw order, the test poses, the reference images and the teaching
  aids' measures. Drawn by hand, not by the inspector's reflection, which refuses the slices a rig
  holds its names in.
- **While its tab is in front** (`Application.rig_front`: which document's panel last took the focus —
  the Rig tab, or the Viewport, Hierarchy or Inspector — by `panels.followFocus`), Save, Revert,
  Undo, Redo, Delete, Rename and Frame are the rig's, and the scene's own edits are off — the scene is
  not what is seen (`Commands.findForRig`). Not the window focused this frame: opening a menu or the
  palette focuses the menu bar or the popup, and Edit → Undo chosen there acts on what was in front
  before it. The Assets and the Log are neither document's, and leave it. The rig's own commands — New rig, Add bone, Build, Pose,
  Back to rest, Save pose, Link sides, Close rig — are in the Rig menu and offered whenever a rig is
  open.
- **Drawn as the game draws it** (`rig_view/RigView.zig`): its shapes, sprites and silhouettes by a
  `Renderer2D` of the view's own through the engine's hand-off (`engine.RigFigure`), posed through a
  `rig2d.RigSet`. Its own renderer and viewport, since a renderer draws one output a frame and the rig
  is beside the scene; a second renderer draws the previews. The skeleton is made again only when the
  rig's bytes change; one the engine refuses keeps the last drawn, the reason over the view. **Its world
  is in the rig's pixels** — the figure placed scaled by its `pixels_per_unit` — so a bone's place, a
  drag's point and a typed number are one unit.
- **Bones are lines from joint to end over the figure**, the selected one red, its joint and end
  handles. Built at rest, a drag of its joint moves it (and what hangs from it), of its end sets its turn
  and length; X, Y, length and both angles are typed — **World angle** (0 right, 90 up) and **To
  parent**, what the file stores, each turned into the other through the engine's own composition
  (`rig_document/angles.zig`). Reparenting keeps a bone where it rests, its own scale and shear kept,
  the bones reordered parents first — refused, saying why, between parents that are scaled, sheared
  or mirrored, where its place and size could not both be kept. Deleting takes what is under the bone,
  the slots on them, the parts only they show, every constraint, group entry and mask entry naming
  them, and their turns and reaches in every test pose; undo is the net, so nothing asks. A mesh the
  rig keeps weighted to or laid on one of them refuses the deletion, naming the part: its weights are
  art, which dropping a bone would change without anyone choosing how. Renaming renames every
  reference in the rig and in every test pose, and the slot and part named as the bone was, so a bone
  and its shape keep one name; a clip naming the bone, its slot or its part by the old name is then
  refused by the build's check of the clip against its rig (`RigClip.checkAgainst`), named, to be
  renamed in the clip.
- **An edit is refused where it would leave a rig the engine refuses** (`refuseUnreadable`, after a
  deletion and a reparent): the rig put back as it was and why in the status line — an ik chain whose
  child would no longer hang from its parent, named — never found later by a save that will not write.
- **A click picks what is under the cursor, the frontmost first; a click again in one place takes the
  next** (`rig_view/picking.zig`) — a near arm drawn over a far one never hides it — and the tree picks
  any bone.
- **A shape per bone**: a bone added has a capsule along it in a slot of its own, drawn in front; a
  shape's kind, length, widths, overlaps, roundness and color are edited; **Shows** picks which of the
  rig's parts the bone's slot shows, and **Show a new shape** on a slot showing a sprite adds a shape
  the slot shows instead, the sprite's part kept among the parts; **Far side (darker)** sets
  its slot's tone in its group (`starter.far_tone`) where a group draws it. A shape as long as its bone
  stays so as the bone's length changes, and a bone hanging at its end stays there
  (`RigDocument.followEdits`). The draw order is the slots', moved up and down.
- **Linked sides** (on by default, a toggle kept in the editor file): an edit to a bone ending `_l` or
  `_r` copies its place, turn, length and shape to its other side (`sides.zig`) — the far side's tone
  stays its own. Built at rest only: a test pose turns each side on its own. Found as a difference from
  the last frame, for the selected bone alone, so it follows every way a bone is edited.
- **Posing tests proportions without clips**: the rest stays as built, and a test pose lays over it
  the game's own levers — each bone's turn from rest and the roots' move (a crouch) as overrides, each
  ik chain's reach as its target — so the engine's solver bends what it bends in the game. A press on a
  bone turns it, on a bone an ik chain ends at reaches with the chain, on a root's joint moves the roots.
  Poses are kept by name (Save pose) and shown again; Back to rest clears. The line over the view says
  what the rest is: what every clip is relative to, a side-view A-pose with the arms forward.
- **Reference images are textures of the project's**, picked or dropped from the Assets panel, drawn
  under the figure at their place, scale and opacity. Not a file picked from anywhere: the editor has
  no single-file picker, and an image is drawn once it is a texture the build baked — registering one is
  a click in Unregistered.
- **Teaching aids, always shown**: a ruler beside the figure counting its height in heads — the span
  of the shape on the bone named `head`, or a height set — and in the view's corner the figure at
  about the size the game shows it and as a black silhouette.
- **A new rig is a starter** (`rig_document/starter.zig`): a side-view A-pose of eleven bones — a root
  between the feet, a torso, a head, and upper and lower arms and legs in `_l` and `_r` pairs — each in
  a shape, the far side drawn first and toned darker in one outlined body group, and an ik chain per
  limb reaching for nothing until a hand or a foot is dragged. Written and registered through the
  registry's one write path, as every new file is.

## The inspector (`panels/Inspector.zig`)

- **The Hierarchy and the Inspector are written once for either kind** (`For(format)` in each), and
  what only one kind shows is that kind's file: `panels/inspector2d.zig` — an override's Revert and
  Apply, "From <prefab>", the animator, why a sprite, a tilemap or a text draws nothing, a light in an
  unlit scene, the backdrops — and `panels/inspector3d.zig`, why a mesh draws nothing. The Inspector and
  the Scene panel call the kind's file at the same points (`fillWidgets`, `showOverride`,
  `showSections`, `showDrawFailures`, `showSettings`). Not sections inside the document's parts: the
  parts hold state and steps, and drawing is the panels'. A 3D scene's settings are its camera,
  environment, clear color, gravity and collections.
- **With nothing selected in a scene, it is the Scene panel** (`panels/ScenePanel.zig`): the scene's settings
  (`engine.scene2d.Settings`), a header each — the starting camera, picked among the entities with a
  `camera`; the environment, the clear color and gravity by reflection; the backdrops, farthest first,
  each a texture picker (`RegistryIndex.textures`) and its placement, with Add and Remove of its own:
  a backdrop added takes the registry's first texture, where reflection's Add would name none. Edits go to the authored settings inside
  the frame's history session, so each is one undo step. A prefab has no settings, and no panel.

- **One collapsing header per component, through `imgui_integration.inspector`** (`src/imgui/CLAUDE.md`):
  the integration's panels for the transform (`math.Transform2D`: X/Y/Z, degrees, scale), `BodyDesc` and `Color`, reflection
  for the rest — the body's under the editor's "Fit to" row (fitted bodies, above) — so a new component or field is editable with no editor change. Closing a header removes
  the component; "Add component", with a filter, lists the absent ones and fills a new one with
  `engine.scene.storage.makeDefault`, each asset it names but leaves unset — the zero handle — taking the
  registry's first of that kind (`fillUnsetAssets`): a text gets a font it can be drawn in, rather
  than one that names nothing. A picker shows the zero handle as "none", and a handle the registry
  lacks as its uuid. A picker of one handle — a font, a prefab — is the field's own row, not a group
  around a row. The tag's and the transform's headers have no close button and are
  not in "Add component": every entity has both.
- **It heads with the entity's tag** (its uuid on hover), then the Parent picker — None, or any entity
  but a selected one or one below it, which would close a cycle — then the headers, each with its
  component's icon. The transform's header says "Relative to its parent" when it is. Nothing selected
  says how to select something.
- **A header's right-click menu** resets it to its defaults, removes it, copies its values or pastes
  copied ones — each for every selected entity, as an edit is carried, and never a tag, which is one
  entity's.
- **With several entities selected, it shows the components all of them have**, the primary's values in
  them; an edit is made to the primary and carried to the others leaf by leaf (`copyChanged`), so
  dragging X moves each to that X and leaves its own Y — Unity's rule. A turn is one leaf: its four
  numbers carried one by one would make of two turns a quaternion that is none. Carrying an edit across a
  selection is this inspector's behavior, not a scene operation, so it is the editor's. Closing a header
  removes the component from all of them, "Add component" adds it to each that lacks it, and a line says
  how many components only some of them have. **Mixed values are not shown**: the fields show the
  primary's, and only a changed field is carried.
- **A 2D entity's game components are each a header of their own, after the engine's**
  (`panels/game_components.zig`): drawn from the game library's description of its types
  (`GameApi.game_components`, read from the library loaded each frame, never kept — a rebuilt library
  replaces it) as widgets by each field's kind, and written back into the entity's `game` component as
  the JSON the game reads. A field the file leaves out shows at its default and is written once
  edited. **An edit is the field it changed, written into each selected entity's own JSON** — the
  others keep their own elsewhere, as an engine component's leaf is carried — one axis of a vector
  alone. "Add component" lists the game's components under the engine's, each added with the value
  an instance's prefabs give it, else its default (`asset.game_components.writeDefault`); closing a
  header removes it, and the `game` component with the last one, so a file keeps no empty one.
  - **With no library built, each is its JSON as text** (`imgui.inspector.editJson`), and so is a
    component the library does not describe, saying the game skips it — the editor edits a scene
    with nothing of the game, as it always has; only the widgets need it. So is a field of a shape the
    description does not cover — a union, a list.
  - **Not reflection over the game's types**: the editor is built without the game, so what it knows
    of them is the description, data, trusted within one fingerprint as the rest of `GameApi` is.
  - What an instance's prefabs give is shown under "From <prefab>" as their JSON, read-only, and the
    whole `game` component is overridden and reverted there, as any engine component is.
- **The editor's own widgets are what needs the game's assets (`panels/widgets.zig`)**, handed to the
  inspector as its overrides: a `SpriteRef` is an atlas picked by name and a sprite picked from a list
  with a thumbnail of each (and a filter), then a larger preview; a `Tilemap`'s map, a
  `TilemapCollider`'s, a prefab, a font and a source's sound are picked by name, the collider's friction drawn with its
  range, and the rest of each handed back to reflection (`inspector.editOtherFields`). The engine's
  `Sprite` is drawn flat — From (an atlas sprite or a texture), then atlas, sprite and preview, or the
  texture and its preview, then the tint — rather than as a row called "Source" that opens; a sprite or
  a texture dropped on its From row or its preview replaces what it is drawn from, and switching starts
  from the registry's first atlas sprite or texture, so it draws at once. A texture's preview is what
  the edit view loaded (`AssetSet.texture`), never a load of its own. A texture sprite with an
  animation says it stands still: an animator plays an atlas's frames.
  A handle the registry lacks shows as its uuid and is never loaded, which would only fail every frame.
- **Thumbnails are `Gui.drawSprite`** — upright and trimmed — **and a texture's `Gui.drawTexture`**
  (`src/imgui/CLAUDE.md`).

## The Hierarchy (`panels/Hierarchy.zig`)

- **A tree**: each entity under its parent, with tree lines, siblings in natural tag order (`crate_2`
  before `crate_10`, any case) — a list position means nothing to the game, where depth decides what
  draws over what, so nothing is stored for it and dragging only reparents.
- **Each row says what the entity is** by an icon — as drawn, so an instance's is its prefab's — and a
  prefab's instances are blue. Rows are open unless closed; the closed ones are the panel's. A primary
  picked elsewhere — the viewport, the palette — opens its ancestors and scrolls to it.
- **The filter** shows each entity whose tag holds the text, any case, with its ancestors dimmed.
- **Selecting is a list's**: click, Ctrl (Cmd) to toggle, Shift for the range over the rows as shown; a
  click below the rows clears the selection.
- **A drag reparents**: rows dropped on a row become its children, on the space below the rows, roots,
  each kept where it is on screen (`Document.reparent`); a selected row carries the whole selection. An
  asset dropped on a row becomes a new child of it.
- **Renaming retags** (double-click, F2, or the menu): the tag is the entity's name. Enter or a click
  away commits; Escape cancels; an empty tag is refused and a taken one numbered past what is taken,
  saying so.
- **Its right-click menu is the commands'** — New child, Rename, Duplicate, Delete, Move to the top,
  Save as prefab, Add to and Remove from collection, Copy, Paste, Frame selection — enabled exactly
  as the menus are; right-clicking a row
  makes it the selection unless it was in it.

## Commands (`ui/Commands.zig`, `ui/Palette.zig`)

- **Every action is a command, defined once**: its label, its keys, when it can be done (`find`) and
  what it does (`run`), one switch each. The menu bar, the toolbar, the Hierarchy's button and menus
  and the palette draw from it, so an action is enabled the same wherever it is offered, and its key is
  shown wherever it is ("Cmd+S" on a Mac). Not each action written out where it is offered, whose
  copies drift apart in when they apply.
- **Panels ask; the application acts.** `refresh` finds every command's state once, as the frame's UI
  starts; a menu, a button, a key or the palette `ask`s; the application runs what was asked once the
  panels are drawn (`runAsked`), inside the frame's history session, so each is one undo step like any
  other edit.
- **Four rules, and nothing else** (`isOffered`, `isKeyLive`, each tested): an action that edits the
  scene is off while the game plays, wherever it is offered — an edit mid-play would be recorded
  against a scene the player cannot see; an action that is a scene's alone (`Spec.only_scene`) — one
  that moves an entity to the top, saves a selection as a prefab, makes a scene, plays, paints or opens
  a project — is off while a prefab is edited; an action that is a 2D scene's alone (`Spec.only_2d`) —
  the tile brush, a prefab made or saved — is off while a 3D scene is edited; and a
  key reaches its command during play, or while a text field has the keyboard
  (`io.want_text_input`), only if the command says so — Save and the play keys do; the rest are the
  game's, or the field's own undo, clipboard and letters.
- **Each command is found and run on the document in front, of its kind** (`findIn`, `runIn`, generic
  over the format), so a command every kind has is written once.
- **The keys** (Ctrl, or Cmd on a Mac): S save; Z undo, Shift+Z or Y redo; C, X, V, D copy, cut, paste,
  duplicate; A select all; Shift+N a new entity; Shift+P the palette; R run; Delete or
  Backspace delete; F2 rename; F frames the selection — centers the view on it and zooms out until it
  fits, never in; W, E, R the move, rotate and scale handles; X local axes; G the grid; Shift+G snap;
  C colliders; L lighting; B alone the tile brush; F5, F6, F10 play, pause, step. Routed globally (`ImGuiInputFlags_RouteGlobal`), so they work
  wherever the mouse is; a test checks no chord runs two commands.
- **The command palette (Ctrl+Shift+P)**: every enabled command by name and, once something is typed,
  every entity by tag, matched by its letters in order and ranked by how little the match skips. A
  command chosen is asked like a menu item; an entity is selected and framed.

## Look, layout and settings (`ui/`)

- **Its look is `ui/theme.zig`: dark grays, red for what is active.** Gray says what is there, red what
  you are doing — hovered, held, selected, focused, dragged — so the eye finds the active thing without
  the panels shouting. A selected Hierarchy row is red too, pushed by the panel over ImGui's `header`
  color, which the inspector's component headers share and keep gray; prefab instances are blue; tree
  lines a quiet gray. It goes in through `Gui.Desc.style`, not onto the live style, or a move to another
  display would restore ImGui's stock colors (`src/imgui/CLAUDE.md`).
- **The font is Inter** (`editor/fonts/`, OFL — the license sits beside it), embedded through an
  anonymous import because `@embedFile` cannot leave a module's directory, and rasterized at the
  display's density. **Icons are Lucide's glyphs merged into it** (`editor/fonts/Lucide.ttf`, ISC, its
  license beside it; lucide-static 1.49.0), so an icon is a character in a label. `ui/icons.zig` names
  each for what it means in the editor — `sprite`, not `image` — and a test checks every one is in the
  range the font is merged for.
- **The default layout is three columns** (`ui/layout.zig`): the Hierarchy on the left, the Viewport in
  the middle with the Assets and the Log tabbed under it, the Inspector on the right, with a toolbar
  under the menu and a status bar along the bottom (the project, the scene and whether it is saved, the
  entity count, play state, a build or a game running, the last message). The toolbar is commands'
  glyphs (`Commands.iconButton`) in three groups: on the left what edits and shows the scene — Back
  from a prefab, the gizmo's handles and Local, grid and snap with the grid's step, colliders and
  lighting; **play, pause and step in the middle of the window**, where they are looked for, put
  there by their measured widths (`Commands.iconButtonWidth`), not last frame's; Run and the palette
  on the right. A window too narrow pushes a group right, never over the one before. Each is
  named, with its key and purpose, on hover, and pressed while it is on; Play shows Stop while the
  game plays. Menu items carry the same glyphs.
- **The menus are the whole list; the toolbar and the Hierarchy's menu are quicker ways to some of
  it.** Every command is in a menu, where its key is shown — `menus.zig` draws the bar from one table,
  and a test checks it holds every command once. File holds what makes and opens —
  scenes, prefabs, projects — Save, Revert and Export; **Edit what changes the scene**: the selection's
  edits, the gizmo's handles, Local and **Snap** (which changes where a drag lands), the tile brush;
  **View what changes only what is seen**: the panels, Frame selection, the grid, colliders and
  lighting; **Game** playing it in the editor and building and running it as its own program. The
  toolbar keeps grid and snap side by side, where they are used together. Built with ImGui's DockBuilder (`ig.internal`) **only when no saved
  layout exists**: the user's own arrangement wins, and View → Reset layout rebuilds the default.
  - **The panels are declared once (`ui/panels.zig`)**: each one's title — also its window's id — where
    the default layout docks it, whether it can be closed and whether it comes in front in its slot. The
    layout's docking, the View menu's Panels, the close buttons and the layout file's version are read
    from there, and `Application.showPanel` is the one place each is called with what it takes. A new
    panel — a 3D view, a timeline, a mixer — is its file, an entry and an arm.
  - **The front panels are brought in front by focusing them once, the frame after the layout is built**
    (`bring_front`; the Assets, in front of the Log). Docking order does not decide which tab of a node
    shows, and a window's tab id is a hash only ImGui computes, so naming the tab on the node would be
    reaching into internals. Without it, a drag from the Assets panel can land on the Log in front of it.
  - **The file's name carries `panels.layout_version`**, a hash of every panel's title and slot. A layout
    saved by an editor with other panels knows nothing of a window added since, which would then float
    wherever ImGui put it; a new version starts from the default. Computed, so no new panel can forget
    to change it.
- **Which panels are closed, and the scenes opened last, are remembered** (`settings/Settings.zig`,
  `editor-settings.json` beside the layout file). Closed panels are listed by title, so a panel added
  later opens the first time. Written when one is closed or shown again, and when a scene is opened.
  The viewport is the scene and cannot be closed.
- **Everything is remembered in the user's settings directory** (`application.Context.userConfigDir` —
  Application Support), never beside the binary (`src/application/CLAUDE.md` has
  why). No directory, no memory — with a warning,
  rather than a file in whatever the working directory happens to be.

## The Log, the status line, and asking first

- **The Log panel shows what the program logged** — the editor's messages, the engine's, the game's
  while it plays, a build's lines — colored by level, debug lines on request, following the newest
  while scrolled to the bottom. The editor installs a `logFn` through its root's `std_options`
  (forwarded by the runtime), which writes to stderr and keeps the line in `log_sink.buffer`, a ring of
  the newest 512. That buffer is the editor's one global, because a `logFn` has no context; it is
  locked, because uploads complete and log off the frame's thread, and a watched build logs from its
  own. Every status-bar message is logged too (`ui/Status.zig`), so the history is there.
- **Nothing that would lose unsaved edits happens without asking.** Closing the window with unsaved
  edits opens Save / Don't save / Cancel — the editor declares `on_close = .ask`, so `window_quit` is a
  request it holds, and the program ends when its `onUpdate` returns `.quit` — and Revert, opening
  another scene and opening another project ask the same. A failed save keeps the editor open, with the
  reason in the status bar and the log.

## Not built

- Mixed values shown in a multi-selection.
- A brush that grows a map.
- Detaching the view to the editor's camera during play; a captured cursor locked rather than hidden.
- A file picker for single files: no input of the editor's takes one yet.
- Registering a collision mesh of a model already registered as a mesh: the model is named, so the
  Unregistered list does not offer it again; the command line does (`asset-reg -- add
  --collision-mesh=`).
- In the rig document: clips — opened, scrubbed, a key nudged, played (next); a timeline of keys and
  easing; meshes and their weights; groups, masks and constraints edited (kept and saved as they are,
  and kept in step when a bone is renamed or removed; a mesh weighted to a bone refuses its removal); a
  reference image dragged in the view; a rig
  drawn in a scene's edit view.
- In the 3D view: thumbnails of meshes in the Assets panel; top, front and side orthographic views;
  snapping a drop or a move to a surface's normal; a grid and outlines drawn with the scene's depth; a
  light's reach and a sun's shadow volume drawn. Prefabs in a 3D scene wait for the engine's.
