# src/core/

The engine's public, backend-agnostic contract. Higher layers depend on these interfaces, never on
concrete backend types. The root `CLAUDE.md` holds the build commands, the layering diagram and the
project-wide design principles; this file holds the rationale for `core`'s own boundaries. The
contract between an app and whatever runs it — `Declaration`, `Context`, the `on*` methods, `Hosted` — is
not here: it is the `application` module (`src/application/CLAUDE.md`).

Key pieces:

- `gpu/` — `Gpu.Context` (the backend-agnostic GPU abstraction: buffers, textures,
  pipelines, samplers, shader data, offscreen render targets).
  - **There is no `CommandPool` handle.** It was one
    — every render system created its own and passed it to `Frame.commandBuffer` — and the giveaway
    was that `createCommandPool` took **no parameters at all**: one queue family, one set of flags,
    so no two pools in the engine could differ. A resource type with nothing to differ by, that
    every consumer creates exactly one of, is a service wearing a handle. Contrast
    `createShaderDataSetPool`, which takes capacities and a bindless flag and so is genuinely owned.
  - Per-system pools also bought nothing they appeared to. Vulkan pools are **externally
    synchronised**, so the granularity that matters is one per (thread × frame slot) — two systems
    on one thread wasted a pool, and one system recording from two threads would have raced. The
    cost was a `vkResetCommandPool` per system per frame, since
    `resetCommandPools` iterated the whole map. `RenderContext` now owns one directly.
  - `CommandBuffer` is an **interface**, not a handle, deliberately: draws are the
    highest-frequency calls in the API, and a handle would put a hash-map lookup on every one.
    Handles are for things the backend owns across frames; interfaces are for scoped recorders.
  - **A method that declares an error must return it. Never `assert(false, …)` then `return`.**
    `utils.assert` compiles to nothing in ReleaseFast and ReleaseSmall, so that pattern is a no-op
    followed by a silent early return. `bindPipeline` and `bindShaderData` had it for a missing
    handle, which meant a release build bound nothing and drew anyway — a wrong frame with no
    diagnostic. `bindVertexBuffer`/`bindIndexBuffer` were the other failure of the same kind,
    `std.debug.panic` where the signature promised an error, so the error was unreachable in *every*
    mode. All four reach the app through vtab entries declared `anyerror!void`, and both consumers
    already wrote `try`; the channel was declared, plumbed, and unused. `assert` is for invariants
    no caller can break — `Swapchain.attachment`'s index came from `acquireNextImageKHR`, and
    `FrameContext`'s acquired-target count is structural. A missing handle is not one of those.
  - **A `void` cleanup path logs; it does not assert.** The second half of the same rule, for the case
    where there genuinely is no error channel. `cancelBufferWrite`/`cancelFrameBufferWrite`/
    `cancelTextureWrite` are what an `errdefer` calls, so they must not fail — and they used to
    `assert(false, …)` on a stale or wrong-kind handle, which is a no-op in ReleaseFast. Worse than a
    no-op on the wrong-kind arms: those skip `transfer_ctx.cancelWrite`, so the staging allocation is
    never handed back and a release build leaks staging memory where Debug panics. They log the handle
    and the error now. Verified by cancelling one write handle twice in a ReleaseFast build:
    `error.StaleWriteHandle` appears where there was silence (`error.StaleHandle` now: the write store
    is `utils.SlotMap(.gpu_write, …)`, `Gpu.Write.Handle` its handle).
  - `OffscreenTarget` is a render target the engine owns — a depth buffer, or colour for a later
    pass to sample. One handle stands for one image **per frame in flight**; the backend picks the
    right one, so two frames never write the same image. `Desc.format` decides depth vs colour — and
    decides the *attachment usage* too, which is why a target named in the wrong slot of
    `RenderPass.Desc` is `error.NotAColorAttachment`/`NotADepthStencilAttachment`. `RenderPass` used
    to hardcode `.depth_attachment` for every non-colour format, so a stencil-only target was
    transitioned as depth, and `Image.Usage.stencil_attachment` had no producer that any caller could
    reach.
  - **`Limits` is nine fields, not a transcription of `VkPhysicalDeviceLimits`.** It was the latter —
    a `_per_stage`/`_per_pipeline_layout`/`_per_shader_set` triple per descriptor type, which is
    Vulkan's accounting split and survives translation to nothing — re-derived with a fresh
    `getPhysicalDeviceProperties` on every call, and read by nobody. Each field now is one a consumer
    could act on, and it is queried once in `VulkanCore.init`.
    - `max_bindless_textures` is the one that earns its keep, and it comes from
      `VkPhysicalDeviceDescriptorIndexingProperties`, **not** `VkPhysicalDeviceLimits`. A bindless
      binding is bounded by the *update-after-bind* sampled-image limit — 1,000,000 on an M4 Pro,
      where the ordinary `maxPerStageDescriptorSampledImages` beside it is 256. The backend checks
      `VulkanConfig.max_textures` against it when it starts (and `max_bindless_samplers` against the
      sampler table); those two numbers had been read off a device by hand and nothing had looked
      since. A `p_next` chain that is wired wrong reads 0, so a value of 1,000,000
      coming back is also the test that the query works.
  - **A clear value is an optional, not a union with a `none` arm.** `ClearValue{none, color,
    depth_stencil}` let a depth attachment be handed a *colour* clear value, while the colour
    attachment took a bare `ColorClearValue` and so could not say "load what is there" at all.
    `?ColorClearValue` and `?DepthStencilClearValue` make the first unrepresentable and give the
    colour path the second. The 2D renderer's blit still clears despite covering every pixel — black
    beats stale contents on a dropped draw, which is a decision, not an oversight.
  - **Every texture and sampler has an index in the device's global tables, set 0 of every pipeline
    layout.** `Context.textureIndex`/`samplerIndex` hand out a stable index at creation, valid until
    destruction, the same in every shader (`gpu/bindless.glsl`); a sampled offscreen target holds a
    run of them, one per frame slot, and `CommandBuffer.offscreenTextureIndex` adds the recording
    slot. Binding a pipeline binds the tables; a layout's own sets are 1 and up.
    - **This reverses a recorded decision, and the reason it gave was right about something else.**
      A draft once put `textureTableLayout()`/`textureTableSet()` on `Context`, and that was declined:
      descriptor layouts, sets and pools are Vulkan objects and do not translate to Metal argument
      buffers or D3D12 heaps. The global tables expose none of them — the interface is "a texture has
      an index a shader can use", which every modern API has. The same note named what would force a
      global table: a second consumer of the same indices. There were four by then — the sprite,
      background and blit passes and the ImGui renderer — each with its own layout, pool, sampler and
      slot map, and the backend kept per-set bookkeeping just to place offscreen targets in them.
    - **What it removed**: `TextureTable` and its slot maps, `writeOffscreenTarget` and the run
      placements, cursors and free lists keyed by set, and every render system's per-texture
      descriptor write. An `ImTextureID` is now just a global index plus one.
  - **Readback is `CommandBuffer.copyOffscreenTargetToBuffer` plus `Context.readbackBytes`.** The copy
    is on the recorder for the slot reason above; the read is on `Context` and stalls the device, like
    the stalling `destroy*` calls. `OffscreenTarget.Desc.readable` is opt-in (it adds `transfer_src`
    usage), and `OffscreenTarget.readbackSize` says which formats it supports — colour formats with a
    whole number of bytes per texel (`Format.Color.texelSize`, the one table of texel sizes, which the
    backend's uploads read too; each kept its own) — checked at target creation, so an unsupported
    format fails when the target is made rather than at the first screenshot. Exists for screenshots and
    for `zig build test-golden`.
  - **A texture has `mip_levels`, and one write fills a chain** (`UploadDesc.chain`): `WriteDesc.levels`
    holds a slice per level, each tight, written as rows like level 0. `Texture.computeLevelSize` and
    `countLevels` are the one statement of a chain's sizes. One write rather than one per level, so an
    image is transitioned whole and the backend keeps one usage per image, not per level. A chain is
    written whole: its smaller levels have no region of their own to aim at.
    - **`UploadDesc` is a union, `region` or `chain`**, so a chain with a row pitch or one covering
      less than its texture cannot be asked for. It was a struct of a size, a pitch and a level count,
      and the backend refused two of their combinations by name (`MipChainNotWhole`, a pitch on a
      chain) — and `uploadTextureSlice` a third. The levels are a `utils.BoundedArray`, not an array
      and a count beside it.
  - **A sampler blends between levels by `mipmap_filter`, and reaches every level a texture has.**
    No LOD fields: a texture of one level clamps itself, so unclamping changed nothing that existed —
    the sampler used to pin `max_lod` to 0, which would have hidden every level made since.
  - **`pendingUploadTicket` names the *next* transfer submission.** Read it after staging and *before*
    `flushUploads`, as `AssetManager` does at load time. Read after the flush, it names a submission
    that has not been made, and a loop waiting for `completedUploads` to reach it spins forever — the
    golden test's first draft did exactly that.
  - **`gpuAddress` exists on both `Context` and `CommandBuffer`, split the way buffer writes are.**
    A static `.storage` buffer has one address and `Context` hands it out; a dynamic one has one per
    frame slot and only the recorder can say which, so `Context` rejects it with
    `error.DynamicBufferNeedsFrameScopedWrite`. The name is backend-neutral on purpose: Vulkan's
    buffer device address, Metal's `gpuAddress` and D3D12's GPU virtual address are the same idea, and
    the shader side (`GL_EXT_buffer_reference`) is a pointer, not a binding. Only `.storage` is
    addressable — every storage buffer is, so there is no second flag that has to agree with the
    binding.
  - **The backend mints the handle a `create*` returns — a reversal.** The wrappers here minted it
    (`Buffer.Handle.next()`) and handed it down, so the counter lived in whichever binary called: one
    while everything was one executable. A game loaded into the editor as a dynamic library is a second
    binary, with a second counter per handle type starting at zero, and its first texture would have
    collided with the editor's first in the one backend's map. The vtable's `create*` entries return the
    handle now, as the window system's `create_window` does. The runtime still mints a surface's
    handle, and a viewport its canvas id: both are made by the host, never by a loaded game.
  - **`allocateShaderDataSet` returns `error.ShaderDataSetPoolFull`, not an absence.** "Pool is full"
    used to travel up as `null`, then a vtab `bool`, then an optional on `Context` — and both engine
    callers wrote `orelse return error.ShaderDataSetPoolFull`. An optional whose every consumer
    converts it to an error is an error.
- `assets/` — `Assets`, the asset service an app is handed (`application.Context.assets`). A
  fat-pointer interface, implemented by the runtime's manager (`src/runtime/`) — `core` cannot import
  `runtime`, so the interface has to live here — and by whatever a host serves what it runs over that:
  the editor's `TileEdits.assets()`, answering the maps being painted, and `play/ServedScene`, the
  scene being edited.
  - **One type for every config — a reversal.** It was `Assets(config)`, so that a texture or atlas
    operation in an app without a GPU was a compile error. The gate read one bit of the config, and
    the type it made forced the config onto everything holding one: `AtlasSet`, `TilemapSet`,
    `Scene.loadAsset`, `tilemap.buildQuads`, the game interface's `Services` and so every game
    (`Game(config)`), which became a different type under two configs that differed in anything —
    window size limits, frames in flight. Without a GPU the texture and atlas loads now fail with
    **`error.NeedsGpu`** and their accessors return `null`; the manager fills those entries
    (`Manager.NoGpu`). A named error rather than a no-op: an app run by a GPU-less host has to know it
    is headless anyway — it creates renderers and is handed a device — and one that forgot would pass
    a no-op load and fail later in `resolve`, far from the cause. Headless-tested, both entries
    inverted.
  - **Loading and access are separate, deliberately.** `loadTexture`/`loadShader` carry the cost
    and the failure (decode, GPU upload, missing file). `texture`/`shaderCode` never load and never
    fail — they return `null` when the asset isn't resident. Don't "helpfully" make access lazy again: that is what forces callers to resolve
    once and hold the *resource* handle, which in turn makes an asset impossible to unload or
    hot-reload without finding every holder. Per-use resolution keeps the manager the single
    point of indirection, and is only safe because resolving can't trigger a mid-frame decode.
    Callers are expected to substitute a placeholder on `null`. **There is no engine-provided one**
    — `BatchRenderer` used to hold a 1x1 white texture, but it only ever padded unused descriptor
    slots and was never reachable, and bindless removed the padding. A real placeholder would be a
    deliberate addition with an accessor.
  - **Scenes follow the shader pattern: `loadScene` reads, `sceneBytes` hands back bytes.** Both work
    without a GPU. Bytes, not a parsed scene, because `core` cannot see `engine.scene`, whose
    components are what a scene's fields are — an app calls `engine.scene.loadAsset`, or
    `Scene.parse` on the bytes. Bytes, not a `*std.Io.Reader`, because an accessor
    that may be called any number of times must not hand out a shared, stateful cursor. `parse`
    copies everything it needs, so an app can `unload` the bytes straight after; they stay resident
    otherwise, like shader code, for a re-parse or a later hot-reload.
  - **Tilemaps are parsed here, unlike scenes: `loadTilemap` reads and parses, `tilemap` hands back
    the parsed `*const asset.Tilemap`.** The difference is where the format lives: a tilemap's is
    `asset`'s own (`format/Tilemap.zig`, pure `std`), so `core` can read it and the build has already
    validated it, where a scene's belongs to `engine`. Headless like scenes. The tileset atlas it
    names is *not* loaded with it — whoever draws the tilemap loads that through an `AssetSet`, which
    owns the atlas's lifetime.
  - **`revision()` says when what is loaded was replaced** — a reload after a build, which only an
    app declaring `reload_assets` gets (`src/application/CLAUDE.md`). What an accessor hands out — a
    texture's handle, an atlas's layout, a scene's bytes — is valid until it moves; a tilemap's
    pointer is kept through a reload, its contents replaced, as the editor's tile overlay keeps one.
    A number rather than a callback: the app already resolves per use, so it needs only to know when
    whatever it built from an asset (quads, parsed prefabs) must be built again, and a callback would
    fire from inside the runtime's loop in the middle of nothing the app controls. The editor's
    overlays forward it like any entry (`assets_overlay`, which now forwards entries taking no handle).
  - **A loaded asset is immutable — a reversal.** `AssetEdits.replaceTilemap` used to swap a loaded
    map's cells in place, for the editor's tile brush: an interface in `core`, an implementation in the
    runtime's manager, a `RuntimeContext.assetEdits()` accessor and a sync step in the editor, so that a
    shared, counted asset could change under every holder, and `tilemap()`'s pointer was valid "until
    unloaded or replaced". It was judged by whether a game could reach it (it had moved off `Assets`
    so a hosted game could not), when the question was whether the mutation should exist at all. It
    should not: **a host decides what its app sees** — as it already does for input — so the editor
    hands its game, and its own drawing, an `Assets` over the runtime's that answers the maps it is
    painting from its own edits and forwards everything else, loads and unloads included
    (`editor/src/document/TileEdits.zig`). That second implementation is also what keeps `Assets` an
    interface. A reload is not a mutation through the interface either: the manager reads its own
    files again, and an app that asked for it sees `revision` move.
  - Loads are **kind-typed** (`loadTexture`, not `load(Handle)`), so a load names what it returns and
    takes the handle of its own kind. They were kind-typed also so the GPU gate could be a
    `@compileError`; that gate is a named error now (above).
  - **Loads are counted — a reversal.** The first load does the work, each later one takes another
    reference and returns at once, and `unload` drops one; the asset is freed with the last. Loads
    used to be idempotent with no count, so whoever loaded had to unload exactly once *and* never
    unload what another owner still used — a rule every owner could keep only by knowing every other
    owner. That held while one app owned everything. It broke when the editor came to host a game
    (`engine.game`): both resolve sprites from the same atlas through their own `AtlasSet`s, and
    stopping play destroyed the page the editor was still drawing. The game is written to run alone
    and cannot know about its host, so the count lives in the one place both go through.
    - **The rule now: balance every load with exactly one unload, and never unload what you did not
      load.** The count cannot tell owners apart, so an extra unload frees an asset someone else is
      using, and nothing can detect it. Hold the list of what you loaded — `engine.AssetSet` is that list,
      for any kind — rather than asking whether an asset is
      loaded, which says nothing about whose reference it is.
    - **An `errdefer unload` belongs after the load succeeds, never before.** `AtlasSet.load` (now
      `AssetSet`) used to unload on any failure, relying on "unloading what never loaded is a no-op" — true for its own
      failed load, but with a second owner present a failed `loadAtlas` would have given back the
      *other* owner's reference.
    - `unload` of something not loaded is still a no-op, so a count cannot underflow into one that
      swallows a later load.
  - Resource handles are stable from load until the last unload and are **never reused**
    (`DistinctInt.next()` is monotonic), so a stale handle misses rather than aliasing a different
    resource. There is no generation, so holding one past the last unload is the caller's problem —
    another reason to hold the asset handle instead.
- `boundary/` — **errors across a binary boundary.** Zig numbers the global error set per
  compilation, so an error a host's backend returns is, read in a game loaded as a library, a number
  naming some other error — or none, and `@errorName` reads past the library's table. So each
  interface a game calls declares **one explicit error set** — `Gpu.Context.Error`,
  `CommandBuffer.Error` (the device's and the recorder's), `Frame.Error`, `Assets.Error` (the device's,
  reading and decoding a file, and the asset's own), `Canvas.Error` — and every vtable entry returns it.
  - **The implementing side narrows** (`narrow`): an error outside the set becomes `error.Unexpected`,
    its name logged where it happened, since it is otherwise lost. **`implement(VTab, .{…})` builds a
    table from implementations that keep their own error sets** — `anyerror`, inferred — wrapping each
    in a narrowing thunk, so the backend, the asset manager and both canvases changed only their tables;
    the editor's overlays narrow their answers the same way (`narrowing`). Vulkan's extension results
    (`…KHR`, `…EXT`, `…NV`) are left out of the device's set on purpose: they say nothing to a caller.
  - **The receiving side translates** (`receive`): each wrapper hands an error it gets to it, which,
    in a library its host loaded, asks the host's name for the value (`host_error_name`, the host's
    `errorName`, set by the library's entry) and returns the set's member of that name, or
    `error.Unexpected`. Elsewhere it is the error it was handed.
  - **A null check on the error path, not a build option — a departure from the plan.** The plan
    compiled translation only into a library; that would have needed a second instance of every module
    built for the library. A loaded library is the one place `host_error_name` is set, so the check is
    one branch, taken only when a call failed.
  - The sets were enumerated by the compiler, not by hand: each implementation's functions made to
    infer their sets and a temporary `@compileLog` over the vtable printing them.
  - Tested in-file: another binary's numbering translated by name (inverted: by value fails it), a
    name the set lacks received as `Unexpected` (inverted), an implementation's wider error narrowed
    (inverted: narrowing dropping every error fails the asset manager's tests too).
- `rendering/` — the frame-scoped recording API (a move: it was `renderer/`, which said nothing of
  recording and read as a renderer). `rendering.zig` is the namespace; `Renderer` is
  **gone**, replaced by two types:
  - `Frame` is what `onRender` receives. Its only job is `commandBuffer()`, which vends a
    buffer that is already recording. **The app never submits** — the runtime submits every buffer
    vended in a frame, in the order they were vended. It takes **no pool** — see `gpu/` above;
    a compute or transfer family would arrive as an explicit overload beside it rather than by
    giving the default back a parameter.
  - `CommandBuffer` records the work: render passes, binds, draws, scissors, frame-scoped buffer
    writes, `offscreenTextureIndex` and `gpuAddress`. The last three live here rather than on
    `Context` because they need the frame's slot, which only the recorder knows.
  - `RenderPass.Desc.sampled_targets` names the offscreen targets a pass reads. They are
    transitioned to `shader_read` *before* `beginRendering`, which is the only legal point —
    dynamic rendering forbids layout transitions between begin and end, so inferring the
    transition at `bindShaderData` time cannot work.
  - `RenderTarget` is the attachment *reference* (`.surface` or `.offscreen`), not a resource. A
    surface is as much a target as an offscreen image, which is why neither variant is `.target`.
- `window_system/` — `WindowSystem.Context`, windows, events, sizes, the cursor's shape and mode
  (`cursor.zig`) and clipboard, all backend-agnostic. Its events carry input's vocabulary
  (`input/keys.zig`).
  - **Two coordinate spaces, and the API names which one.** `window_resized` and
    `Context.framebufferSize` are in **pixels** — what surfaces and render targets are sized in.
    `WindowSpec.size`, `Context.windowSize` and `cursor_moved` are in **screen coordinates**. On a
    high-DPI display they differ (2× on Retina), and the gap was a real bug: the window helper of the
    time, and the platformer before it, sized the scene target from `WindowSpec.size`, so a Retina display rendered the
    scene at half resolution until the first resize — which on macOS never comes, since GLFW reports
    only *changes*. `Renderer2D` now sizes its scene from its output, the surface, which is in pixels
    by construction. `contentScale` is a third,
    separate number (the display's DPI scale): Windows and X11 report 1.25 or 1.5 while keeping screen
    coordinates equal to pixels, so it is not `framebufferSize / windowSize` there, and UI wants both
    — the ratio to map cursors onto pixels, the scale to rasterize text sharp.
  - **Clipboard and cursor shape are window-system services**, added for the editor's ImGui
    integration and shaped for any UI: `clipboardText`/`setClipboardText` (the returned text is
    valid until the next clipboard call, which is GLFW's own lifetime rule, surfaced rather than
    hidden behind a copy) and `setCursorShape` over the standard ten shapes every desktop offers.
    Nothing ImGui-specific crosses into `core`; the integration maps ImGui's enums onto these.
    Standard cursors are created on first use and destroyed with the backend.
  - Losing focus releases everything held: no window system reports a key coming up while
    unfocused, so without `window_focus_changed` a key held at that moment stays down forever.
  - **`Canvas` is a place an app draws, as its host provides it — an interface, not the backend's
    window.** Its target (asked for each frame, never kept, since a host may replace it), its sizes
    and scale, its cursor, and an `id` the events for it carry. It was `Output`, a name that said
    nothing of a size or a pointer (`src/application/CLAUDE.md`). The runtime implements it over a
    window and its surface (`src/runtime/presentation/CanvasWindow.zig`); a host showing an app inside
    its own UI implements it over a panel. That is a second real implementation, as the editor's
    `Assets` overlay is, not the test fake `Gpu.Context` must never have — and six entries, not forty.
    **Each entry takes only its context**, which is the canvas: it took the window handle too, which a
    viewport ignored and the runtime, with one context for every window, had to look its surface up
    by. `imgui.Gui` draws on one, so the UI works on whatever it is handed.
  - **`Clipboard` is a view, not an interface**: one clipboard, which no host has reason to answer
    differently, so a host hands what it runs its own. It names a window only because X11 and Wayland
    tie clipboard ownership to one.
- `input/` — `Input`, the polled state an app's `onUpdate` is handed by whatever runs it;
  `InputState`, the fold that fills it (`application.Hosted` keeps one per app); and the vocabulary both speak
  (`keys.zig`), exported as `Input.Key`, `Input.KeyAction`, `Input.MouseButton`, `Input.Modifiers`.
  - **The vocabulary is input's, not the window system's — a move.** It was `window_system/input.zig`,
    so a game bound its jump to a `WindowSystem.Key` — naming the one interface a hosted game is never
    handed, for the keys of the one it is. The window system's events carry these types; the cursor's
    shape and mode act on a window and stayed there.
  - **`Key` is positional, `char_input` is layout-resolved.** `Key` names US-layout *positions*, so
    a WASD binding keeps its shape under the fingers on any layout — which makes it the wrong
    thing to build text from, since on AZERTY that `a` is the key labelled Q. Text comes from
    `char_input`. Both exist for that reason; do not collapse them.
  - Auto-repeat arrives as `KeyAction.repeat`, distinct from `press`, so text entry can honour it
    while a one-shot action ignores it.
  - The `Key` enum and the GLFW mapping in `glfw/Backend.zig` are **hand-written**, mirroring the
    binding's enum. The mapping switch has no `else`, so a GLFW key missing from the mapping is a
    compile error — but a key added to `core`'s enum alone compiles fine and is simply never
    produced. Add to both together.
  - It is a **fold over the event stream**, not a query: the zglfw binding exposes no `getKey` or
    `getMouseButton`, so held state cannot be asked for, only accumulated. `InputState` does the
    accumulating, and `InputState.input()` is the `Input` over it.
  - **`InputState` is in `core`, not the runtime, so a host can keep its own.** It lived in
    `src/runtime/`, where only the runtime could build one. The editor, playing the scene, folds only
    the events meant for the game into a second one — not the keys typed into an inspector field —
    and hands the game its `input()`. The fold is identical either way; what differs is who feeds it.
  - **`Input` has no `setCursorMode` any more.** It forwarded to `WindowSystem.Context.setCursorMode`
    so callers had "one place to look", and the runtime kept an adapter (`runtime/input.zig`) only to
    reach the window system for it. It was a second spelling of that call with no caller (ImGui's
    platform calls the window system directly), and it took a window handle — which a hosted game
    does not have. Changing the cursor acts on a window, so it stays with the window's owner; an app
    asks its canvas (`WindowSystem.Canvas.setCursorMode`), which its host answers.
  - Level *and* edge queries — `isKeyDown` for movement, `wasKeyPressed` for one-shot action,
    since a jump should fire once rather than every frame the key is held — and each over a set of
    keys (`anyDown`, `anyPressed`, `anyReleased`), for one action on several keys. The platformer wrote
    those three loops itself; every app with arrows *and* WASD would.
  - **`Input` is a view of an `InputState`, not an interface — a reversal.** It was a vtable of nine
    entries with one implementation, kept because a replay might want a second. A replay records the
    events and feeds them to an `InputState`, so the fold is what replays; `Input` is how its result
    is read, a `*const InputState` and the queries as methods. The tests go through `input()`, so the
    view is what they pin.
  - **`InputState.forwards(event, keyboard, pointer)` is the one rule for what reaches a consumer
    beneath another** — a game under an editor's UI, a scene under ImGui. Only what *starts* something
    is held back (presses, repeats, text with the keyboard; button presses and the wheel with the
    pointer); releases, moves, focus changes and window events always pass, since a release held back
    leaves a key down beneath for good. It was written twice — `Gui.captures` and the editor's routing
    to the game it plays — and the copies disagreed only on window events, which a fold ignores. Tested
    here, each case inverted (releases gated, text ungated, the wheel by the keyboard, moves gated).
  - **The per-frame state is cleared after a step's update and before the next events are drained**
    (`beginFrame`, which `application.Hosted` calls after each tick, paused or not), never between the
    drain and the update. Inverted, every edge query and delta describes the previous frame, which
    presents as input lag and is near-impossible to trace back here. It was the runtime's
    `processEvents`, clearing before the drain: the same moment.
  - **Only a held key comes up.** A release with no press before it is not an edge: the key went down
    while the state was not being fed — typed into an editor's text field while it hosts a game, or
    held as the window gained focus — and a reader acting on it would act on a key never pressed for
    it. The platformer's jump is cut short on a release, which is the case that made it matter.
  - `cursorDelta` suppresses its first value, or the initial delta spans from the origin to
    wherever the pointer happens to be — as a mouse-look input, a violent snap.
  - **Tested in-file** (`zig build test`), each test inverted once: an edge lasts one frame, repeat
    is not a press, focus loss releases exactly once, a release without a press is no edge, the first
    cursor move has no delta. It had no tests while it lived in the runtime.
- `assets/Texture.zig` — a loaded texture asset as `Assets.texture` hands it back: the GPU handle, its
  size, its `pixels_per_unit` and its `filter` (from its metadata), with `worldSize` — not the bare
  GPU handle it was, which left whatever drew a texture in the world to know its scale and sampling
  from somewhere else. An atlas carries both the same way.
- `assets/Font.zig` — a loaded font: its distance-field page and its `asset.FontLayout`, with
  `findGlyph(codepoint)` resolving a glyph's page pixels to texture coordinates and its plane to a box —
  the conversion `Atlas` makes for sprites, here for the same reason. `Assets.loadFont`/`font` load
  and reach it like an atlas: the page uploads on the transfer queue, `font` is `null` until resident,
  and a GPU-less manager fails the load with `error.NeedsGpu`.
- `assets/Atlas.zig` — a loaded atlas: the page texture, its normal page if it has one, plus its
  layout resolved into normalised rects. **This is where the format's pixels become texture
  coordinates**, because `src/assets/` is pure std and cannot speak `math`. `Sprite.transform` owns the one subtle conversion:
  `spriteSourceSize.y` counts down from the sprite's top while world +y is up, so placing trimmed
  content needs a flip, and it lives in one method rather than at every call site. Sizing a quad
  from `Sprite.size` (the *untrimmed* bounds) is what makes a trimmed and an untrimmed export of
  the same art render identically.
  **`Atlas.Animation` is a frame tag and its play rules**: `findFrame(seconds)` is which frame shows
  then — every direction in Aseprite's order (a ping-pong shows each end once a turn), each frame for
  its own duration, a repeated one stopping after its turns, forward on its last frame and a ping-pong
  back where it began. Here rather than in the engine because it is the format's answer, as a sprite's
  rects are; whatever plays one keeps only a clock. Each rule is tested and inverted.
  `Sprite.pageCorners` is the same rotation rule `batch.vert` applies per vertex, as the four page
  corners of an upright sprite — what a UI image needs, since an image's two corners cannot say a
  rotation. It was a copy in the editor's thumbnail code first.
