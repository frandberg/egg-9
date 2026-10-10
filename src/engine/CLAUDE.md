# src/engine/

Module name `egg-9` — higher-level engine features built purely on `core` interfaces, in three
directories: `camera/`; `rendering/` holding `BatchRenderer`, `FullscreenPass`, `SceneTarget` and
`TextureTable` flat beside a shared `rendering/shaders/`; and `scene/`, the entity store and the
scene file format. The engine re-exports `core`'s interfaces alongside its own.

The root `CLAUDE.md` holds the build commands, the layering diagram and the project-wide design
principles. `src/core/CLAUDE.md` holds the interfaces everything here is built on.

## Layout

- **`camera/` sits outside `rendering/` deliberately.** A camera is a *view*, consumed by whatever
  draws (`BatchRenderer.render(frame, camera)`) — not a thing that records draw work, which is what
  `rendering/` means. It also has no shaders and no GPU resources.
- **There is no `pub const rendering` for that directory, and there must not be.** `root.zig`
  already exports `rendering = Core.rendering`, the frame-scoped recording namespace
  (`Frame`/`CommandBuffer`/`RenderPass`). The directory and that namespace would collide, so the
  three types stay exported flat as `engine.BatchRenderer`/`FullscreenPass`/`SceneTarget` — which
  is also why grouping them on disk needed no change in `sandbox/`. Adding the namespace export is
  the tidy-up to resist.
- The GLSL is pooled in `rendering/shaders/` rather than sitting beside each pass, because
  `batch_renderer/` and `fullscreen_pass/` existed only to hold one `.zig` plus a `shaders/` folder.
  The `.zig` files reach the compiled SPIR-V through anonymous *module* imports
  (`@embedFile("batch_vert_shader")`) attached in `build/internal/modules.zig`, never by path, so
  moving the sources touched only that file's four `b.path(...)` calls.

## The module surface

- **Asset loading does not live here.** See `src/assets/CLAUDE.md` for the formats and
  `src/runtime/AssetManager/` for the loader. `engine/root.zig`'s `asset` facade re-exports the
  vocabulary and all three file formats, and deliberately has no `Manager`/`Config`: the loader is a
  runtime service reached via `ctx.assets()`, not something an app constructs.
- **`root.zig` is the engine's surface, and `Core` is private so that it is.** It used to be
  `pub const Core = @import("core")`, which made every curated re-export below it a second spelling
  of something already reachable — `engine.Gpu` and `engine.Core.Gpu` being one decl — so
  the facade could be bypassed and nothing had to choose it. With that private, the remaining
  duplicates became visible and went: flat `Config`/`GpuApi`/`WindowSystemApi`/`RuntimeContext`
  restated `application.*`, under neither spelling read by anything. `asset` is snake_case because
  it has no top-level fields, which is the root `CLAUDE.md`'s own test for a namespace.

## rendering/TextureTable.zig

- **`rendering/TextureTable.zig` is the bindless table both passes own one of.** The sampler at
  binding 0, a runtime-sized texture array at binding 1, and the layout, pool and set carrying
  them — which `BatchRenderer` and `FullscreenPass` each built by hand, four blocks of it
  byte-identical. **One instance per renderer, not one per engine**: the reasoning below about the
  table not belonging on `Gpu.Context` is untouched, since each owner still gets its own index
  space. Only construction and teardown are shared.
  - Handing out *elements* stays with the owners, which is the line to keep: `BatchRenderer` assigns
    from a hash map of texture handles, `FullscreenPass` takes a per-frame run from
    `Context.writeOffscreenTarget`. Those share nothing but the table they index.
  - The capacity was the real defect it fixes. It has to agree in two places — the binding's `count`
    and the pool's `textures` — and both files declared it twice with nothing checking the two
    matched. `TextureTable.init` is now the only place either appears, and it validates against
    `Limits.max_bindless_textures`, which `BatchRenderer` did and `FullscreenPass` did not.

## camera/Orthographic.zig

- **`Orthographic.Projection` is a union, not a height plus a mode flag**, so each convention
  carries only the parameter it needs and no field is ever meaningless. `fixed_scale` (pixels per
  world unit) keeps things the same size on screen and reveals more or less world on
  *both* axes; `fit_height`/`fit_width` pin one axis's world extent, which fixes the field of view
  in that axis at the cost of rescaling content when the window changes in it. This is a visible
  gameplay decision — a fitted axis means a player can widen the window to see further — so the
  camera makes the app choose rather than assuming, which is why `Desc.projection` has no
  default. `zoomBy` exists because the scalars move in opposite directions: zooming in *raises*
  pixels-per-unit but *lowers* a fitted extent.
  - **The camera keeps the transform, not just the matrices it derives.** It stored only
    `world_matrix`/`view_matrix`, so a caller that wanted to *amend* its transform — which is what a
    pan is — had to keep its own copy and push the whole thing back in. The sandbox did exactly
    that, with a field comment saying why. `transform()` returns it; two sources of truth for one
    value is not worth the 24 bytes saved.
  - **`clampZoom` exists so clamping does not mean poking the union.** Bounds on a zoom are the most
    ordinary camera operation there is, and `zoomBy` alone could not express them — so the sandbox
    wrote `camera.projection` directly and read `.fixed_scale` off it *without checking the tag*,
    which is a panic the day the projection becomes `.fit_height`. The bounds are necessarily in the
    active variant's own units, which is irreducible for the same reason `zoomBy` exists, and
    `zoomScalar` reads whichever scalar is live.
  - `Orthographic.zig` is PascalCase because it has top-level fields, which is the root
    `CLAUDE.md`'s test for a type. It was `orthographic.zig` beside three correctly-cased siblings
    in `rendering/`.

## rendering/BatchRenderer.zig

- **`BatchRenderer` is immediate, not retained: `draw` records, `render` consumes and clears.**
  It held a generational slot map of quads addressed by `QuadId`, and that was deleted. A retained
  store earns its keep by skipping vertex rewrites for unchanged quads, holding persistent GPU-side
  data, or amortising a culling structure — and it collected none of them, because `render`
  rewrites every vertex every frame and must, the vertex buffer being `max_frames_in_flight`
  separate allocations. What it cost was a second copy of data the entity already owns, a `QuadId` the
  entity had to carry, and a mirroring discipline where an entity mutation that forgot to write
  through left two sources of truth disagreeing. Scene data belongs to whoever owns the entities;
  see `sandbox/src/Application.zig`, whose flat `Sprite` array is the shape entity storage is
  headed for.
  - **The draw buffer is scratch, not storage.** `draws` lives on the renderer only to
    keep its capacity across frames, exactly as `order` does. Nothing holds an index into it past a
    frame, which is the whole difference from the store it replaced — no generations, no free list,
    no staleness rules.
  - `render` **`defer`s the reset**, so every path clears including its early returns. A
    recorded draw surviving into the next frame is replayed and then accumulates: a slow leak and a
    scene that never clears. `test "draws do not survive the frame that recorded them"` pins it.
  - **One `MultiArrayList(Draw)`, not three `ArrayList`s** — for the correctness first: one
    `len` and one allocation mean the columns cannot disagree in length, where three independent
    lists could have an append succeed on some and fail on others, and every index in `render`
    reads all three at one position. The three-list version needed an `ensureUnusedCapacity` on
    each before appending to any, plus a test pinning their lengths; `MultiArrayList` makes that
    state unrepresentable instead of tested.
  - **Three fields, split by access pattern, not by field.** `depth` is read `O(n log n)` times by
    the sort and by nothing else; `texture` once per quad by the batcher; `quad_data` once per
    quad by the vertex write. Splitting `quad_data`'s four fields into columns as well would turn
    one random access per quad into four, since the draw order is sorted and the columns are not
    walked in step. `order` stays a separate `ArrayList` because it is a *filtered* subset — its
    length is its own. `items(.field)` recomputes a slice per call, so hoist it out of loops.
  - `Quad.transform` is a **`Transform2D`, not the `Mat4f` it becomes**: 24 bytes against 64, it is
    what callers already hold (`Atlas.Sprite.transform` returns one), and the matrix is built once
    per quad in `writeQuadVertices`, amortised over four vertices. The narrowing is deliberate —
    an arbitrary or skewed matrix is not expressible, which is correct for a 2D quad renderer.
  - `begin`/`draw`/`end` was rejected: three calls with an ordering requirement is a state machine,
    and forgetting `begin` piles quads up across frames silently. A consumer that resets cannot be
    mis-sequenced.
  - What would push the buffer back out into a caller-owned `DrawList`: a second consumer of the
    same draws (a glow or shadow pass reading what the main pass drew), or building the list
    off the render thread. Neither is true today, and the extraction is mechanical — move two
    fields and `draw` into a struct and have `render` take it.
- **Quads are drawn farthest first, by a stable sort, with no knob.** The key is
  `transform.translation.z`, extracted by `draw` into the `depths` column — still *derived* rather
  than supplied, because it must agree with what the depth test sees: `writeQuadVertices` gives
  every local vertex `z = 0` and `Transform2D.mat4` puts translation in column 3 — `Mat4f` is
  `[column_count]@Vector(row_count, T)` — so a quad's vertices all land on exactly that z. Extracting it at submission rather than gathering it during the sort
  is what lets the comparator read a contiguous `[]const f32`.
  - **Stability is load-bearing.** Everything at one z is the common 2D case, and an unstable sort
    would let tied quads swap between frames — flicker that is near-impossible to trace back here.
    `std.mem.sort` (block sort), never `std.mem.sortUnstable` (pdq).
  - No `front_to_back`/`none` modes: the first is for an opaque pass and blending is always on
    here, the second only helps a caller who sorted by something better. Add them with a second
    kind of pass. Stability means a pass that leaves everything at z=0 already gets the order its
    quads were handed to `draw` in.
  - The pipeline names `.less_or_equal` rather than taking `DepthState`'s `.less` default.
    Farthest-first order means a later quad at the *same* depth must paint over the earlier one;
    under `.less` it is rejected, which silently occludes co-planar sprites — the common 2D case.
- **Textures are bindless, and the table belongs to the renderer.** `BatchRenderer` holds one
  persistent descriptor set — sampler at binding 0, a `Desc.max_textures` array (default 4096) at
  binding 1 — and `textureIndex` assigns a slot the first time a texture is drawn. It replaced a
  16-slot array that closed a batch whenever a seventeenth texture appeared and rewrote **17
  descriptors per batch every frame**. Now nothing is written per frame, and `render` issues
  **one** `drawIndexed`. Measured: 41 distinct textures render in 1 draw where the old path needed 3.
  - **The table is *not* on `Gpu.Context`.** A draft put `textureTableLayout()`/
    `textureTableSet()` there; those are Vulkan descriptor concepts on the backend-*agnostic*
    contract and do not survive translation to Metal argument buffers or D3D12 descriptor heaps.
    The renderer already owns its layout, pool and sets, so owning the table is the existing model
    rather than a new one, and there is no engine-wide singleton.
  - **What would force a global table:** a second consumer of the same indices, or indirect draws
    where a GPU buffer holds an index without knowing which renderer consumes it. Both need an
    index that means the same thing everywhere. Until then the duplication is one ~100 KB
    descriptor array per renderer.
  - **`UPDATE_AFTER_BIND` is mandatory, not incidental.** Without it the array is bounded by
    `maxPerStageDescriptorSampledImages` — **256** on an M4 Pro — instead of
    `maxPerStageDescriptorUpdateAfterBindSampledImages`, which is **1,000,000** there. Both numbers
    were measured before any of this was written. It is also what makes writing a slot legal while
    the set is bound and command buffers referencing it are pending.
  - `ShaderData.Binding.bindless` is **per-binding, not a capability switch** — there is no
    non-bindless path, since `Features.descriptor_indexing` is required at device selection. The
    flag exists because one layout mixes kinds: only the array wants partially-bound semantics, and
    setting them on the sampler would relax validation worth keeping. `SetPoolDesc.bindless` must
    agree with the layout or allocation fails.
  - **Slots are assigned monotonically and never reassigned**, which is what makes a mid-frame write
    safe: no live entry is ever overwritten. They are also never reclaimed — see the streaming note
    under `## Next priorities` in the root `CLAUDE.md`.
  - **Transient descriptor sets are gone entirely, and bindless is what let them go.** They existed
    for one case: an offscreen target is one image *per frame slot*, so a descriptor naming one had
    to be written inside the frame that read it, which meant a set allocated and written every
    frame. `FullscreenPass` was the only consumer — two descriptors a frame — and it kept alive a
    per-frame walk of every descriptor pool, a second per-frame walk of every descriptor *set* that
    restarted from the top for each one it removed, `TransientSetPool`, `Set.frame_index`, and
    `CommandBuffer.allocateTransientShaderDataSet`/`writeShaderData`. Same shape as the command-pool
    problem: a generalization with one consumer, carrying a per-frame loop.
  - The replacement: `Context.writeOffscreenTarget` puts *every* frame's image into a bindless
    binding as one run, and `CommandBuffer.offscreenTextureIndex` says which element the recording
    frame should sample. The caller pushes that as a shader constant. `SetPoolUsage` collapsed to a
    single kind and the enum went with it; `RenderContext.begin` no longer takes a `ResourceManager`,
    because resetting those pools was its only use for one.
  - **The backend chooses where a run goes, not the caller.** A caller naming a base element would
    have to know how many elements the run consumes, and that is the frame depth. `writeOffscreenTarget`
    is idempotent so callers need track nothing, which is why `FullscreenPass` holds no map.
  - **Runs are reclaimed when a target is destroyed.** Found by testing: `SceneTarget.resize`
    destroys and recreates its target, so without reclamation each resize leaked a run and ~10
    resizes exhausted the binding. Verified at 20 consecutive resizes, where the indices stay at
    0..N-1 rather than climbing.
  - Verified that the index tracks the frame depth rather than sticking at slot 0 — a bug that
    would render correctly at depth 1 and tear at 3. At depths 1/3/4, over 20 consecutive resizes
    each, the observed indices are exactly {0}, {0,1,2}, {0,1,2,3}.
  - **Both are pinned by a device test now, which retired the manual procedure.**
    `"a destroyed offscreen target's bindless run is reclaimed, and the index tracks the frame slot"`
    in `src/vulkan/tests/bindless.zig` (`zig build test-gpu`) runs 20 destroy/recreate cycles at
    depths 1, 3 and 4 against a table with room for exactly two runs, and asserts the indices seen are
    exactly `0..frames-1`. Both inversions were checked: dropping the reclamation fails with
    `error.OffscreenTableFull` on the third cycle, and dropping the slot addition passes at depth 1 and
    fails at 3 — which is precisely the bug that would render at 1 and tear at 3. The procedure it
    replaced (print `source_index`, drive resizes from `onUpdate`, eyeball the set) was written down
    because the bookkeeping touches the device and `zig build test` cannot reach one; `test-gpu` can.
  - **Reserve, write, commit — in that order, and nothing mutates before the write.** The descriptor
    write is the only fallible step, so `writeOffscreenTarget` picks a run and buys every map slot it
    will need *first*, and records the placement and the cursor together *after*. The order used to
    be take-then-fix-up: it popped a recycled run off the free list before the write and advanced the
    cursor after recording the placement, so a failure in between either lost the run or left the
    next target with the same base — **two targets aliasing one run**. Buying the capacity up front
    is also what lets the eventual release `appendAssumeCapacity`; that append was a `catch {}` after
    the placement had already been removed, which dropped the run permanently.
  - **A destroyed set's runs go with it.** `freeShaderDataSet` and `destroyShaderDataSetPool` purge
    the placements, cursors and free runs keyed by the set. Nothing did, so entries keyed by a freed
    handle survived for the process — `FullscreenPass.deinit` destroys its pool with a live placement
    on every run. Target runs are *recycled*, set runs are *forgotten*: the table space belongs to
    the set, and the set is gone.
  - **The maps are `ArrayHashMap` so a release is one downward `swapRemoveAt` pass.** A `HashMap`
    iterator cannot survive a `remove`, which is why both release paths used to restart from the top
    for every entry they dropped — the same quadratic walk whose per-frame twin got deleted above.
    The free runs are one flat list, not a list per binding: there is one entry per live target per
    set, so a scan costs nothing and a single `ensureUnusedCapacity` makes the release infallible.
  - A target must be created with `sampled = true` to go in a table
    (`error.OffscreenTargetNotSampled`). `Target.sampled` was stored and never read, which is what
    pointed at the missing check.
  - **Per-frame *buffer* descriptors are unsupported**, and deliberately so: a descriptor naming a
    dynamic uniform or storage buffer is frame-scoped for the same reason an offscreen target is,
    and frame-scoped writes are gone. Nothing needs it — `BatchRenderer`'s dynamic vertex buffer is
    bound as a vertex buffer, not through a descriptor — and `getBuffer` rejects it explicitly.
    Restoring it means a bindless *buffer* table, which is this same pattern again.
  - Resolution happens in `render`, not `draw`. `draw` stays a plain append with no device call,
    which is what keeps the ordering and culling logic testable without a GPU, and it means only
    quads that survived culling cost a lookup.
- **Capacity grows; it is not a cap.** `Desc.max_quads` (default 1024) sizes the vertex and index
  buffers, and `render` doubles them when a frame submits more rather than returning
  `error.TooManyQuads`. `draw` already grows its own columns, so the cap was only ever about the GPU
  buffers. Measured: 100k quads renders from the 1024 default via growth, with no validation
  complaints. Budget it — a quad is 160 B of vertex data and the vertex buffer is *dynamic*, so
  100k quads is 48 MB at a frame depth of 3.
  - **Indices are `u32`, and that is load-bearing.** They were `u16`, which silently capped the
    renderer at **16383 quads** — `base_vertex` is `quad * 4`, so quad 16384 needs vertex 65536,
    which is a `@intCast` panic in Debug and a truncation that draws garbage in Release. The
    ceiling was invisible because the capacity (then `max_batch_size`, now `Desc.max_quads`) was
    1024, a sixteenth of it. Confirmed by
    putting `u16` back and watching 20k quads abort with "integer does not fit in destination
    type". The cost is 24 B of index data per quad instead of 12.
  - `uploadIndexData` heap-allocates its staging array. At 100k quads it is 2.4 MB, which no stack
    survives; it was a stack array when the count was fixed at 1024.
  - **`grow` must `flushUploads` before destroying the old buffers.** `createQuadBuffers` *stages*
    the new index data, and `destroyBuffer` refuses to run while any transfer batch is pending —
    it cannot tell our upload from an asset load mid-flight. Without the flush the first growth
    panics with "Cannot destroy buffer while transfer uploads are pending", which is how this was
    found. The flush also covers the unrelated-pending-upload case.
  - **Four `destroy*` calls wait for device idle; five do not, and the split is a property of what
    the resource is.** `destroyBuffer`, `destroyTexture`, `destroyOffscreenTarget` and
    `destroySurface` own images or memory an in-flight frame may still be reading, and there is no
    deferred-destruction queue to put the work on instead. `destroySampler`, `destroyPipeline`,
    `destroyPipelineLayout`, `destroyShaderDataLayout` and `destroyShaderDataSetPool` do not: nothing
    reads through them once the command buffer that bound them has been recorded. Documented on
    `core/gpu/Context.zig` so a consumer can see it without reading the backend.
    - `destroyTexture` was the one that did not wait, and it is the one where the gap mattered most.
      Its assert covers only an *open* write and `hasPendingBatch` only an *unsubmitted* transfer
      batch; neither covers a submitted-but-unfinished copy, or an in-flight frame whose bindless
      descriptor still names the view. **Validation cannot see it either** — `PARTIALLY_BOUND` and
      `UPDATE_AFTER_BIND` exist precisely to stop the validator checking stale table elements, so an
      unloaded-then-sampled texture produces no diagnostic at all. That is why this was argued from
      the code rather than reproduced.
    - All of them are affordable only because every caller is teardown, a load error path, or an
      explicit `unload` — never a frame. **Eviction is what breaks that**: a streaming engine unloads
      constantly and a device stall per eviction is pathological, so the whole arrangement has to
      become a deferred-destruction queue keyed on frame completion when streaming lands. That is the
      change which retires this bullet, not a tuning of it.
    - A failed wait is logged and the destroy proceeds. `destroySurface` used to `return` instead,
      which leaked the swapchain it had been asked to destroy — giving up on the wait is strictly
      worse than continuing without it.
- **View culling lives in `render`, is unconditional, and is narrow-phase.** It runs in the same
  walk that builds `order`, before the sort, so what is offscreen costs nothing to order either —
  and before the capacity check, so offscreen quads never force a grow.
  - **Not in `draw`**, which has no camera. Hoisting the camera to a field set before the draw loop
    to make it possible would put back exactly the begin/draw/end sequencing the submission API
    exists without.
  - **No knob.** There is no reason to want offscreen geometry drawn, unlike the sort-order
    question where a future opaque pass genuinely wants the opposite. A pipeline that displaced
    vertices would break the bound — the knob would belong to that pipeline, not to culling.
  - `quadBounds` ignores `source`: it moves texture coordinates, never geometry. It is **exact
    unrotated and conservative rotated**, which is the only safe direction — keeping an offscreen
    quad costs one vertex write, dropping a visible one leaves a hole. `Orthographic.worldBounds`
    makes the same trade and is derived from `world_matrix` rather than `visibleExtent` alone,
    since the camera's own scale lives in the transform. Tests project the bound's corners through
    the real `viewProjectionMatrix` rather than re-deriving the expected numbers, which is what
    makes them catch a bound that disagrees with the matrix the shader uses.
  - **This does not save walking your entities** — by the time a quad is here its entity has been
    touched and its `QuadData` copied. Skipping entities wholesale is broad-phase, needs a spatial
    structure, and belongs to whoever owns them: the renderer has no idea how the world is laid
    out. Both are worth having; this one is nearly free and holds regardless of what the caller
    submits.

## rendering/SceneTarget.zig

- **`SceneTarget` owns the colour and depth images; renderers borrow them.** Format, size and
  recreation always travel together — a target cannot be resized without knowing its format, and a
  pipeline built against it is valid only while that format holds — so one type owns all three and
  `resize` is one call. `BatchRenderer` holds a `*const SceneTarget`, which is what makes a resize
  invisible to it: the handles change, the formats do not.
  - The owner sits *above* the things that submit draws, which is where every engine puts it
    (URP's `UniversalRenderer`, Godot's `RenderSceneBuffersRD`, Unreal's `FSceneTextures`). Pushing
    ownership down into a renderer instead would mean two renderers cannot share a depth buffer,
    two renderers each blit and the second clobbers the first, post-processing has no seam to live
    in, and format becomes a renderer property when renderers sharing a scene must agree on it.
  - The surface is deliberately not a `SceneTarget` variant: a swapchain image resizes itself and
    belongs to the presentation path, so there is nothing to manage. `BatchRenderer` therefore has
    no direct-to-surface path — that is a type error, not a silent gap, and `FullscreenPass` is
    what writes to a surface.
  - **The scene format is the engine's choice, never the surface's**, and defaults to
    `r16g16b16a16_sfloat` — linear, 16-bit float. Every pipeline that draws into a scene is built
    against this format (`BatchRenderer.createPipeline` takes `target.desc.color_format`), so
    inheriting the swapchain's would make all of them depend on whatever the driver offered;
    `Swapchain.selectSurfaceFormat` even falls back to `formats[0]` when neither preferred format
    exists. Pinning it leaves exactly one pipeline — `FullscreenPass` — coping with the device's
    choice, which is that pass's job.
  - Linear float rather than an 8-bit display format because a scene is **scene-referred**:
    blending belongs in linear space, values above 1.0 have to survive for exposure and bloom to be
    possible, and tonemapping needs something to tonemap *from*. An 8-bit surface format has
    already discarded all three. The cost is 8 bytes per pixel instead of 4, which scales with
    resolution rather than with scene complexity. The `Desc` field still exists, so an app that
    wants LDR can say so.

## rendering/FullscreenPass.zig

- **`FullscreenPass` is a blit, not a quad**, which is why it is not a `BatchRenderer` holding one.
  It has no camera, no transform, no batching, no depth and no blending, and the standard
  full-screen *triangle* is generated from `gl_VertexIndex`, so it binds no vertex or index buffer
  at all. Routing it through a quad renderer meant computing aspect → world extent → quad scale →
  view-projection only to arrive back at the identity, and re-deriving that scale on every resize.
  It is also where post-processing goes: a straight copy is the degenerate case of a pass that
  tonemaps or grades.
  - **It converts scene-referred to display-referred, which is the reason the scene format can be
    pinned.** The scene is linear fp16; the output is whatever the device gave us. Against an sRGB
    attachment the hardware encodes on write and the shader must *not*, or the curve is applied
    twice; against any other format the shader must. `FullscreenPass` decides once at `init` from
    the output's format (`isSrgb`, by name — `Format.Color` mirrors Vulkan's spelling and the
    backend maps it by reflection, so an enumerated list would be a second thing to keep in step)
    and passes the answer as a push constant.
    - **`srgb` is matched as a name *segment*, not a suffix.** It was `endsWith(…, "_srgb")`, which
      is right for `b8g8r8a8_srgb` and wrong for `a8b8g8r8_srgb_pack32` — a legal surface format
      that `selectSurfaceFormat`'s `formats[0]` fallback can reach. Wrong in the worse direction:
      `encode_srgb` goes true, the shader applies the curve, the hardware applies it again, and the
      only symptom is a washed-out image. Pinned by a test that fails against the old suffix check.
  - The non-sRGB branch is **explicit rather than implicit** precisely because it would otherwise
    rot: `Swapchain` prefers sRGB and virtually every device offers it, so that path would never
    run here. It was verified by temporarily making `selectSurfaceFormat` prefer `b8g8r8a8_unorm`
    and confirming `encode_srgb` flipped to true and the frame still rendered clean.
  - The encode is the exact sRGB transfer function, not a 2.2 gamma approximation — the linear toe
    below 0.0031308 is what keeps darks from crushing, and it is what the hardware path does, so
    the two agree.
  - Orientation is an identity copy without a flip, unlike `writeQuadVertices`: `uv.y = 0` maps to
    NDC `y = -1`, which is the top in Vulkan, and samples texel row 0, which is also the top. The
    quad path needs its V inversion because `orthographic` negates Y so world +y is up; the
    triangle writes NDC directly and needs none.

## scene/

`EntityStore(Entity)` holds a game's entities; `scene.save`/`scene.load` write and read them as JSON
through `std.Io.Writer`/`std.Io.Reader`. Pure std plus `utils`, so all of it is covered by
`zig build test` (`scene_test.zig`), no device needed.

- **The game defines the entity type; the engine never prescribes a layout.** A fat struct, a
  `union(enum)` of kinds, or a struct with a `kind` union inside — the store holds any of them and
  the serializer walks any of them, because it is written against *types*, not against an entity
  shape. This follows Casey Muratori's case against decomposing by default: start with one fat
  struct the game owns, and split hot data out when something measures hot. It is deliberately not
  an ECS, and not a component registry by another name.
  - **Systems own what they can rebuild, not a second copy of entity state.** The renderer's draw
    list, a physics broadphase, GPU resources: derived from entities, laid out for the system's own
    access. Entity data is the single source of truth, which is also why serializing entities is
    enough to save a scene. `BatchRenderer` being immediate is this rule already in force.
  - **A game that wants its own ECS is not locked out.** The walkers take a `refs` value with
    `toUuid`/`toHandle`, not a store, so a game can serialize a per-entity *view* it gathers from its
    own component storage. Nothing ships for that path yet; the seam is what makes it a later
    addition rather than a redesign.
- **Identity lives in the store, not in the entity.** Two identities, because they have different
  jobs:
  - `EntityHandle` is what the game holds: a generational index, so a lookup is an array index plus
    a generation check, with no hashing, and a handle to a destroyed entity misses instead of
    reaching whichever entity reused its slot. It is non-generic so an entity type can hold
    `?EntityHandle` fields without defining itself in terms of itself.
  - `EntityUuid` is what the file holds, and the store keeps it for the entity's whole life even
    though no game code reads it. Without that, loading and re-saving a scene would mint new uuids,
    and every save would rewrite the whole file — diffs useless, and anything referring to an entity
    from outside the file (prefab overrides, cross-scene links, save games) broken.
  - Keeping the id out of the entity is also what makes a bare `union(enum)` entity work: there is
    no id field every variant would otherwise repeat.
- **Entities are written sorted by uuid, not in slot order.** Slot order changes with every destroy
  and create, so writing it would make an unchanged scene save differently. Sorted, load-then-save is
  byte-identical, and a test pins that.
- **Fields are matched by name, so the entity type can evolve under existing files.** A field the
  file lacks takes its default, or fails with `error.MissingField` if it has none; a field the type
  no longer has is ignored, because refusing it would turn every field removal into a migration. A
  union variant the type no longer has is an error — there is nothing to fall back to.
- **Numbers are parsed in the field's own type.** `load` asks `std.json` to keep numbers as text
  (`parse_numbers = false`), so an `f32` is parsed as an `f32` and a `u64` as a `u64`, never through
  an `f64`. Floats are *written* with `{d}` in their own width for the same reason: `Stringify.write`
  widens to `f64` and prints an `f32` 0.1 as `1.0000000149011612e-1`, which no editor or diff wants.
- **Errors are strict where silence would lose data.** A handle whose target was destroyed fails
  the save (`error.DanglingEntityHandle`) rather than writing `null`, since the game believed it had
  that reference. A reference to a uuid not in the file fails the load. **A failed load leaves the
  store empty**, never half-loaded, and loading into a non-empty store is refused: merging scenes
  has to decide what a uuid collision means, which is a feature to design, not a side effect.
  - `Diagnostics` exists because a Zig error carries no payload, and "`MissingField`" with no field
    name is useless in a real file. It records the innermost failing path (`data.kind.door.target`)
    and the entity's uuid. Logging the path instead was not an option: an `.err` log fails the very
    tests that check those errors.
- **Load is two passes.** The first gives every uuid in the file a slot; the second reads fields. An
  entity may refer to one later in the file, and by the second pass every handle a field could name
  exists.
- **Unsupported types are compile errors naming the field path**, not silent skips: untagged unions,
  non-exhaustive enums, tuples. So are a `scene_transient` entry that is not a field, and a
  transient field with no default. These cannot be unit tests in Zig; each was checked once by hand.
- **Pointers and slices are rejected for good, and the error says what to use instead:**
  `data.name: []const u8 cannot be saved in a scene — for owned data use BoundedString(N) or
  BoundedArray(T, N); to refer to an entity or asset use EntityHandle or an asset handle; for
  runtime-only state list the field in scene_transient`.
  - **A pointer is an address, meaningless on disk**, and every legitimate reference already has a
    type that serializes: `EntityHandle` for entities, asset handles for assets.
  - **An owned slice was the convenient answer for strings, and the wrong one.** It gives an entity
    ownership semantics: copying an entity makes two owners of the same bytes, every edit has to go
    through the store's allocator, and every destroy path has to remember a free. A fat entity's main
    strength is that it is a plain value, and owned slices would trade that away for convenience.
  - **Strings and short lists are `BoundedString(N)` / `BoundedArray(T, N)`** (`src/utils/bounded.zig`,
    re-exported as `engine.BoundedString`/`engine.BoundedArray`), stored inline so an entity stays a
    plain value — copying it is a `memcpy`. Overflow is `error.CapacityExceeded`, never truncation:
    cutting text at a byte limit can split a UTF-8 character. The length is the smallest integer that
    counts to N, so a `BoundedString(32)` is 33 bytes.
  - The serializer recognises both by **type identity**, ahead of the `jsonStringify` check, and the
    containers deliberately have no `jsonStringify` of their own: their elements are walked by the
    scene code, so a `BoundedArray(EntityHandle, 8)` translates every handle like any other field.
    Removing that branch makes the walker fall back to the struct, and the tests catch it. A
    `BoundedString` is written as a JSON string and must be valid UTF-8 to save
    (`error.InvalidUtf8`); on load `std.json` has already validated it.
  - **Their unused tail is `undefined`, so compare with `eql`, not `==`.** Zeroing the tail would make
    byte equality work only for element types with a valid zero value, and cost a write per `pop`.
  - **Runtime-only pointers belong in `scene_transient` fields** (`cached: ?*T = null`): never written,
    back to their default on load. That is a tested pattern, not an accident of the walker.
  - **Long text — dialogue, anything translated — belongs in assets**, referenced by handle, not in
    entities. Interned `StringId`s (fast comparison, stored once) are deferred until something
    compares names often enough to need them.
