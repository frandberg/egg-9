# src/runtime/

The executable's entry point and its frame. The root `CLAUDE.md` holds the build commands, the
layering diagram and the project-wide design principles; `src/core/CLAUDE.md` holds the interfaces
the runtime hands to an app; `src/application/CLAUDE.md` holds the app contract it runs.

- **Layout** (root `CLAUDE.md`, Structure): the root holds the program — `main.zig`, `runtime.zig`
  (the frame) — and its test roots, `tests.zig` and `device_tests.zig`; each service it provides has a
  directory: `asset_manager/` (the loader, and `install_root.zig`, where an install keeps its
  artifacts), `presentation/` (what an app's canvases are: `CanvasWindow`, the window and surface it
  makes for each, as the canvas, and the system clipboard through it; `CanvasOffscreen`, the offscreen
  target a headless run makes instead, and `MemoryClipboard`, the clipboard it hands; `Capture`: the
  frames it writes as PNGs), `pacing/` (`FixedStep`: the app's step against the clock) and `platform/`
  (the window system's part — each one's in `window_system/`, its backend and driver — the GPU
  backend's, each one's in `gpu/`, the audio output's, each one's in `audio/`, the loop a program on no
  run loop is driven by, `loop.zig`, a headless run as the environment asks for it, `headless.zig`, and
  `shutdown.zig`, the signals the process gets from its platform).

## The program (`main.zig`)

- **`main.zig` is the actual `pub fn main`**; it hands `Runtime(app_desc)`, from the `app` module's
  `app_desc` (an `application.Desc`), to the program's driver, which starts it, runs its frames and
  stops it — the window system's, or the loop's when the run is headless (`### Headless`), decided
  from the environment before any window system starts. The step is the app's (`Declaration.time_step`), so the editor playing a game reads the
  same one.
- **It forwards the app's `std_options`** when the app's root module declares one. Only an
  executable's root module can set `std_options` — and with them a `logFn` — and `main.zig` is that
  root, so without the forward no app could see its own log; the editor's Log panel is the case. A
  `logFn` has no context argument, so whatever it feeds is global by necessity.
- **And it appends the GPU backend's default levels** (`platform/gpu_backend.zig`'s
  `default_log_scope_levels`: Metal's at `warn`) after the app's own `log_scope_levels`, so an app
  naming a backend's scope wins — `std.log` takes the first match. A per-scope level is a root's to
  set, like a `logFn`. The runtime's own lines are under `runtime`, its asset manager's included.

## The frame (`runtime.zig`)

- **`Runtime(comptime desc: application.Desc)`, specialized on the app and its platform**
  (`application.validateDesc` checks both and the windows), owns one frame (`runFrame`): events → the
  steps the clock owes → render → submit → present, gated at compile time by which services are
  enabled. It owns program lifecycle and the canvases the app declared — no game types, no scene data.
  `context()` is where services are handed to the app; add one there and on `application.Context`.
- **A driver calls the frames, not the runtime**: `init`, `runFrame` for as long as `isRunning`, then
  `deinit`. Where the platform leaves the loop to the program — headless, or a window system whose
  events are polled (the `vulkan-glfw` branch's GLFW) — the driver is a loop of its own
  (`platform/loop.zig`): frames as fast as presenting lets them, which is the display's pace while a
  window is on screen, and after a frame no
  window showed — headless, every window minimized — a wait until the next step is owed
  (`nextStepTime`), so it never spins. A platform whose run loop calls the program (Cocoa's, UIKit's,
  a browser's) drives it from that loop's callbacks instead — Cocoa's below. The driver owns the whole lifecycle, `init`
  included, because on such a platform the program may only start inside a callback (UIKit's launch).
  - **A frame shown is followed no sooner than the fastest display's refresh period after it started,
    less a tenth** (`findDisplayPeriod`, which the window system's driver passes; a headless program
    has none). Presenting waits for the
    display only while a window is on screen: a window covered, or on a screen locked or asleep, is
    presented to at once on some drivers, and drawn as fast as the processor can. The floor costs a
    visible window nothing, its frames already a period apart; a tenth less, so a display a little
    faster than the whole hertz it reports is never held back. Not a wait for the present itself,
    which a driver may not have and which only paces what is shown. A covered
    window still draws at the display's rate, where Cocoa's display link stops calling.
  - **Not a loop the runtime owns, with a callback platform made to fit**: a loop can be written as
    frames called again and again, but a run loop cannot be written as a loop without a second thread,
    and AppKit runs loops of its own — a window resized, a menu tracked, a modal panel — inside which
    a program's own loop stops.
- **Each frame runs the steps its time owes** (`pacing/FixedStep.zig`): the time since the last frame
  added to what was carried, a step's `onUpdate` for each whole step, the rest carried — so the app's
  time keeps the clock's pace whatever rate frames come at, a display's or the loop's. **Every frame
  draws** — but a headless run's drawing only its captures (`### Headless`) — **at the fraction of a step it is past the last** (`FixedStep.fraction`, handed to `onRender`):
  a display faster than the step shows frames between steps, each the last step blended that far from
  the one before — up to a step behind the newest state, never a guess ahead of it, which a collision
  or a stop would make wrong. Uploads are flushed every frame.
  - **A frame is advanced to when it is shown** (`runFrame`'s `shown_at`), where its driver knows it:
    Cocoa's display link says when the display shows its frame, and frames timed by it step evenly,
    where frames timed by when they start would carry the callback's lateness into the fraction as a
    fine stutter. The loop driver passes a frame's start: a window system it polls has no time its frame
    is shown.
    A frame timed before the latest — a timer frame after a link's, which lies ahead of the clock — owes
    nothing and changes nothing, so the app's time never runs backward. **At most 100 ms is carried** (`max_lag`): a frame
  further behind drops the rest and the app's time runs slow through the hitch, since catching up in a
  burst of steps makes the next frame later still.
- **Cocoa's driver** (`platform/window_system/cocoa.zig`) is AppKit's run loop calling back
  (`src/cocoa/CLAUDE.md`):
  - **The program starts once the application has launched** and is stopped and freed after the run
    loop returns; a failure on the way stops the run loop and is returned after it.
  - **A display link per canvas** (`metal_cocoa_integration`'s, at the display's rate) hands
    its surface each frame's drawable; **the first canvas's runs the frame**. What the frame does not
    draw is released after it (`Backend.dropHandedDrawables`): a drawable kept leaves its layer one
    short, and with the rest in flight the layer has none to give and its link stops calling.
  - **A timer every step** stops the run loop once the program no longer runs — a signal flips
    `is_running` and cannot call AppKit itself — and runs a frame itself when no link has called for
    four steps: a link stops while its window is off screen, or the screen is locked, and the app's
    time must go on. Such a frame owes several steps and shows nothing on a surface handed no drawable.
  - **No frame runs inside another**: the app's update may open a modal panel, whose run loop calls the
    link and the timer again (`in_frame`).
  - **The menu's Quit is the window system's `window_quit`**, decided as closing a window is.
- **It starts the app on the program's `desc.start_scene`** when the app declares one: a handle,
  passed to `onInit` through `Hosted.start` and nothing more — the app loads it
  (`src/application/CLAUDE.md`).
- **It runs the app as an `application.Hosted`**, which holds the app and its input and clears the
  input's edges after each update — the rule the editor's play shares. Clearing after the update is the
  same moment as clearing before the next drain. Generic over the app, it calls the app directly.
- **It makes the window and surface for every canvas the app declares** before `onInit` — titled and
  sized by the program's `desc.windows` (`Desc.findWindow`), never by the app — and destroys them
  after `onDeinit`, surface before window, since the app's renderers draw to them. The app declares and
  the runtime provides, so a host that is not the runtime can provide the same canvases its own way.
  Each canvas is a `core.WindowSystem.Canvas` whose context is its `presentation/CanvasWindow` — the
  window, its surface and the window system — in `windows`, where it stays while the app runs: the
  window's handle as its id, so the window system's events name it already, and the surface as its
  target. **`windows` is also the pairing that keeps a surface its window's size**: `resizeSurfaces`
  follows each `window_resized` before the app hears of it.
- **It writes frames as PNGs** (`presentation/Capture.zig`): the next frame presented, when the app
  asks (`Request.capture`), and every Nth when the program's environment says so — `EGG9_CAPTURE_DIR`, a
  directory made if it is not there, and `EGG9_CAPTURE_EVERY`, a count of presented frames — as
  `frame-000001.png`, `frame-000002.png`, …: a game captured with no code of its own. Both are read once,
  at `init`; one without the other, or a count that is no whole number from 1, is a warning and no run.
  - **The first canvas's target, as the frame presents it**: a window's surface or, headless, its
    offscreen target, copied on a command buffer vended after the app's
    (`CommandBuffer.copySurfaceToBuffer`, `copyOffscreenTargetToBuffer`), read back after the frame's
    `present` — a stall of the device, which a capture is worth — and written in RGBA. **Every headless
    frame is presented** to the capture's count, drawn or not (`EGG9_HEADLESS_DRAW`, below): there is no
    window to show it or not. A frame with no drawable for the surface
    shows nothing, so the capture waits for the next one presented, and the run counts only frames
    presented. **So nothing is captured while the window is off screen** — minimized, or the screen
    locked — where Cocoa's display link stops and the timer's frames have no drawable. Not a drawable
    asked of the layer for such a frame: a layer a `CAMetalDisplayLink` drives raises an exception when
    asked for one (`nextDrawable`); a headless run is what captures with the screen locked. Any other failure — no memory, a path not writable — is a warning, and the program runs
    on: the runtime is the top of the program, and a capture is never worth stopping a game for.
  - **The environment, not a `Desc` field or a flag**: a run is a decision about one launch, made by
    whoever starts the program — a script, an agent — and a shipped program reads it as well, with no
    rebuild.
  - **`EGG9_CAPTURE_COMPRESSION=none` stores every capture's pixels as they are** (`Capture.compressionFromEnviron`,
    `utils.png.Compression`), asked and the run's alike; `fast`, the default, compresses them with
    deflate at its fastest; another value is a warning and `fast`. What it is for: a debug build
    compiles std unoptimized, where deflate takes about a second for a 2560 × 1440 frame and a
    scripted run of a debug game spends most of its time compressing; stored, the same frame is about
    140 ms, most of it std's CRC-32 and Adler-32 over the pixels, at fifteen megabytes rather than a
    few hundred kilobytes. **An option, not chosen by the
    build mode**: a file fifty times the size because of how the game was compiled would surprise
    whoever reads it. Not an encoder built optimized apart from the game: a library of its own and its
    place in every build, the editor's and the fingerprint's included, for what one option gives.
- **`context()` builds through `application.Context.init`**, which asserts the app was given what it
  declared, and reads each canvas from `windows` — headless, `offscreens` — by name, asserting every
  one was made. The clipboard is the system's through the first canvas's window
  (`CanvasWindow.clipboard`), or headless the runtime's own (`MemoryClipboard`); the gamepads' motors
  the window system's, or headless none (`WindowSystem.Gamepads.none`) — no window system, no pad.
- **`windows_made` counts the windows as each is finished**, and `destroyWindows` takes exactly that
  many, last first — the unwind for a failed `init` and `deinit` alike; `offscreens_made` the same for
  a headless run's targets, both taken by `destroyCanvases`. A window whose surface fails
  is destroyed where it was made, being not yet counted. The `errdefer` names `runtime`, as below.
- **Closing a window ends the program unless the app asks** (`on_close = .ask`): then
  `window_quit` reaches its `onEvent` and the program ends when `onUpdate` returns `.quit`. The
  editor's guard against losing unsaved edits is the case.
- **The platform must provide what the app declares, checked at compile time**: canvases need a
  window system and presentation; the device or an `onRender` needs rendering; audio needs audio. A headless app
  (`Runtime(.{ .app = Headless, .platform = .{}, .windows = &.{}, .start_scene = null })`) is
  instantiated in a `comptime` block so the no-GPU paths cannot rot unseen, since no app in the tree
  is headless — **and its `init` is named there too**: Zig analyses a method only when something refers to it, so the instantiation
  alone leaves the headless startup uncompiled.
- **`init` builds every subsystem straight into `runtime`, and every `errdefer` names
  `runtime.<field>` — never a local.** The backends hold their hash maps and array lists *by value*,
  so the moment a local is copied into `runtime` the two stop sharing state: anything allocated
  through `runtime.gpu` afterwards — by the asset manager, or by the app inside `initApplication` —
  grows maps whose headers the local never sees. Unwinding through the local frees the stale headers
  and leaks the rest — for a failing `onInit`, whatever it made inside `ResourceManager` and
  `TransferContext`.
  - `gpuContext()` must come from `runtime.gpu`, since it is a fat pointer into it — and so must every
    errdefer, which is the easy half to miss.
  - Not locals assigned at the end with a second set of errdefers naming `runtime`: an `errdefer`
    cannot be canceled, so both sets would run and double-free.
  - `shutdown.install` takes `&runtime.is_running`, so it comes *after* the struct assignment, which
    would otherwise overwrite the value the handler was handed; and its `errdefer uninstall` keeps a
    failed init from leaving a signal handler pointing at memory `allocator.destroy(runtime)` has
    released.
  - The unwind path waits for device idle, matching `deinit`. The app submits nothing during
    `onInit`, but it does create GPU resources and the unwind destroys the device.
- **Startup order: the GPU library, the window system told where it is, the window system, the GPU
  backend.** A backend whose entry points are resolved from a library it opens hands that library to
  the window system before the window system starts (`connectWindowSystem`), and the GPU backend comes
  last because it is started with the window system. Teardown is the reverse, the library last.
  Metal is a framework the program links, so its `open` and `connectWindowSystem` do nothing
  (`platform/gpu/metal.zig`).
- **`gpu_bootstrap` is a field, not a local.** It owns what the backend opened first — a library its
  entry points are resolved from, where it has one — so it must outlive `gpu` and be closed after it;
  a local would go out of scope at the end of `init` and leave the library open for the process's
  life. `deinit` closes it after
  `gpu.deinit()`; closing it earlier would unload the code behind every function pointer still
  reachable.
- **A program is built on one GPU backend, its target's** (`install_options.gpu`, `build/app/App.zig`):
  Metal, on macOS, the one target `main` builds for — Vulkan, on Windows and Linux, is the
  `vulkan-glfw` branch's. `platform/gpu_backend.zig` selects that backend's part in `platform/gpu/`
  (`metal.zig`), which opens its library where it has one, starts it, and meets the window system —
  surfaces from windows — through the `*_integration` module for the pair. Every part has the same
  declarations, and the runtime holds the backend's own type, never a union of every backend: a union
  names every backend's types, so a program would compile and link every backend, their libraries
  included. `App.create` gives the runtime the chosen backend's modules alone (`build/CLAUDE.md`).
  **The window system is chosen the same way** (`install_options.window_system`):
  `platform/window_system.zig` selects its part in `platform/window_system/` (`cocoa.zig`; GLFW's is
  the `vulkan-glfw` branch's) — its backend and the driver that runs the program on it — and
  a program's `Desc` says only that it has one (`.window_system = .{}`).
- **Audio is made only for an app declaring it** (`Declaration.audio`), and the platform must
  configure it (`Config.audio`), checked at compile time: an app saying `false` has no mixer and opens
  no output, whatever its platform says. The output is the target's, chosen as the GPU backend is
  (`install_options.audio`, `platform/audio_backend.zig` selecting its part in `platform/audio/`,
  `coreaudio.zig`). The runtime wires the two, which know nothing of each other
  (`src/coreaudio/CLAUDE.md`): the output is made for the mixer's format (`Mixer.rate`,
  `Mixer.channels`) and calls `Mixer.render` on its audio thread (`renderMixer`); the app is handed
  the mixer's `audio()`, rooted at its root bus; `pump` runs once a frame, after the loads finish and
  before the steps, so an update sees the voices that ended as ended.
  - **Made before the asset manager, freed after it**: `init` makes the mixer, the output for it and
    starts it, into `runtime` with `errdefer`s on its fields as for every subsystem; the mixer and the
    output are fields because each holds the other's address — the output the mixer's, the app's
    `Audio` the mixer's, a device's unit the output's once started — so neither may move. The asset
    manager is between them because what it loads may play: it makes the sounds it loads in the
    mixer's `audio()` and destroys them as they are unloaded, its own `deinit` included.
  - **Teardown is the app's `onDeinit`, then the output stopped, then the asset manager, then the
    mixer.** A device's `Output.deinit` stops the unit first and returns once no render runs, which lets
    the mixer go; the mixer drains what its queues still hold — a sound destroyed and not yet let go —
    so nothing the app made outlives it.
  - **One thread for every call**: the mixer is made on the thread `init` runs on, which is the one the
    frames run on under every driver, and it asserts every call is made there (`src/mixer/CLAUDE.md`).
  - **The silent output** (`platform/audio/SilentOutput.zig`, every target's): the mixer rendered on
    the program's own thread, at the start of each frame before `pump`, for the time since the last
    frame — the `shown_at` the frame is handed — into a scratch buffer it discards. Voices advance and
    end, the command ring is drained and `pump` collects, so every audio call the app makes behaves as
    it does with a device, its slots coming back as they would; nothing is heard. The runtime holds an
    `AudioOutput`, a device or the silent output, chosen at `init`; other errors of the device's
    output still fail `init`.
    - **Every headless run plays through it, and opens no device even where there is one**: a
      headless run is for CI, tests and agents, and must never make a sound. Under `EGG9_HEADLESS=fast`
      the time is the simulated clock's, one step a frame, so the audio is as deterministic as the rest
      of the run.
    - **A machine with no output device plays through it** (`error.OutputDeviceMissing`, which the
      runtime's part of the output turns into `null`, `audio/coreaudio.zig`'s `initOutput`), logged
      once at `.warn`, and the program runs on. **Not a failed `init`, as a machine with no GPU is for an
      app declaring the device**: a game with no sound is still the game, where one with no device
      draws nothing. The fallback is logged, since nobody else knows it was taken.
    - **The time is counted from the first frame** and the frames' remainder carried, so the frames
      rendered keep to the time passed however finely frames cut it; a time before the latest renders
      nothing, as `FixedStep` owes nothing for one. **At most a second a frame** (`max_gap`): a program
      stopped in a debugger does not spend its next frame mixing what nobody hears. Not the device's own
      clock or a thread of its own: a thread would be a device with no output, and the frame's time is
      what a simulated clock makes deterministic.
    - **Its tests** run a real mixer with no device: a one-shot ending by the time passed and its slot
      coming back, exactly a step's frames a frame on a clock a step a frame, fractions of a frame
      added up, a time before the latest and a gap past the most.
- **`platform/shutdown.zig` installs a signal handler** so `SIGINT` or `SIGTERM` flips `is_running`,
  which the driver reads after each frame — what the
  smoke test under `### Verifying changes` in the root `CLAUDE.md` relies on.

## Headless (`platform/headless.zig`)

- **Any program runs with no window when its environment asks** (`EGG9_HEADLESS`): no window system
  starts — no application, no window, no display link, no surface — and each canvas its app declares is
  an offscreen color target (`presentation/CanvasOffscreen.zig`) answering as the window its program's
  `Desc.windows` gives it on a display of scale `EGG9_HEADLESS_SCALE` (1 unset): its window size the
  window's points, its framebuffer and target those times the scale in pixels, its content scale the
  scale; a window's format (8-bit sRGB, BGRA), `readable` so a capture copies it, its cursor calls doing
  nothing. **The scale is what makes a capture match what a player sees**: a world camera's
  `fixed_scale` counts pixels, so a window on a Retina display shows twice the world across that one at
  scale 1 does; at `EGG9_HEADLESS_SCALE=2` the world and the screen layer are framed as on a Retina
  display. Read where the canvases are made, not by the loop: it is the canvas's, not the driver's.
  The app renders into it each frame as into a surface. What it is for: a game reviewed, tested or
  driven by a script, CI or an agent from a shell, with no display and no unlocked screen, its frames
  written by the captures (`EGG9_CAPTURE_DIR`, `EGG9_CAPTURE_EVERY`).
  - **A run-time choice of the host, not a build option or a declaration.** An app declares canvases
    and whoever runs it provides them (`src/application/CLAUDE.md`); the editor already provides them
    offscreen. So headless is how the runtime provides them on one launch, and like a capture run it
    is read from the environment — a decision made by whoever starts the program, the same binary the
    editor's `egg9 build <project> install` made, with no rebuild. Not a `-D` option, which would make
    the game a different program to build before it could be reviewed; not a `Desc` or `Declaration`
    field, which would make it the program's or the app's.
  - **`main.zig` reads it before any window system starts** (`headless.fromEnviron`, a `loop.Run`), and
    hands a headless run to the loop driver (`platform/loop.zig`) rather than the window system's,
    with no display to ask (`findDisplayPeriod` null); `Runtime.init` is told (`headless`) and starts
    the GPU backend with no window system (`gpu_backend.start(…, null, …)`), as the device tests do. A
    platform with a window system compiles both paths and chooses at `init`; one with none is headless
    whatever the environment says, its clock and frame count still the environment's.
  - **`1` runs at the app's own pace**: the loop's real clock, every frame shown, so after each it waits
    until the next step is owed — a frame a step. **`fast` runs on a simulated clock**
    (`loop.Run.Clock.simulated`): each frame handed a time exactly one step after the last, from zero,
    and no wait, so `FixedStep` owes exactly one step a frame, drawn at a fraction of 0 — as fast as the
    machine goes, and the same steps on every run, which is what makes a capture compared between runs
    mean anything. The clock is the driver's, not the runtime's: `FixedStep` is fed a time either way.
  - **`EGG9_HEADLESS_FRAMES` ends the run after that many frames**, counted by the loop, which then
    stops the program as cleanly as an app's `.quit`, and tells the last of them it is (`runFrame`'s
    `is_last`; a window system's driver, knowing no count, never does). A signal still ends a run
    without it.
  - **`EGG9_HEADLESS_DRAW=captures` draws only the frames something captures, and the run's last**
    (`headless.Draw`, `Capture.isDrawn`): a frame the capture run is due on, the one after the app
    asked for a capture — asked by a step, so known before the frame draws — and a frame after which
    the program ends — the loop's last, a quit asked, a signal seen by then — so its final state is
    drawn. Any other frame runs everything else a frame does — events, loads finished, the mixer
    pumped, every step owed, uploads flushed — and neither calls `onRender` nor begins, submits or
    presents anything: the device sees no frame at all. What it is for: a run on the simulated clock
    is the GPU's pace, the main thread waiting for a frame slot while the GPU draws the frames in
    flight, so a scripted run that captures a few frames spends most of its time drawing ones nobody
    sees. `all`, the default, draws every frame; another value is a warning and `all`, as the others.
    - **Every headless frame counts, drawn or not** — toward `EGG9_HEADLESS_FRAMES` and toward the
      capture run's schedule alike (`Capture.countUndrawn`), so the Nth file is the frame a run drawing
      every frame writes there, and under `fast` the same image: an undrawn frame changes nothing the
      steps see. A game whose `onRender` does more than draw sees it only on the frames drawn; draws for
      one frame are made in `onRender`, as the engine's renderers ask, never piled up by a step.
    - **Nothing of the device waits for a frame that is not drawn**: a resource destroyed is freed by
      the next destroy once its submissions have run, and staging by the next write once its batch has
      — neither needs a frame begun (`src/metal/tests/frames.zig`). A drawn frame waits for its slot
      as every frame does.
    - **Read by the runtime, not the loop**, as the scale is: whether a frame draws is the frame's
      (`runFrame`), and the loop only counts frames. Not a `Run` field: the loop would carry a value
      it never reads.
  - **A bad value is bad input**, a warning (root `CLAUDE.md`, the levels): another value of
    `EGG9_HEADLESS` and the program runs in its windows, as if unset; `EGG9_HEADLESS_FRAMES` set alone
    is ignored; a count that is no whole number from 1 leaves the run without a limit — as a capture
    run's bad count is handled.
  - **No events**: nothing feeds the window system's events, so input reaches the app only as it makes
    it — an app driving itself through its own `InputState`. **A clipboard of its own**
    (`presentation/MemoryClipboard.zig`): an app declaring a canvas is promised one
    (`Context.init`'s assertion, `library`'s `MissingClipboard`), and with no window system there is
    no system clipboard to own — nor one an automated run should write over. **No sound**: an app
    declaring audio plays through the silent output, never the device (above).
  - **Its tests**: the environment's values, the simulated clock and which frames a run drawing its
    captures draws are unit tests (`platform/headless.zig`, `platform/loop.zig`,
    `presentation/Capture.zig`); the canvas, a frame captured from it and a run drawing only its
    captures on a real device are `presentation/headless_test.zig`, rooted at `device_tests.zig` in
    `zig build test-gpu`.
    The `Runtime` itself has no test of its own — a per-app template — so the smoke test under the root
    `CLAUDE.md`'s `### Verifying changes`, run headless, is what drives it whole.

## The asset manager (`asset_manager/`)

- **The runtime asset loader, which is its own `core.Assets`** (`Manager.assets()`), so an `Assets`
  needs no runtime around it: a headless test holding a manager hands an engine helper (`AssetSet`)
  the real interface, with no fake of every entry. **The runtime owns the manager because *where
  assets live on disk* is a packaging concern**, decided by the install layout rather than the app:
  `install_root.findInstallRoot` resolves `install_options.assets_subpath` against the executable's own
  directory, so an install keeps working after it is copied. Loading is explicit and cached; texture
  format comes from `texture.MetaData.color_space`. The manager is constructed **after**
  `runtime.* = …`, since `gpuContext()` is a fat pointer into `runtime.gpu`.
- **A load's work runs through `std.Io`, never a thread pool of the manager's own.** The first
  `load*` copies what it needs of its manifest entry (`Job`: the resolved path, the metadata it
  reads) and starts `io.async(work, …)`, which reads and parses into a
  `Pending` entry and sets its `done` flag last. Whatever `Io` the program runs on decides where:
  a threaded one's pool, or within the call when no thread is free or the `Io` is single-threaded —
  today's synchronous loading, exactly; an event loop's fibers, which the frame loop lets run at
  its `frame_end_time.wait(io)`. Nothing of the device is touched off the manager's thread:
  `finishLoads`, which the runtime calls once a frame before the update, and `wait` and `status`,
  finish a done load — creating its textures and staging their uploads — so the backend stays
  single-threaded.
  - **The work touches only its job, `io` and the allocator**, so the allocator handed to the
    manager must be thread-safe (the runtime's general-purpose allocator is). A reload replaces the
    manifest under a load still working; the job's copy is why that is safe, and a reload finishes
    every such load first, so what it read is compared like the rest.
  - **A flag per load, not an `Io.Queue` of results.** A future cannot be asked whether it is done
    without blocking, so the work sets an atomic flag the manager reads; and a bounded queue would
    deadlock where the work runs within the call — a single-threaded `Io` — and finds it full. Each
    future is awaited once its flag is set, which returns at once and releases the task.
  - **The last unload of a load still working abandons it**: `Future.cancel` asks the work to stop
    at its next cancelation point — a file read — and returns once it has stopped either way; what
    it made is freed. The read it stopped at fails with `error.Canceled`, which no read path logs:
    no fault of the file's.
- **Each entry is `Counted`: a reference count and its state — the load still working, the
  resource, or the error its load failed with.** Every `load*` starts with `addReference`, which turns a repeat load into a lookup,
  and the first load records one reference whatever its read did; `unload` frees at zero. A reload
  reads a failed entry again whatever changed, since the build may have mended it. `deinit` frees everything whatever its count — the owners are
  going away with the manager. Why loads are counted: `src/core/CLAUDE.md`.

### Color spaces

- **Color textures must declare `color_space: srgb`, not `linear`.** The scene target is linear
  fp16 and the post pass (`PostPass`) encodes to the display's format exactly once, at the end of the
  frame — so everything *entering* the scene has to be linear already. A texture declared `linear`
  loads as `r8g8b8a8_unorm`, which means its sRGB-authored bytes are sampled *without* decode, land in
  the scene still gamma-encoded, and are then encoded a second time on the way to the surface — every
  color is sRGB-encoded twice and the image comes out washed out, bright and flat. Declaring `srgb`
  loads `r8g8b8a8_srgb`, so the hardware decodes on sample: the round trip is exact and blending
  happens in linear space, which is where it belongs. `src/engine/CLAUDE.md` holds why the scene format
  is pinned to linear fp16 rather than inherited from the surface.
  - `linear` is for data that is not color — normal maps, masks, roughness — where the bytes mean
    what they say and a gamma curve would corrupt them.
  - **This is invisible from either side alone**: the registry looks reasonable, the render targets
    look reasonable, and the result is a plausible image that is merely *wrong* — most visibly on art
    with real mid-tones. That is why `asset-reg add` prints every field it wrote, `color_space`
    (which defaults to `linear`) included (`src/tools/asset_registry/CLAUDE.md`).
- **Every image is a baked texture, read in the format it was baked in** (`asset.TextureImage`,
  `prepareImage`): the format is the color space's and the compression's, checked against what the
  asset's metadata says (`asset.TextureImage.chooseColorFormat`) — a texture's or an atlas's
  `color_space` and `compression`, a normal map's linear, a font page's `r8_unorm` — and an
  artifact in another was baked from other metadata, refused as `error.TextureImageFormatMismatch`
  rather than drawn in the wrong encoding; one that is no baked texture at all — a PNG where an
  artifact should be — is refused by the format's own error (`TextureImageUnrecognized`, …), each
  logged with the file. A mesh's pages are checked by nothing but themselves: their role decided the
  format (below).
- **An atlas's normal map is loaded linear whatever its atlas's `color_space` says**
  (`atlas.MetaData.normal_map`): the page beside it is color and the normal map never is, so one
  setting cannot serve both. It is baked as deep as the page, refused if its size is not the page's
  (`error.AtlasNormalPageSizeMismatch`, logged with both), and owned by the atlas — destroyed with it,
  waited for with it, and `atlas()` is `null` until both are resident.
- **A font's page is `r8_unorm`**: a distance is data, not color — decoding it as sRGB would move
  every edge, the color-space trap in the other direction — and one byte a texel, since it is one
  number. Headless, a font load is `error.AssetNeedsGpu`, as an atlas's.
- **A mesh's pages are each in the color space their role says**: the baker decided it — sRGB for a
  base color or an emissive, linear for normals, occlusion, metallic and roughness — since one image
  file says nothing of it, and wrote it into the page.
- **A mesh's buffer is checked before anything reaches the device** (`MeshLayout.validateBuffer`):
  read one byte past the size its counts make, so a longer file is told from one of the right size,
  then every index against its vertices and every cluster against the indices — the size refused as
  `error.MeshBufferSizeMismatch`, an index as `error.MeshIndexOutOfRange`, a cluster as
  `error.MeshClusterInvalid`, logged with the file. Its vertices go into a static storage buffer, its
  levels' indices into a static index buffer, and its clusters with the indices they name — from the
  lowest any names — and their triangles into a static storage buffer of their own, staged with its pages; the ticket read
  after the last write covers every one, so one ticket says the whole mesh is resident. **Not the
  indices whole in both**: a cluster's vertices are read by address, which an index buffer has not
  got, and a level's by the index buffer, so each holds what is read from it.
- **An upload that finds the staging budget spent waits for the writes ahead of it** (`uploadBytes`,
  `uploadLevels`, `waitForStaging`): everything staged so far sent and waited for, then the write asked
  again. Staging is held until the batch holding it is sent, which is the frame's flush, so several
  large meshes finished in one frame — a scanned scene's — fill the backend's budget between two
  flushes; refused instead, whichever load came last failed, at random. A wait on the transfer queue,
  not a frame: this is the load's finishing, already off any frame's budget.
- **A sound is read off the thread and made on it** (`loadSound`, `readSound`): its work reads the
  baked clip (`asset.SoundClip`), checks it whole — refused by the format's name, logged with the file —
  and reads its frames out as samples; finishing it hands them to the mixer (`core.Audio.createSound`,
  which copies them), on the manager's thread, the one the mixer asks every call on. The clip's checks
  are the mixer's bounds, so making it fails only for want of memory. **The sound is the asset's**:
  its last unload destroys it, and a reload that changed it makes the new one and destroys the old,
  each stopping its voices — an app holding a voice of it sees `isPlaying` go false and resolves the
  asset again when `revision` moves. A queue to the audio thread too full to take the destroy is a
  warning, and the sound is the mixer's to free when it goes.
  - **The manager is handed an `Audio`, or `null`** (`Manager.init`'s `audio`): a run-time value, not
    a compile-time gate like the GPU's, because whether a program has audio is its app's declaration
    as well as its platform's config, and a tool or test manager has none. With `null` a sound's load
    is refused at once, taking no reference (`error.AssetNeedsAudio`), as a GPU-less manager refuses a
    texture's. The runtime hands it the mixer's root view, made before it and freed after it.
- **A collision mesh is read into memory and checked whole** (`CollisionMeshLayout.validateBuffer`),
  read one byte past the size its counts make as a mesh's buffer is, into an allocation aligned for the
  numbers it is read as in place (`readFileAllocOptions`), and handed out as its parts. No device: it
  loads headless, and a reload compares its buffer as a mesh's.
- **A mesh's triangles are read beside the mesh, in a map of their own** (`loadMeshTriangles`,
  `triangles`): the layout and buffer read and checked as a mesh's load reads them (`readMeshFiles`, one
  reading for both), the positions and indices copied out and the rest freed, counted apart from the
  mesh and held back from another root as any load is (`openRoot`). Read within the call, not through
  `Io` as the rest are: a CPU read of what is usually a mesh already built, asked for by a click, and
  with nothing to finish on the device. A reload reads them again when their layout or buffer changed.

### Mip levels

- **A texture's mip levels are in its artifact, made by the baker** (`src/tools/asset_baker/CLAUDE.md`,
  textures): the load reads the file, checks it and copies every level into the one write the
  transfer queue makes. Nothing is decoded or filtered at load, so a debug build loads as fast as a
  release one — what a build makes once is not made again by every run.
  - **Not a blit chain on the GPU.** Levels made on the GPU need an operation the interface has not
    got, filtered as the driver chooses rather than weighted by alpha, and a compressed format — the
    next step for textures — cannot be filtered at load at all.

### Reloading

- **`reloadChanged` reads the manifest again and, for each loaded asset whose files or metadata
  changed, reads it again in place** — the same `read` a first load does — keeping its count; the old
  resource is released (a texture freed once no frame in flight samples it) and a
  tilemap, a rig and a rig clip keep their pointers, their contents replaced (`Parsed`). `revision` moves when anything was replaced. An
  asset the new manifest lacks is kept, with a warning; one that fails to read is kept as it was. A
  shader's `entry_point` is the manager's own copy, since the manifest it came from is replaced.
  - **Out of memory, a reload changes nothing.** Every changed asset is read under the new manifest
    before any is replaced, and the old manifest is put back if one cannot be: kept under the new
    one, an asset left unread would never be compared again. `reloadIfChanged` then forgets the
    manifest's time, so the next second tries again, and the runtime logs the failure.
  - **Changed is decided by content, not by path**: a default build's artifacts are one cache
    directory named for its contents (`createArtifacts`' `WriteFile`), so one changed artifact moves
    every path, and the old files, still in the cache, are compared with the new byte for byte. A
    packaged install's paths never move, so it never reloads — reloading is a development loop.
- **`openRoot` serves another artifact root** (`core.Assets.openRoot`): refused while anything is
  loaded, the new manifest read before the old is dropped. Tested headless on two roots — refused with
  an asset loaded, then the other root's scene read, then a root with no manifest refused and the
  second still served.
- **The runtime asks once a second, and only for an app declaring `reload_assets`**
  (`Runtime.watchAssets`, before the update that may see the revision move): a stat of the manifest,
  then a reload when its time changed (`Manager.reloadIfChanged`). **Polled, not watched**: a stat a
  second costs nothing, and file watching is a platform integration of its own on each of three
  platforms. A manifest caught half written is a warning, and waited past: the next install moves its
  time again. Every file the manager cannot read or use is bad input, logged at `.warn` with its path
  (root `CLAUDE.md`, the levels): what follows is its caller's to decide — a startup that cannot read
  its manifest fails, a reload waits past it.

### Tests

- **The manager has headless tests** (`asset_manager/manager_test.zig`, in `zig build test`), rooted
  at `src/runtime/tests.zig` in a module instance of their own (`Modules.tests`' `runtime`), because
  the `runtime` module is a per-app template that needs `install_options` and an `app`, which a test
  has neither of. They run `Manager(.{})` with no GPU against a real artifact root in
  `std.testing.tmpDir` (`testing.zig`, shared as `Manager.testing`, test builds only), whose manifest
  is written with `asset.Manifest`'s own `write`, so the tests cannot drift from the format. They
  cover what works without a GPU — scenes, tilemaps, rigs, rig clips, prefabs and animators, reference counting through them (the
  count is kind-independent, so a tilemap stands for an atlas), a reload on a rebuilt artifact root
  (`testing.rebuildArtifactRoot`: every artifact in a new directory, two of them changed), and a broken
  manifest — and are where a shader load's test belongs. Sounds are made in a real mixer
  (`mixer.Mixer`, no output), rendered in the test to hear what was made.
- **The engine's half is not here**: `AssetSet` against the manager, and `engine.scene2d.load` reading what
  it loads, are `tests/assets/asset_set.zig`, because a test that crosses modules lives under `tests/` and
  the runtime's tests must not import the engine the runtime never names.
