# src/core/

The engine's public, backend-agnostic contract. Higher layers depend on these interfaces, never on
concrete backend types. The root `CLAUDE.md` holds the build commands, the layering diagram and the
project-wide design principles; this file holds the rationale for `core`'s own boundaries. The
contract between an app and whatever runs it — `Declaration`, `Context`, the `on*` methods, `Hosted` — is
not here: it is the `application` module (`src/application/CLAUDE.md`).

Key pieces:

- `gpu/` — `Gpu.Context` (the backend-agnostic GPU abstraction: buffers, textures,
  pipelines, samplers, offscreen render targets).
  - **The interface says what any backend can do, never one API's model of doing it.** A concept a
    backend would have to fake and nothing calls leaves it; a convention it states — target pixels
    from the top-left, y down, front faces in those pixels — every backend adapts to. So a shader
    reaches textures and samplers through the global tables and buffers through their addresses, and
    there are no descriptor sets: they are Vulkan's binding model, a second way to say the same, and
    Metal would have had to fake them for no caller.
  - **A shader is handed in every form a backend reads** (`Pipeline.ShaderCode`: SPIR-V and the Metal
    Shading Language, made from one GLSL source by the build — `build/CLAUDE.md`), and each backend
    reads its own. Not a form chosen when the engine is built: one engine module then serves either
    backend, and a game library built for one runs in a host on the other. The cost is a shader's
    other form carried unread, a few kilobytes each.
  - **There is no `CommandPool` handle, and `Frame.commandBuffer` takes no pool.** A command pool has
    nothing to differ by — one queue, one set of flags — and a resource type with nothing to
    differ by, that every consumer creates exactly one of, is a service wearing a handle. Contrast
    `createOffscreenTarget`, which takes a size and a format and so is genuinely owned. The backend's
    `RenderContext` owns what a frame's command buffers come from.
  - `CommandBuffer` is an **interface**, not a handle, deliberately: draws are the
    highest-frequency calls in the API, and a handle would put a hash-map lookup on every one.
    Handles are for things the backend owns across frames; interfaces are for scoped recorders.
  - **A method that declares an error must return it. Never `assert(false, …)` then `return`.**
    `utils.assert` compiles to nothing in ReleaseFast and ReleaseSmall, so that pattern is a no-op
    followed by a silent early return: a bind of a missing handle binds nothing and the draw goes
    ahead — a wrong frame with no diagnostic. `std.debug.panic` where the signature promises an
    error is the same failure the other way, an error unreachable in *every* mode. Every vtable entry
    a caller reaches declares an error set, and callers `try` it; use it. `assert` is for invariants
    no caller can break — a frame slot the backend computed itself, a count that is structural. A missing handle is not one of those.
  - **A `void` cleanup path logs; it does not assert.** The second half of the same rule, for the case
    where there genuinely is no error channel. `cancelBufferWrite`/`cancelTextureWrite` (and the
    recorder's `cancelBufferWrite`) are what an `errdefer` calls, so they must not fail, and on a
    stale or wrong-kind handle they log the handle and the error. An assert there is a no-op in
    ReleaseFast, and worse on the wrong-kind arms: those skip handing the staging allocation back, so
    a release build would leak staging memory silently. The write store is
    `utils.SlotMap(.gpu_write, …)`, so a write ended or canceled twice is `error.HandleStale`.
  - **Destroying resources** (`Gpu.Context`'s doc): **a destroy never waits for the device.** The
    handle is gone at once; what it named is freed once no submission can name it — the rule that
    anything a submitted command can refer to must outlive it, kept by the backend (`gpu_parts`'
    destruction queue) rather than by every caller. So a resource may be destroyed whenever its owner is
    done with it — a level unloaded as the game plays, a buffer grown mid-frame — with no frame
    boundary to wait for and no stall. Pipelines and samplers are deferred too, though
    nothing *reads through* them after recording: their commands name them. Layouts are consumed at recording,
    so `destroyPipelineLayout` frees at once. What still waits for the device: `readbackBytes`, and
    the runtime's destruction of a surface.
    - **Not a destroy that waits for the frames in flight**, which stalls the caller — a game's
      update — for up to the frame depth each time; the point is that a destroy costs nothing.
    - **Until it is freed a resource still holds its memory and its table element**, so a creation
      that finds the table full waits for what was destroyed (`Gpu.Context`), rather than failing
      while elements are only waiting for their frames.
  - `OffscreenTarget` is a render target the engine owns — a depth buffer, or color for a later
    pass to sample. One handle stands for one image **per frame in flight**; the backend picks the
    right one, so two frames never write the same image. `Desc.format` decides depth vs color — and
    decides the *attachment usage* too, so a target named in the wrong slot of `RenderPass.Desc` is
    `error.TargetNotColorAttachment`/`TargetNotDepthStencilAttachment`.
    - **Stencil is refused at creation, by name** (`error.StencilUnsupported` for a `.stencil` or
      `.depth_stencil` format). No pipeline declares a stencil format or stencil state
      (`Pipeline.GraphicsDesc.depth_format` is depth only), so a pass attaching a stencil-bearing
      target could draw nothing legal, and a sampled depth-stencil target would need a view per
      aspect. Supporting stencil is those three together — a format and state on `GraphicsDesc`, the
      stencil attachment, an aspect-specific view — not any one of them.
    - **A target has one sample or four** (`Gpu.Samples`, `Desc.samples`), and nothing between: both
      are what every device has for depth and for every color format a target can be — Vulkan's
      floor for `framebufferColorSampleCounts` and `framebufferDepthSampleCounts` is 1 and 4, and every
      Metal 3 device has 4 — so neither needs a `Limits` field. Two and eight come with one, the day a
      caller wants them.
    - **A multisampled target is an attachment, never read**, and is refused `sampled` or `readable` at
      creation (`error.MultisampledReadUnsupported`): no table element can name a multisampled image
      and a copy reads one sample. What reads it is its **resolve** (`ColorAttachment.resolve`,
      `DepthStencilAttachment.resolve`), a target of one sample the pass writes at its end — color
      averaged, depth by sample zero, the one depth resolve both APIs always have.
    - **A resolved attachment's samples are not kept.** On a tiled GPU four samples of HDR color are
      the largest write a frame makes, and a resolve that discards them never writes them out; a later
      pass loading them reads what is undefined. Keeping them is a resolve-less pass's choice.
    - **A pipeline's `samples` is the pass's to match**, as its formats are: the backend checks neither
      at a bind.
  - **`Limits` holds only what a consumer could act on, not a transcription of one API's limits
    table.** Vulkan's `_per_stage`/`_per_pipeline_layout`/`_per_shader_set` triple per descriptor
    type is its own accounting split and translates to nothing on a Metal argument buffer or a D3D12
    descriptor heap. The backend queries the limits once, when the device is made.
    - `max_bindless_textures` and `max_bindless_samplers` are the ones that earn their keep: how large
      the global tables may be. The backend checks `GpuConfig.max_textures` and `max_samplers` against
      them when it starts (`error.TextureTableTooLarge`, `error.SamplerTableTooLarge`).
  - **A clear value is an optional, not a union with a `none` arm.** A `ClearValue{none, color,
    depth_stencil}` would let a depth attachment be handed a *color* clear value, and a color
    attachment taking a bare `ColorClearValue` could not say "load what is there" at all.
    `?ColorClearValue` and `?DepthStencilClearValue` make the first unrepresentable and give the
    color path the second. The 2D renderer's post pass still clears despite covering every pixel —
    black beats stale contents on a dropped draw, which is a decision, not an oversight.
  - **Every texture and sampler has an index in the device's global tables, sets 0 and 1 of every
    pipeline layout.** `Context.textureIndex`/`samplerIndex` hand out a stable index at creation, valid until
    destruction, the same in every shader (`gpu/bindless.glsl`); a sampled offscreen target holds a
    run of them, one per frame slot, and `CommandBuffer.offscreenTextureIndex` adds the recording
    slot. Binding a pipeline binds the tables, the layout's only sets. **Each table is a set of
    its own**: an array of unknown length alone in its set is what a backend without descriptor sets
    holds as one buffer each (Metal's argument buffers), where two in one set have no layout. An `ImTextureID` is
    a global index plus one.
    - **The interface exposes indices, never descriptor layouts, sets or pools.** Those are Vulkan
      objects and do not translate to Metal argument buffers or D3D12 heaps; "a texture has an index
      a shader can use" is what every modern API has. So do not add `textureTableLayout()`-style
      accessors to `Context`.
    - **One table per device, not one per render system**, because several consumers index the same
      textures — the sprite, background and post passes and the ImGui renderer. A table each means a
      layout, pool, sampler and slot map each, per-texture descriptor writes in every system, and
      per-set bookkeeping in the backend to place offscreen targets in all of them.
  - **Readback is `CommandBuffer.copyOffscreenTargetToBuffer` plus `Context.readbackBytes`.** The copy
    is on the recorder for the slot reason above; the read is on `Context` and stalls the device: there is
    no ticket per copy to wait on, and a readback is a screenshot or a test. `OffscreenTarget.Desc.readable` is opt-in (it adds `transfer_src`
    usage), and `OffscreenTarget.computeReadbackSize` says which formats it supports — color formats with a
    whole number of bytes per texel (`Format.Color.texelSize`, the one table of texel sizes) — checked at target creation, so an unsupported format fails when the
    target is made rather than at the first screenshot. Exists for screenshots and for
    `zig build test-golden`.
    - **What a frame presents is copied the same way** (`CommandBuffer.copySurfaceToBuffer`): the
      surface's image for the recording frame, in the surface's format, its order and encoding as
      they are (`Format.Color.rgba8Order` reorders an 8-bit one to RGBA). On the recorder, since the
      image is the frame's; refused by name when the frame has none (`AttachmentUnavailable`, as a pass
      naming it is) or drew none into it (`SurfaceNeverRendered`), whose contents are undefined. Not a
      `readable` flag on the surface: every backend can make its surface's images copyable when it
      makes the surface, and a surface is the host's, never a game's to configure. What a host
      captures with (`application.Request.capture`, `src/application/CLAUDE.md`).
  - **A texture has `mip_levels`, and one write fills a chain** (`UploadDesc.chain`): `WriteDesc.levels`
    holds a slice per level, each tight, written as rows like level 0. `Texture.computeLevelSize` and
    `countLevels` are the one statement of a chain's sizes. One write rather than one per level, so an
    image is transitioned whole and the backend keeps one usage per image, not per level. A chain is
    written whole: its smaller levels have no region of their own to aim at.
    - **A level is laid out in rows of the format's texel blocks** (`Format.Color.texelBlock`,
      `Level.rows`): a texel uncompressed, 4×4 in a BC format, a level's edge rounded up to whole
      blocks — what a baked BC7 texture's levels already are (`asset.TextureImage`). One layout for
      both rather than a second path for compressed textures, so a caller copies rows the same way
      whatever the format. A region is whole blocks short of the texture's edge: part of a block
      would leave the rest of its texels to guess. A format whose blocks the list does not know —
      ASTC, ETC — is refused (`error.TextureUploadFormatUnsupported`), so supporting one is a line in
      that list, not a guess at its layout.
    - **`UploadDesc` is a union, `region` or `chain`**, so a chain with a row pitch, or one covering
      less than its texture, cannot be asked for — not a struct of a size, a pitch and a level count,
      whose bad combinations the backend would have to refuse by name. The levels are a
      `utils.BoundedArray`, not an array and a count beside it.
  - **A texture is written once** (`error.TextureAlreadyWritten` for a second write, or a second
    begun while one is open). Its copy runs on the transfer queue, and a later one there cannot be
    ordered against frames already sampling the texture. Changing what a texture holds is making a new one, as the ImGui
    renderer's texture updates and an asset reload do.
  - **A sampler blends between levels by `mipmap_filter`, and reaches every level a texture has.**
    No LOD fields: a texture of one level clamps itself, and a `max_lod` pinned to 0 would hide every
    level a loader makes.
  - **`pendingUploadTicket` names the *next* transfer submission.** Read it after staging and *before*
    `flushUploads`, as `AssetManager` does at load time. Read after the flush, it names a submission
    that has not been made, and a loop waiting for `completedUploads` to reach it spins forever.
  - **`gpuAddress` exists on both `Context` and `CommandBuffer`, split the way buffer writes are.**
    A static `.storage` buffer has one address and `Context` hands it out; a dynamic one has one per
    frame slot and only the recorder can say which, so `Context` rejects it with
    `error.DynamicBufferNeedsFrameScopedWrite`. The name is backend-neutral on purpose: Vulkan's
    buffer device address, Metal's `gpuAddress` and D3D12's GPU virtual address are the same idea, and
    the shader side (`GL_EXT_buffer_reference`) is a pointer, not a binding. Only `.storage` is
    addressable — every storage buffer is, so there is no second flag that has to agree with the
    binding.
  - **The backend mints the handle a `create*` returns, not the wrapper here.** A counter lives in
    whichever binary calls `next()`, and a game loaded into the editor as a dynamic library is a
    second binary, with a second counter per handle type starting at zero: minted by the wrappers,
    its first texture would collide with the editor's first in the one backend's map. So the
    vtable's `create*` entries return the handle, as the window system's `create_window` does. The
    runtime mints a surface's handle, and a viewport its canvas id: both are made by the host, never
    by a loaded game.
  - **`Format.Color.isSrgb` reads the tag's name, not an enumerated list**: the enum mirrors Vulkan's
    naming, its encoding in every tag, so a list would be a second thing to keep in step.
    It matches `srgb` as a whole segment, not a suffix, for `a8b8g8r8_srgb_pack32` — a legal surface
    format whose name does not end in it. It is the one answer for every pass that
    writes a surface (the renderer's post pass, the ImGui renderer).
- `audio/` — `Audio`, the audio interface an app is handed: sounds, voices, buses and the listener.
  Implemented once, by the `mixer` (`src/mixer/CLAUDE.md`); only the output under it is per platform.
  - **Shaped like `Gpu.Context`**: a context, a vtable, one `Audio.Error`, wrappers through
    `boundary.receive`, and the handles minted by the implementation, so a game loaded as a library
    calls its host's mixer and gets handles that are the host's.
  - **An `Audio` is a view rooted at a bus** (`root`, `master`, `viewAt`): the entries that would
    otherwise reach "the" master — a bus or a voice with no parent, the listener — are handed the
    view's root. That is what lets a host lend what it runs a bus of its own mixer — pause it, silence
    it, destroy it and everything under it when the run ends — with no second interface and nothing
    the app does differently. Not a second mixer per app: one output calls one render function.
  - **Buses are made at run time, not declared**: they are the game's data, which nothing above the
    game names, and they nest, which is the isolation a host needs.
  - **A voice's handle is a `utils.SlotHandle`, and a call on a voice that ended does nothing**: a
    voice ends on the audio thread, when its sound runs out, so no caller can know the moment, and an
    error for it would be one every caller ignores. A generation keeps an old handle from reaching a
    voice played later into its slot. A sound's and a bus's are `DistinctInt`s, never reused, and a
    stale one is an error by name: those end only when their caller says so.
  - **Positions are 3D, never 2D-specific**: a voice at a `math.Vec3f`, the listener a
    `math.Transform3D`, as both worlds place their cameras. A 2D world places at z 0 and listens from
    `Transform3D.fromTransform2D(camera)`; the math is the same.
  - **`setPositions` takes a batch** (`Voice.PositionUpdate`): it is called for every moving voice
    every frame, so the call through the vtable is paid once a frame, and the batch is queued whole or
    refused whole.
- `assets/` — `Assets`, the asset service an app is handed (`application.Context.assets`). A
  fat-pointer interface, implemented by the runtime's manager (`src/runtime/`) — `core` cannot import
  `runtime`, so the interface has to live here — and by whatever a host serves what it runs over that:
  the editor's `TileEdits.assets()`, answering the maps being painted, `play/ServedScene`, the scene
  being edited, and `SourceAssets`, scenes and prefabs read from their source files.
  - **One type for every config, not `Assets(config)` with a compile-time GPU gate.** The gate would
    read one bit of the config, and the type it made would force the config onto everything holding
    one — the asset sets, scene and tilemap loading, and so every app — making them different types
    under two configs that differ in anything, window size limits or frames in flight. Without a GPU
    the texture, atlas, font and mesh loads fail with **`error.AssetNeedsGpu`** and their accessors return
    `null`; the manager fills those entries (`Manager.NoGpu`). A named error rather than a no-op: an
    app run by a GPU-less host has to know it is headless anyway — it creates renderers and is handed
    a device — and one that forgot would pass a no-op load and fail later in `resolve`, far from the
    cause. **Sounds the same way with audio**: without it a sound's load fails with
    **`error.AssetNeedsAudio`** and `sound` returns `null`.
  - **A load starts; `wait` and `status` say how it went.** `load*` takes the reference and starts
    the work; `wait` blocks until it is done and returns its error, `status` answers at once —
    loading, ready, or the error. A load is refused at once, taking no reference, only for what is
    known at once: a handle the manifest lacks, no device, out of memory — or, for an
    implementation that does the work within the call (the editor's overlays reading a source
    file), that work's failure. **Not a `load*` that blocks beside a `request*` that does not**:
    two ways to load each kind, with two rules for when the reference is taken. A caller that
    blocks is start plus `wait` (`engine.AssetSet`).
  - **Loading and access are separate, deliberately.** `load*` carries the cost and the failure
    (decode, GPU upload, missing file). `texture`/`shaderCode` never load and never fail — they
    return `null` until the asset is ready. Don't make access lazy: that forces
    callers to resolve once and hold the *resource* handle, which in turn makes an asset impossible
    to unload or hot-reload without finding every holder. Per-use resolution keeps the manager the
    single point of indirection, and is only safe because resolving can't trigger a mid-frame decode.
    Callers substitute a placeholder on `null`. **There is no engine-provided one**; a real one
    would be a deliberate addition with an accessor.
  - **Scenes follow the shader pattern: `loadScene` reads, `sceneBytes` hands back bytes.** Both work
    without a GPU, and prefabs and animators are the same. **A scene is an asset, kept here like every kind** —
    found by handle, counted, reloaded after a build, served over by a host — **and decoded by the
    engine**, because what its fields are is the engine's components, which `core` cannot see; as a
    shader's code is the device's to compile. Not a parsed scene here, which would move every
    component, and the store under them, below the systems that own them; nor scenes outside the asset
    service, which would give them a second way to be found, counted, reloaded and served. An app
    calls `engine.scene2d.load`, or `engine.scene2d.Scene2D.parse` on the bytes. Bytes, not a
    `*std.Io.Reader`, because an accessor that may be called any number of times must not hand out a
    shared, stateful cursor. `parse`
    copies everything it needs, so an app can `unload` the bytes straight after; they stay resident
    otherwise, like shader code, for a re-parse or a later hot-reload.
  - **Tilemaps are parsed here, unlike scenes: `loadTilemap` reads and parses, `tilemap` hands back
    the parsed `*const asset.Tilemap`.** The difference is where the format lives: a tilemap's is
    `asset`'s own (`format/Tilemap.zig`, pure `std`), so `core` can read it and the build has already
    validated it, where a scene's belongs to `engine`. Headless like scenes. The tileset atlas it
    names is *not* loaded with it — whoever draws the tilemap loads that through an `AssetSet`, which
    owns the atlas's lifetime. **Rigs and rig clips are the same** (`loadRig`/`rig`,
    `loadRigClip`/`rigClip`): `asset`'s own formats, parsed and handed back, headless; a rig's atlases
    and a clip's rig are not loaded with them, nor is a clip checked against its rig here — whatever
    plays it does both.
  - **`revision()` says when what is loaded was replaced** — a reload after a build, which only an
    app declaring `reload_assets` gets (`src/application/CLAUDE.md`). What an accessor hands out — a
    texture's handle, an atlas's layout, a scene's bytes — is valid until it moves; a tilemap's
    pointer is kept through a reload, its contents replaced, as the editor's tile overlay keeps one.
    A number rather than a callback: the app already resolves per use, so it needs only to know when
    whatever it built from an asset (quads, parsed prefabs) must be built again, and a callback would
    fire from inside the runtime's loop in the middle of nothing the app controls. The editor's
    overlays forward it like any entry taking no handle (`assets_overlay`).
  - **`openRoot` changes which artifacts are served** — another program's, for a host of other
    programs' assets: the editor opening another project, a launcher choosing a game. **Only once
    nothing is loaded** (`error.AssetsStillLoaded`), not by releasing what is: a counted asset belongs
    to its owners, and freeing one under an owner that still holds it is the use-after-free that
    counting exists to prevent. The host releases its owners first, then opens. The manifest is read
    before the old one goes, so a root that cannot be read leaves the old one served; `revision`
    moves, since every view of an asset is now of another root's.
  - **A loaded asset is immutable; a host decides what its app sees.** Not a mutation entry that
    swaps a loaded map's cells in place: a shared, counted asset would change under every holder, and
    each accessor's validity would have to say "until replaced". A host serving edited content hands
    its app — and its own drawing — an `Assets` over the runtime's that answers the edited assets
    from its own state and forwards everything else, loads and unloads included
    (`editor/src/document/TileEdits.zig`), as it already decides which input its app sees. That second
    implementation is also what keeps `Assets` an interface. A reload is not a mutation through the
    interface either: the manager reads its own files again, and an app that asked for it sees
    `revision` move.
  - Loads are **kind-typed** (`loadTexture`, not `load(Handle)`), so a load names what it returns and
    takes the handle of its own kind.
  - **Loads are counted.** The first load does the work, each later one takes another reference and
    returns at once, and `unload` drops one; the asset is freed with the last. Uncounted, idempotent
    loads would make whoever loaded unload exactly once *and* never unload what another owner still
    used — a rule every owner could keep only by knowing every other owner. An editor hosting a game
    has two such owners: both resolve sprites from the same atlas through their own `AssetSet`s, and
    the game, written to run alone, cannot know about its host. So the count lives in the one place
    both go through.
    - **The rule: balance every load that returned with exactly one unload, whether the asset
      loaded or failed, and never unload what you did not load.** The count cannot tell owners apart,
      so an extra unload frees an asset someone else is using, and nothing can detect it. Hold the
      list of what you loaded — `engine.AssetSet` is that list, for any kind — rather than asking
      whether an asset is loaded, which says nothing about whose reference it is.
    - **An `errdefer unload` belongs after `load*` returns, never before.** A load refused at once
      took no reference, and with a second owner present its unload gives back the *other* owner's.
      A load that returned and then failed — `wait` returned its error — holds one of yours.
    - **A failed load keeps its error until its last unload**, so every owner sees the same
      failure rather than one reading a file another found missing, and a load after that tries
      again. The error is one load's, not the file's: out of memory is never remembered past it.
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
  reading and decoding a file, and the asset's own), `Canvas.Error`, `Audio.Error` — and every vtable
  entry returns it.
  The window system's context, which only a host calls, has one too (`WindowSystem.Context.Error`), by
  the rule every public function's set is named by (root `CLAUDE.md`, Code practices); a wrapper's set
  is its interface's whole set, since `receive` may hand back any member.
  - **The implementing side narrows** (`narrow`): an error outside the set becomes `error.Unexpected`,
    its name logged where it happened, since it is otherwise lost. **`implement(VTab, .{…})` builds a
    table from implementations that keep their own error sets** — inferred, or named when public — wrapping each
    in a narrowing thunk, so the backend, the asset manager and both canvases declare the set only in
    their tables; the editor's overlays narrow their answers the same way (`narrowing`). A driver's own
    results are left out of the device's set on purpose: they say nothing to a caller.
  - **The receiving side translates** (`receive`): each wrapper hands an error it gets to it, which,
    in a library its host loaded, asks the host's name for the value (`host_error_name`, the host's
    `errorName`, set by the library's entry) and returns the set's member of that name, or
    `error.Unexpected`. Elsewhere it is the error it was handed.
  - **A null check on the error path, not a build option.** Compiling translation only into a
    library would need a second instance of every module built for the library. A loaded library is
    the one place `host_error_name` is set, so the check is one branch, taken only when a call failed.
  - **To find what a set must hold, ask the compiler**: make each implementation's functions infer
    their sets and `@compileLog` the vtable's entries, rather than enumerating by hand.
- `rendering/` — the frame-scoped recording API; `rendering.zig` is the namespace.
  - `Frame` is what `onRender` receives. Its only job is `commandBuffer()`, which vends a
    buffer that is already recording. **The app never submits** — the runtime submits every buffer
    vended in a frame, in the order they were vended. It takes **no pool** — see `gpu/` above.
  - `CommandBuffer` records the work: render passes, binds, draws, scissors, frame-scoped buffer
    writes, `offscreenTextureIndex` and `gpuAddress`. The last three live here rather than on
    `Context` because they need the frame's slot, which only the recorder knows.
  - `RenderPass.Desc.sampled_targets` names the offscreen targets a pass reads, known before the pass
    begins, so the backend orders the pass after the ones that drew them. A shader samples a target
    through a table element, which no backend sees, so the reads cannot be inferred from the draws.
  - **A compute pass declares what it reads and writes** (`ComputePass.Desc.reads`, `writes`), as a
    render pass declares what it samples: a shader reaches buffers by address and textures by table
    element, which no backend sees, so what a pass names is what the backend orders the frame's passes
    by — Metal's `useResource`. One pass of either kind at a time on a command
    buffer, and a pipeline binds in a pass of its own kind (`PipelineKindInvalid`). **A compute
    pipeline's group size is its shader's** (`local_size`), read from its SPIR-V — never also given in
    the description, which could disagree with it. Metal first: a backend without compute says so
    (`Limits.compute`) and refuses by name.
  - **A draw may read its arguments from a buffer a pass before it wrote** (`drawIndirect`,
    `drawIndexedIndirect`, `DrawIndirectArgs` — Vulkan's and Metal's layouts, which agree), from a
    `.storage` buffer, so a compute pass writes them by address. **One draw an offset, its count of
    instances the GPU's, never a count of draws**: Metal has no draw whose count the GPU writes short of
    indirect command buffers, so a GPU-driven pass draws one indirect draw per pipeline, its instances
    the GPU's work. **`clearBuffer` zeroes a counter between passes**, outside any pass: zero is what
    both APIs clear a buffer to alike. A render pass names the buffers its shaders read that a pass
    before it wrote (`RenderPass.Desc.read_buffers`), as a compute pass names its reads.
  - **A graphics pipeline's primitives are vertices or a mesh shader's** (`Pipeline.Primitives`): a
    vertex shader over vertices a draw names — the vertex layout belongs to that arm alone — or a mesh
    shader each of whose threadgroups writes vertices and the triangles over them, so a vertex its
    triangles share is placed once without an index buffer; drawn by `drawMeshIndirect`, the
    threadgroups a pass before it counted (`DrawMeshIndirectArgs`, Vulkan's and Metal's layouts,
    which agree). **A union, not a second pipeline description**: everything after the primitives —
    the fragment stage, the attachments, depth, blending — is the same for both, as Vulkan makes both
    from one create info. **The group size is the shader's**, read from its SPIR-V as a compute
    pipeline's is. A draw of the other kind from the bound pipeline is `PipelineKindInvalid`. Its
    constants reach it as a stage of their own (`ShaderConstants.Visibility.mesh`). Metal first: a
    backend without them says so (`Limits.mesh_shaders`) and refuses by name.
  - **A pass's time on the GPU is recorded into a slot it names** (`RenderPass.Desc.timed`, a slot of a
    `Gpu.PassTimes` set) and read once its frame has finished (`Context.readPassTimes`). **Per pass,
    not a timestamp anywhere in a command buffer**: an Apple GPU samples its clock only where a pass's
    stages begin and end, never between draws, so a pass is what every device can time. **Read a frame
    late, never waited for**: a set holds its slots once per frame in flight, like every per-frame
    resource, and a read gives the newest finished frame that named one, with its number. A backend
    that cannot time a pass says so (`Limits.pass_times`) and refuses a set by name.
  - **What a frame's shaders count is read back the same way** (`Gpu.Counters`,
    `CommandBuffer.countersAddress`, `Context.readCounters`): `u32`s a shader adds into by address,
    zeroed the first time a frame asks for them, a set per frame in flight, the newest finished frame's
    read with its number and never waited for — what a choice made on the GPU, a cull, reports to the
    CPU. **A resource of its own, not a buffer read back**: `readbackBytes` stalls the device, and a
    frame-late read of any buffer would have the backend copy each one out before its slot is reused;
    a few counters are copied out as pass times are. A backend without them says so
    (`Limits.counters`) and refuses a set by name.
  - `RenderTarget` is the attachment *reference* (`.surface` or `.offscreen`), not a resource. A
    surface is as much a target as an offscreen image, which is why neither variant is `.target`.
- `window_system/` — `WindowSystem.Context`, windows, events, sizes, the cursor's shape and mode
  (`cursor.zig`) and clipboard, all backend-agnostic. Its events carry input's vocabulary
  (`input/keys.zig`).
  - **Two coordinate spaces, and the API names which one.** `window_resized` and
    `Context.framebufferSize` are in **pixels** — what surfaces and render targets are sized in.
    `WindowSpec.size`, `Context.windowSize` and `cursor_moved` are in **screen coordinates**. On a
    high-DPI display they differ (2× on Retina): a scene target sized from `WindowSpec.size` renders
    at half resolution until the first resize — which may never come, since a window system reports
    only *changes*. `Renderer2D` sizes its scene from its output, the surface, which is in pixels by
    construction. `contentScale` is a third, separate number (the display's DPI scale): Windows and
    X11 report 1.25 or 1.5 while keeping screen coordinates equal to pixels, so it is not
    `framebufferSize / windowSize` there, and UI wants both — the ratio to map cursors onto pixels,
    the scale to rasterize text sharp.
  - **A gamepad's motors are a window-system service as well** (`Gamepads`, two entries, `rumble` and
    `stop_rumble`), handed to an app with its canvases as the clipboard is: the pads' input is the
    event stream's, and what an app asks of a pad beyond reading it is the host's to answer. Two
    motors, low and high, the shape every pad and API shares; a pad or a host without them says so by
    name (`GamepadRumbleUnsupported`), and a host with no window system has none (`Gamepads.none`,
    every pad missing). The strength is checked in the wrapper, once for every host.
  - **Clipboard and cursor shape are window-system services**, shaped for any UI:
    `clipboardText`/`setClipboardText` (the returned text is valid until the next clipboard call, so
    a window system hands out a buffer of its own rather than a copy per call) and
    `setCursorShape` over the standard ten shapes every desktop offers. Nothing ImGui-specific
    crosses into `core`; the ImGui integration maps ImGui's enums onto these. Standard cursors are
    created on first use and destroyed with the backend.
  - Losing focus releases everything held: no window system reports a key coming up while
    unfocused, so without `window_focus_changed` a key held at that moment stays down forever.
  - **`Canvas.pixelAt` turns a cursor's screen coordinates into the canvas's pixels**
    (`framebufferSize / windowSize`); `engine.camera.Camera.cursorToWorld(input, canvas)` goes on to
    the world point under the pointer, which is what a game picking with the mouse asks for.
  - **`Canvas` is a place an app draws, as its host provides it — an interface, not the backend's
    window.** Its target (asked for each frame, never kept, since a host may replace it), its sizes
    and scale, its cursor, and an `id` the events for it carry. It is named for what the app sees, as
    an HTML canvas is: drawn into, sized, given input — while the page around it, not the canvas,
    owns the title and the layout, as a program's `Desc` owns its windows' here
    (`src/application/CLAUDE.md`). The runtime implements it over a window and its surface
    (`src/runtime/presentation/CanvasWindow.zig`); a host showing an app inside its own UI implements
    it over a panel. That is a second real implementation, as the editor's `Assets` overlay is, not
    the test fake `Gpu.Context` must never have — and six entries, not thirty-two. **Each entry takes only
    its context**, which is the canvas: a window handle beside it would be ignored by a host with a
    context per canvas and looked up by one with a single context for every window. `imgui.Gui` draws
    on one, so the UI works on whatever it is handed.
  - **`Clipboard` is an interface of two entries, `text` and `set_text`**, each taking only its
    context, as a canvas's do: a host hands what it runs the clipboard it has. On a window system that
    is the system's, through a window (`src/runtime/presentation/CanvasWindow.zig`), since X11 and
    Wayland tie clipboard ownership to one; a run with no window system has no system clipboard to
    own, and keeps one of its own in memory (`src/runtime/presentation/MemoryClipboard.zig`). Not a
    view over `WindowSystem.Context`, which a host with no window system would have to fake whole for
    two of its nine entries. Neither entry fails: a clipboard that cannot be read reads as empty.
- `input/` — `Input`, the polled state an app's `onUpdate` is handed by whatever runs it;
  `InputState`, the fold that fills it (`application.Hosted` keeps one per app); and the vocabulary both speak
  (`keys.zig`, `gamepad.zig`), exported as `Input.Key`, `Input.KeyAction`, `Input.MouseButton`,
  `Input.Modifiers` and `Input.Gamepad`.
  - **The vocabulary is input's, not the window system's.** A game binds its jump to an `Input.Key`;
    a `WindowSystem.Key` would name the one interface a hosted game is never handed for the keys of
    the one it is. The window system's events carry these types; the cursor's shape and mode act on
    a window and are the window system's.
  - **`Key` is positional, `char_input` is layout-resolved.** `Key` names US-layout *positions*, so
    a WASD binding keeps its shape under the fingers on any layout — which makes it the wrong
    thing to build text from, since on AZERTY that `a` is the key labeled Q. Text comes from
    `char_input`. Both exist for that reason; do not collapse them.
  - Auto-repeat arrives as `KeyAction.repeat`, distinct from `press`, so text entry can honor it
    while a one-shot action ignores it.
  - The `Key` enum and Cocoa's code table in `cocoa/keys.zig` are **hand-written**. A key added to
    `core`'s enum alone compiles fine and is simply never produced. Add to both together.
  - It is a **fold over the event stream**, not a query of the window system: held state is
    accumulated, never asked for, so whatever feeds the events decides it. `InputState` does the
    accumulating, and `InputState.input()` is the `Input` over it.
  - **`InputState` is in `core`, not the runtime, so a host can keep its own.** The editor, playing
    the scene, folds only the events meant for the game into a second one — not the keys typed into
    an inspector field — and hands the game its `input()`. The fold is identical either way; what
    differs is who feeds it.
  - **A game reads actions, not keys** (`input/actions.zig`, `Input.Actions(Action)`): it names what
    the player does in an enum, gives each a `Control` — a button (any of its bindings) or a vector
    (four directions of bindings) — and asks `pressed`/`down`/`released`/`vector` of a per-step view
    over its `Input`. **Bindings are data stored inline** (`utils.BoundedArray`, at most four a set),
    so a player's own set is a copy of the defaults the game changes, and a settings screen or file
    can write them. A button is *pressed* when it starts — a second binding pressed while one is held
    is not a new press — and *released* only when its last binding comes up. Actions read the `Input`
    they are handed and nothing else, so whatever decides what a game is fed (`forwards`, a UI that
    took a click) decides for its actions too. Raw key reads (`isAnyDown`) stay, for tools and tests.
  - **A gamepad is named by its handle; the keyboard and the mouse by nothing.** Every keyboard is one
    keyboard and the mouse goes with it — AppKit merges keyboards, and text comes from the system's
    input method — so a key event carries no device. A pad's events carry its `Gamepad.Handle`, minted
    by the window system when it connects and never reused: a pad plugged in again is a new handle,
    which the game gives back to its player. Not a slot index, which a reconnect or another pad would
    take over silently. Several at once, up to `Gamepad.max_connected`.
  - **Gamepad buttons and axes are named by place on the standard layout** (`south`, not A), as `Key`
    is positional; `Gamepad.Family` says whose labels a pad wears, for glyphs. A window system reports a
    pad as `Gamepad.State`s and its events are their `findChanges`, so the diff is written once for
    every backend.
  - **A pad's events are folded as keys are**: edges for a frame, only a held button coming up, and a
    pad that goes — or a window losing focus — releasing what it held once and resting its sticks. A pad
    gone stays found for the rest of the frame it went in (`findPad`), so those releases are read, and
    is dropped at the next `beginFrame`. **Axes are raw**; a dead zone is the reader's
    (`Gamepad.removeDeadZone`, which `Actions` applies), since it is a game's tuning and a radial one
    cannot be applied one axis event at a time. The axes as the frame began are kept, so a stick has
    edges for `Actions`.
  - **Actions read pads too**: `Binding.pad`, a vector's `stick` with its dead zone — the longer of
    the stick and the directions wins — and `Devices`, which pads and whether the keyboard and mouse a
    view reads: `.every`, or one player's pad and perhaps the keyboard, for players sharing a machine.
  - **Mouse buttons have release edges** like keys (`wasMouseButtonReleased`), and like keys only a
    button that was held comes up.
  - **`Input` has no `setCursorMode`.** A forward to `WindowSystem.Context.setCursorMode` would be a
    second spelling of that call, and it takes a window handle, which a hosted game does not have.
    Changing the cursor acts on a window, so it stays with the window's owner; an app asks its canvas
    (`WindowSystem.Canvas.setCursorMode`), which its host answers.
  - Level *and* edge queries — `isKeyDown` for movement, `wasKeyPressed` for one-shot action,
    since a jump should fire once rather than every frame the key is held — and each over a set of
    keys (`isAnyDown`, `wasAnyPressed`, `wasAnyReleased`), for one action on several keys, which every app
    with arrows *and* WASD would otherwise loop over itself.
  - **`Input` is a view of an `InputState`, not an interface.** A vtable with one implementation,
    kept for a replay's sake, would put thunks between an app and an array index for nothing: a
    replay records the events and feeds them to an `InputState`, so the fold is what replays, and
    `Input` is only how its result is read — a `*const InputState` and the queries as methods. The
    tests go through `input()`, so the view is what they pin.
  - **`InputState.forwards(event, holds)` is the one rule for what reaches a consumer beneath
    another** — a game under an editor's UI, a scene under ImGui. Only what *starts* something is held
    back (presses, repeats, text with the keyboard; button presses and the wheel with the pointer; a
    pad's presses with the gamepads); releases, moves — a stick's too — focus changes, pads coming and
    going and window events always pass, since a release held back leaves a key down beneath for good.
    `Gui.captures` and the editor's routing to the game it plays both decide by it; a second copy would
    drift.
  - **The per-frame state is cleared after a step's update and before the next events are applied**
    (`beginFrame`, which `application.Hosted` calls after each tick, paused or not), never between
    the events and the update. The other way round, every edge query and delta describes the
    previous frame, which presents as input lag and is near-impossible to trace back here.
  - **Only a held key comes up.** A release with no press before it is not an edge: the key went down
    while the state was not being fed — typed into an editor's text field while it hosts a game, or
    held as the window gained focus — and a reader acting on it would act on a key never pressed for
    it. The platformer's jump is cut short on a release, which is the case that makes it matter.
  - `cursorDelta` suppresses its first value, or the initial delta spans from the origin to
    wherever the pointer happens to be — as a mouse-look input, a violent snap.
- `assets/Texture.zig` — a loaded texture asset as `Assets.texture` hands it back: the GPU handle, its
  size, its `pixels_per_unit` and its `filter` (from its metadata), with `worldSize` — rather than a
  bare GPU handle, so whatever draws a texture in the world takes its scale and sampling from the
  asset instead of knowing them from somewhere else. An atlas carries both the same way.
- `assets/Font.zig` — a loaded font: its distance-field page and its `asset.FontLayout`, with
  `findGlyph(codepoint)` resolving a glyph's page pixels to texture coordinates and its plane to a box —
  the conversion `Atlas` makes for sprites, here for the same reason. `Assets.loadFont`/`font` load
  and reach it like an atlas: the page uploads on the transfer queue, `font` is `null` until resident,
  and a GPU-less manager fails the load with `error.AssetNeedsGpu`.
- `assets/Mesh.zig` — a loaded mesh: its vertices in a static storage buffer a shader reads by address,
  its levels' indices in a static index buffer, its clusters and the indices they name in a static
  storage buffer of their own (`Mesh.Clusters`), a texture per page in its layout's order, and its
  `asset.MeshLayout`. Its buffer is checked before it reaches the device, each failure an error of its
  own (`src/runtime/CLAUDE.md`). `mesh` is `null` until every upload is done, and a GPU-less manager
  fails the load with `error.AssetNeedsGpu`.
- `assets/CollisionMesh.zig` — a loaded collision mesh: its corners, triangles, tree and edge bytes
  read in place from the buffer the baker wrote (`asset.CollisionMeshLayout.split`), and its layout.
  **In memory, not on the device**: physics reads it on the CPU, so it loads without a GPU, as a
  tilemap does. Checked whole when it is read, each failure the format's own error, so a search
  through its tree never leaves the buffer.
- `assets/MeshTriangles.zig` — a mesh's surface in memory: its positions and each submesh's full level,
  for a question asked on the CPU, a ray (`castRay`) — what a game or an editor picks by. **Loaded only
  when asked for** (`loadMeshTriangles`), counted apart from the mesh: a renderer's mesh keeps nothing in
  memory, so only a mesh something asks about costs its triangles twice. Not kept by every mesh load,
  which would hold every drawn mesh's positions and indices for the few anything picks. **Read within
  the call**, so a failure is returned by the load and takes no reference, and it has no `wait`; nor a
  handle of its own, since it is no asset of the manifest's but a view of one — hence its own
  `unloadMeshTriangles`.
- `assets/Sound.zig` — a loaded sound: the mixer's `Audio.Sound.Handle`, its channels and its duration,
  as `Assets.sound` hands it back. **A sound asset is made in the program's mixer and owned by the
  asset**: destroyed with its last unload and replaced by a reload, each stopping its voices, so an
  app plays it and never destroys it. Its handle is valid until `revision` moves, like a texture's.
- `assets/Atlas.zig` — a loaded atlas: the page texture, its normal page if it has one, plus its
  layout resolved into normalized rects. **This is where the format's pixels become texture
  coordinates**, because `src/assets/` is pure std and cannot speak `math`. `Sprite.transform` owns the one subtle conversion:
  `spriteSourceSize.y` counts down from the sprite's top while world +y is up, so placing trimmed
  content needs a flip, and it lives in one method rather than at every call site. Sizing a quad
  from `Sprite.size` (the *untrimmed* bounds) is what makes a trimmed and an untrimmed export of
  the same art render identically.
  **`Atlas.Animation` is a frame tag and its play rules**: `findFrame(seconds)` is which frame shows
  then — every direction in Aseprite's order (a ping-pong shows each end once a turn), each frame for
  its own duration, a repeated one stopping after its turns, forward on its last frame and a ping-pong
  back where it began. Here rather than in the engine because it is the format's answer, as a sprite's
  rects are; whatever plays one keeps only a clock.
  `Sprite.pageCorners` is the same rotation rule `batch.vert` applies per vertex, as the four page
  corners of an upright sprite — what a UI image needs, since an image's two corners cannot say a
  rotation. The two must change together.
