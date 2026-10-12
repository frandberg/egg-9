# src/engine/

Module name `egg-9` — higher-level engine features built purely on `core` interfaces, in six
directories: `camera/` (the camera and the opt-in `PanZoom` controller); `rendering/` holding
`Renderer2D`, `BackgroundPass`, `BatchRenderer`, `FullscreenPass`, `SceneTarget`, `TextureTable` and
`WindowView` flat beside a shared `rendering/shaders/`; `scene/`, authored scene data and its file format; `entities/`, the
optional `EntityStore` for live entities; `sprite/`, `SpriteRef` and `AtlasSet`; and `physics/`,
2D physics. `time.zig`
holds `seconds`. The engine re-exports `core`'s
interfaces alongside its own.

**Terminology: "runtime" means only the `src/runtime/` module** — the run loop and platform glue.
Game-side data in play is **live** (a live entity, the live world); data a level file holds is
**authored**. Keep the words apart in comments and test names: "runtime entity" reads as if entities
belonged in `src/runtime/`, and they never do.

The root `CLAUDE.md` holds the build commands, the layering diagram and the project-wide design
principles. `src/core/CLAUDE.md` holds the interfaces everything here is built on.

## Layout

- **`camera/` sits outside `rendering/` deliberately.** A camera is a *view*, consumed by whatever
  draws (`BatchRenderer.render(frame, camera)`) — not a thing that records draw work, which is what
  `rendering/` means. It also has no shaders and no GPU resources.
- **There is no `pub const rendering` for that directory, and there must not be.** `root.zig`
  already exports `rendering = Core.rendering`, the frame-scoped recording namespace
  (`Frame`/`CommandBuffer`/`RenderPass`). The directory and that namespace would collide, so the
  types stay exported flat — `engine.Renderer2D`/`BackgroundPass`/`BatchRenderer`/`FullscreenPass`/`SceneTarget`/`TextureTable`/`WindowView` — which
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
  - **The sampler is the owner's, passed to `init`.** It was hardcoded clamp/linear while every
    owner agreed; then pixel art wanted `.nearest` and `BackgroundPass` wanted `.repeat`. Clamp stays
    right for sprites and blits — repeat under linear filtering wraps a sprite's edge into its
    opposite one, and folds a blit's far edge into its boundary row.
  - **Handing out elements is the owner's choice of scheme.** `Slots` is the one for plain
    textures — an element per texture handle, assigned on first use, monotonic and never reassigned,
    which is what makes a write into a bound table legal. `BatchRenderer` had it privately; it moved
    here when `BackgroundPass` needed the same thing, rather than being copied. `FullscreenPass`
    uses none of it: its sources are offscreen targets, and `Context.writeOffscreenTarget` reserves a
    run per target instead.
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
  store earns its keep by skipping rewrites for unchanged quads, holding persistent GPU-side
  data, or amortising a culling structure — and it collected none of them, because `render`
  rewrites every quad every frame and must, the quad buffer being `max_frames_in_flight`
  separate allocations. What it cost was a second copy of data the entity already owns, a `QuadId` the
  entity had to carry, and a mirroring discipline where an entity mutation that forgot to write
  through left two sources of truth disagreeing. Scene data belongs to whoever owns the entities;
  see `sandbox/src/Application.zig`, whose live sprites in an `EntityStore` each hold the `Quad`
  they submit.
  - **The draw buffer is scratch, not storage.** `draws` lives on the renderer only to
    keep its capacity across frames, exactly as `order` does. Nothing holds an index into it past a
    frame, which is the whole difference from the store it replaced — no generations, no free list,
    no staleness rules.
  - `render` **`defer`s the reset**, so every path clears including its early returns. A
    recorded draw surviving into the next frame is replayed and then accumulates: a slow leak and a
    scene that never clears. `test "draws do not survive a frame that failed"` pins it, through `render`'s error path.
  - **One `MultiArrayList(Draw)`, not three `ArrayList`s** — for the correctness first: one
    `len` and one allocation mean the columns cannot disagree in length, where three independent
    lists could have an append succeed on some and fail on others, and every index in `render`
    reads all three at one position. The three-list version needed an `ensureUnusedCapacity` on
    each before appending to any, plus a test pinning their lengths; `MultiArrayList` makes that
    state unrepresentable instead of tested.
  - **Three fields, split by access pattern, not by field.** `depth` is read `O(n log n)` times by
    the sort and by nothing else; `texture` once per quad by the batcher; `quad_data` once per
    quad by the cull and once by `packQuad`. Splitting `quad_data`'s four fields into columns as well would turn
    one random access per quad into four, since the draw order is sorted and the columns are not
    walked in step. `order` stays a separate `ArrayList` because it is a *filtered* subset — its
    length is its own. `items(.field)` recomputes a slice per call, so hoist it out of loops.
  - `Quad.transform` is a **`Transform2D`, not the `Mat4f` it becomes**: 24 bytes against 64, it is
    what callers already hold (`Atlas.Sprite.transform` returns one), and its linear part is built
    once per quad in `packQuad`. The narrowing is deliberate —
    an arbitrary or skewed matrix is not expressible, which is correct for a 2D quad renderer.
  - `begin`/`draw`/`end` was rejected: three calls with an ordering requirement is a state machine,
    and forgetting `begin` piles quads up across frames silently. A consumer that resets cannot be
    mis-sequenced.
  - What would push the buffer back out into a caller-owned `DrawList`: a second consumer of the
    same draws (a glow or shadow pass reading what the main pass drew), or building the list
    off the render thread. Neither is true today, and the extraction is mechanical — move two
    fields and `draw` into a struct and have `render` take it.
- **Quads are drawn farthest first, by a stable sort, with no knob.** The key is
  `transform.translation.z`, extracted by `draw` into the `depth` column — still *derived* rather
  than supplied, because it must agree with what the depth test sees: `batch.vert` gives every
  local corner `z = 0` and adds the quad's `origin`, which `packQuad` takes from column 3 of
  `Transform2D.mat4` — `Mat4f` is `[column_count]@Vector(row_count, T)` — so a quad's vertices all
  land on exactly that z. Extracting it at submission rather than gathering it during the sort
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
- **`Desc.filter` and `Desc.clear_color`.** `.nearest` is what pixel art wants — one sampler per
  table, so it applies to every texture this renderer draws. `clear_color = null` loads the colour a
  previous pass drew, which is how `Renderer2D` puts the background underneath; depth is always
  cleared here, as the one pass that uses it. The golden test's `"nearest filtering keeps a magnified
  texel hard-edged"` probes either side of a texel boundary and fails under `.linear`.
- **Textures are bindless, and the table belongs to the renderer.** `BatchRenderer` holds one
  persistent descriptor set — sampler at binding 0, a `Desc.max_textures` array (default 4096) at
  binding 1 — and `TextureTable.Slots` assigns a slot the first time a texture is drawn. It replaced a
  16-slot array that closed a batch whenever a seventeenth texture appeared and rewrote **17
  descriptors per batch every frame**. Now nothing is written per frame, and `render` issues
  **one** `draw`. Measured: 41 distinct textures render in 1 draw where the old path needed 3.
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
    and frame-scoped writes are gone. Nothing needs it — per-frame data reaches a shader through
    a **GPU address** instead (`CommandBuffer.gpuAddress`, below) — and `getBuffer` rejects it
    explicitly. Restoring it would mean a bindless *buffer* table, which is this same pattern again.
  - Resolution happens in `render`, not `draw`. `draw` stays a plain append with no device call,
    which is what keeps the ordering and culling logic testable without a GPU, and it means only
    quads that survived culling cost a lookup.
- **Quads are pulled, not streamed as vertices.** No vertex or index buffer is bound: `render`
  writes one 64-byte `GpuQuad` per surviving quad into a dynamic `.storage` buffer, pushes that
  buffer's address for the recording frame (`CommandBuffer.gpuAddress`) beside the view-projection,
  and draws `6 × n` vertices. `batch.vert` derives the quad from `gl_VertexIndex / 6`, the corner from
  a `{0,1,2,2,3,0}` table, and does the corner placement, the V flip and the rotated-corner shift that
  `writeQuadVertices` used to do on the CPU.
  - **A GPU address, not a descriptor, is how the per-frame buffer reaches the shader.** The buffer
    is one allocation per frame slot, so a descriptor naming it would be frame-scoped — and those are
    deliberately gone (above). The alternative was a bindless *buffer* table with a per-frame run per
    buffer, which is the offscreen-target machinery again for a second resource kind. An address is
    a value pushed with the draw: nothing is written ahead of the frame, nothing goes stale, and
    `grow` replacing the buffer needs no rebinding because the next frame simply asks again.
    `Features.buffer_device_address` is required for it, as `descriptor_indexing` is for the table.
  - **What it bought: 64 B per quad instead of 184** (160 B of vertices plus 24 B of indices), and the
    static index buffer is gone along with its three hazards — the `u16` index type that silently
    capped the renderer at 16383 quads, the heap-allocated staging array the index upload needed, and
    the `flushUploads` every growth had to do before `destroyBuffer` would run. The vertex shader now
    does four multiply-adds per vertex that the CPU used to; that is free on any GPU.
  - **`GpuQuad`'s layout is asserted at comptime against the std430 offsets of `Quad` in
    `batch.vert`.** A field reordered on one side only draws garbage with no error anywhere, so it is
    pinned rather than trusted. The rotated flag rides in bit 31 of the texture index, which is what
    keeps the record at 64 B; `init` rejects a `max_textures` that would reach that bit.
  - **The golden test passed unchanged on the first run**, all three cases — including depth 3 with a
    decoy in earlier slots, which is what catches a frame handed another slot's address. Checked by
    inversion: swapping the V table, reversing the rotation shift, and handing every frame slot 0's
    address each fail it; the last fails *only* the depth-3 case, which is the decoy doing its job.
- **Capacity grows; it is not a cap.** `Desc.max_quads` (default 1024) sizes the quad buffer, and
  `render` doubles it when a frame submits more rather than returning `error.TooManyQuads`. `draw`
  already grows its own columns, so the cap was only ever about the GPU buffer. Measured: 100k quads
  renders from the 1024 default via growth, with no validation complaints — re-measured after the
  move to pulling. Budget it — a quad is 64 B and the buffer is *dynamic*, so 100k quads is 19 MB at
  a frame depth of 3 (it was 48 MB of vertices before).
  - **Seven `destroy*` calls wait for device idle; two do not, and the split is Vulkan's rule.**
    Anything a submitted command still refers to must outlive it, and with no deferred-destruction
    queue the only way to know is to wait: `destroyBuffer`, `destroyTexture`,
    `destroyOffscreenTarget`, `destroySurface`, `destroyPipeline`, `destroySampler` and
    `destroyShaderDataSetPool`. Only `destroyPipelineLayout` and `destroyShaderDataLayout` do not — a
    layout is consumed at *recording*, and nothing refers to it at execution. Documented on
    `core/gpu/Context.zig` so a consumer can see it without reading the backend.
    - **The pipeline, sampler and pool used to be on the non-waiting side**, on the argument that
      nothing reads through them after recording. True of layouts, false of the rest
      (`VUID-vkDestroyPipeline-pipeline-00765` and its sampler and pool twins), and on MoltenVK a
      pipeline destroyed under a pending frame loses the device ("Invalid Resource"). It went unseen
      because every teardown happened to destroy a buffer or texture — which stalls — first. The
      golden test's hand-built chain, torn down at the end of a `switch` arm straight after a submit,
      is what exposed it, and removing the pipeline's wait fails it again.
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
    quad costs one 64-byte write, dropping a visible one leaves a hole. `Orthographic.worldBounds`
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
    the output's format (`Format.Color.isSrgb`, by name — `Format.Color` mirrors Vulkan's spelling and the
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
  - Orientation is an identity copy without a flip, unlike `batch.vert`: `uv.y = 0` maps to
    NDC `y = -1`, which is the top in Vulkan, and samples texel row 0, which is also the top. The
    quad path needs its V inversion because `orthographic` negates Y so world +y is up; the
    triangle writes NDC directly and needs none.

## rendering/Renderer2D.zig

- **`Renderer2D` owns the 2D chain: a `SceneTarget`, then `BackgroundPass`, `BatchRenderer` and
  `FullscreenPass` over it, onto an output** — a surface or an offscreen target. Once a background
  existed the sprites were one part of the frame, not the frame, and the chain is correct only with
  every clear and load agreeing: the background clears, the sprites load colour and clear depth, the
  blit samples. That agreement was the app's to get right; it is now this type's.
  - **The pieces stay public and usable without it** — the line not to cross. A game wanting two
    sprite passes on one depth buffer, a post-process, or a pass of its own in between builds the
    chain itself. Folding them in privately would make the common case one call and every other
    case impossible. The golden test drives both: `Renderer2D`, and the pieces assembled by hand,
    against the same `scene.png`, which is the check that the extraction changed nothing.
  - **The scene clear moved to the first pass.** `BatchRenderer.Desc.clear_color` is `?` now —
    `null` loads — and `BackgroundPass` clears, even with no layers. Clearing in the background pass
    rather than keeping it in the sprites' means one fewer pass than "clear, draw background, draw
    sprites" and leaves the sprites' pass ignorant of what came before it.
  - **One `filter` for sprites and background.** A game whose sprites are pixel art has pixel-art
    backgrounds; a renderer mixing the two is a hand-built chain.
  - **Heap-allocated by `create`**, because two passes hold a `*const SceneTarget` into it.
  - **`render` is the last scene call, not the last call of the frame.** Command buffers are
    submitted in the order they are vended, so an overlay recorded after it — an editor's UI —
    lands on top, drawing to the output. That is why there is no overlay hook.

## rendering/BackgroundPass.zig

- **Background layers are not quads.** A background repeats without end and moves at a fraction of
  the camera's speed; a quad sits at one place in the world. With sprites it would take a quad large
  enough for any zoom, or copies re-placed to keep up with the camera — and a repeating sampler,
  which `BatchRenderer` cannot have, since clamping is what keeps sprite edges clean. So each layer
  is the full-screen triangle (`fullscreen.vert`, shared with `FullscreenPass`), and
  `background.frag` maps the pixel back to the world and into the layer's tiles.
  - **NDC → world is an affine taken from the camera once per frame**, not an inverse matrix: the
    same steps as `Orthographic.screenToWorld`, so zoom and rotation are right for free and the
    shader does two multiply-adds. `"the NDC map sends the corners to the camera's visible
    rectangle"` checks it against `screenToWorld` itself.
  - **`parallax` per axis; 1 is fixed in the world, 0 fixed on screen.** Zoom applies to every layer
    regardless. A zoom-independent layer would be a field of its own; nothing wants one yet.
  - **`repeat_y = false` is a band cut off in the shader, not a clamp.** Clamping would smear the
    band's edge row across the rest of the screen; a discard lets the layers behind show through.
  - Immediate, like `BatchRenderer`: `draw` records, `render` draws in recorded order (back first)
    and forgets. Its own `TextureTable`, with a repeat sampler, so its indices are its own.
  - **Golden-tested by probes derived by hand**: tiling and wrap in both directions, the seam, half
    parallax shifting a layer, the band's edges, a half-alpha layer over another. Inverted: dropping
    the V flip, ignoring parallax and ignoring `repeat_y` each fail probes.

## Helpers an app would otherwise write: `WindowView`, `AtlasSet`, `SpriteRef`, `PanZoom`

The sandbox is the check on these: its `Application.zig` is meant to be engine calls plus game logic,
and every one of these replaced code that was plumbing there (see `sandbox/CLAUDE.md`). The rule that
admits one: **it is the same code in every app, and getting it wrong fails silently.** The rule that
keeps one out: it decides something only the game can — which is why there is still no
`instantiate`, and why the authored → live loop stays in game code.

- **`rendering/WindowView.zig` is a window, its surface and a `Renderer2D` presenting into it.** It
  held the scene target and the passes too, until `Renderer2D` took them — which is what lets a
  renderer draw offscreen with no window at all. What stays is what only a window has: the surface,
  and a resize that must reach both the surface and the scene. Missing the surface half works
  everywhere except Wayland, which is the silent failure that admits a helper.
  - **Draw through `view.renderer`; there are no forwarding methods.** `draw`/`present` forwarded to
    the renderer while `WindowView` owned the chain; with the chain in `Renderer2D` they would be a
    second spelling of each call.
  - The scene is sized from `framebufferSize`, not the window spec, for the Retina reason in
    `src/core/CLAUDE.md`.
  - `create` takes the app's `Config` and context, not the four services: the config is needed
    only because `RuntimeContext` is generic over it, and it turns four arguments into one.
    `anytype` would also work, but nothing in the engine duck-types and this is not the place to
    start.
- **`sprite/AtlasSet.zig` is atlas *ownership*.** `Assets` has no refcount, so whoever loads must
  unload exactly once, and must not unload what another owner still uses. `load` is idempotent per
  set and `deinit` unloads only what this set loaded. `resolve(SpriteRef, Placement)` does
  load → `find` → `sprite` → size from the **untrimmed** bounds → `Atlas.Sprite.transform`, and logs
  the unknown name, since the error alone cannot say which.
  - **It returns a `BatchRenderer.Quad`, not an `engine.Sprite`.** A drawable sprite *is* a quad —
    the same five fields — and a second struct with identical fields would be a mirror to keep in
    step. The day a sprite needs more than a quad (animation frames), that is a new type with a
    reason to exist.
  - `quadFor` is the pure part and is what the unit tests drive, with a hand-built `Atlas.Sprite`;
    `resolve` needs a loaded atlas and so a device.
- **`sprite/SpriteRef.zig` names a sprite in authored data**: atlas handle plus `BoundedString(32)`
  name, which serializes by reflection as a nested object with no code of its own. Named, not
  indexed, for the reason in `sandbox/CLAUDE.md`.
- **`Scene.loadAsset` was declined once and admitted later; the reason changed.** It was declined
  because "coupling `engine.scene` to the asset service buys two lines". It buys seven, and the
  part that earns it is turning a parse failure into a log line naming the field and the entity
  (`Diagnostics.format`). `parse` stays the bytes-taking primitive, and the helper is generic over
  `Config` only because `Assets` is. It unloads the bytes on every path; an app that wants them kept
  calls `parse` itself.
- **`camera/Follow.zig` follows a point, with a dead zone, smoothing and level bounds.** Every
  side-on game writes it and gets the same two things wrong: smoothing by `rate·dt` (frame-rate
  dependent, overshoots past 1) instead of `1 − exp(−rate·dt)`, and bounds that ignore the view's
  own extent. Each is pinned by a test that fails when inverted.
- **`camera/PanZoom.zig` is a controller beside the camera, not a mode of it.** How a camera moves
  is a gameplay decision; this is the one a debug view, a sandbox or an editor viewport wants.
  `update` reads `Input` and `apply` does the maths on an `Intent`, so the maths is tested without
  faking `Input`. It clamps every frame, not only after a zoom, so a range set while out of range
  takes hold at once.
- **`time.seconds`**: `Duration` → `f32` seconds, through `f64` because a nanosecond count stops being exact in
  an `f32` (24-bit mantissa) past about 16.7 ms.

## physics/

- **Detection first, then dynamics on exactly those contacts.** `World(User).findContacts` reports
  every overlapping pair with a unit normal (from `a` toward `b`) and a penetration depth; it was the
  whole subsystem first, and the normal and depth are what the solver now consumes. What a contact
  *means* beyond a push — a trigger, damage, a pickup — stays the game's call.
- **`step(dt)` is one call by default and two public phases when the game needs a say:**
  `predictContacts`, then `solve`. A game with a rule of its own clears `Contact.enabled` between
  them. That is the flexibility point instead of a per-pair callback: the rule is ordinary game code
  over an array with all of the game's state in reach, and the solver stays a plain loop. The rules
  every game wants are **data** instead — `Kind`, `sensor`, `one_way`, layer masks — so they cost a
  field, not a hook.
- **Three kinds: static, kinematic, dynamic.** A kinematic body has infinite mass *by kind* (not by
  a large density), so it pushes dynamic bodies and is never pushed. Its `velocity` means one thing:
  **what `step` moves it by** — a moving platform sets a velocity and the solver knows where it is
  going. A character moved by `moveAndSlide` has already moved, so `moveAndSlide` leaves its velocity
  at zero. It used to leave the speed it had just moved at, and the randomized suite caught the
  consequence: the solver treated a player landing on two stacked crates as an infinite mass still
  falling, and drove the top crate 0.29 into the bottom one.
- **No rotation under dynamics yet, deliberately.** Bodies have linear velocity only, which is
  exactly what one normal and depth per pair supports — and what makes the separation at any moment
  exact from the detected one plus the pair's displacement, so contacts are detected once per step.
  Rotation needs contact *points*, inertia and that re-detection; it comes with all three.
- **Speculative contacts: chains and fast bodies resolve within the step.** `predictContacts`
  reports every overlap plus every pair close enough to meet within the step (negative `depth`, the
  gap; `Contact.touching` tells them apart). The solver lets a speculative pair close exactly its gap
  and no further. Before, touching was not a contact, so a push reached a touching crate a step late —
  which is what made pushing two crates sometimes stick — and a fast body could pass a thin wall
  between steps. `"a push reaches the end of a touching chain in the same step"` and `"a fast dynamic
  ball does not tunnel through a thin wall"` failed before and fail again without the speculative
  term. Sensors stay overlap-only: a coin is collected when touched, not a step early. This is Box2D
  v3's approach; the alternative was event-ordered simulation (advance to each time of impact in
  turn), which is exact but needs special handling for resting contact and costs per *event*, so a
  busy pile's frame time is unpredictable.
- **Two accuracy knobs that multiply: `substeps` (default 4) and `solver_iterations` (default 2).**
  Each step is `substeps` sub-steps of: gravity and damping; warm start (re-apply the impulses the
  last sub-step settled on); `solver_iterations` passes of sequential impulses with a soft push-out;
  integrate positions; a relax pass without the push-out. Then restitution once, and static wins.
  - **Sub-steps** firm up stacks: the deepest crate in a ten-high stack sits 0.334 into the one below
    at 1, 0.011 at 4, 0.006 at 8 (`"more substeps hold a tall stack better"`).
  - **Warm starting** is what holds the default there: without it, 0.020 at 4.
  - **Passes** carry an answer along a chain of contacts, about one link per pass, more with mass
    ratios. At one pass the randomized suite caught a heavy box landing on a light ball on the floor
    sinking 0.26 into it — the floor's "no" never reached the box. At two, every seed holds.
  - **The soft push-out** corrects `push_rate` (0.2) of the penetration beyond `slop` per sub-step,
    capped at `max_push_speed`, so a deep overlap resolves over a few sub-steps instead of with one
    violent shove; **the relax pass** then removes that push-out speed, so correcting an overlap
    does not leave a bounce in the velocity. Removing the relax pass fails the momentum, no-pull and
    stack tests.
  - **Restitution** is applied once after the sub-steps, against the approach speed at detection —
    bouncing inside them would re-bounce off the previous sub-step's bounce — and only where the
    contact actually pushed and above `bounce_threshold`.
  - Semi-implicit Euler (velocity, then position) per sub-step. `"free fall follows semi-implicit
    Euler exactly"` derives the numbers for 240 sub-steps of 1/240 s.
  - Pair material: friction the geometric mean (ice stays ice), restitution the maximum (a ball
    bounces off any floor) — Box2D's choices.
  - **Measured** (`zig build bench-physics --release=fast`, M4, moving world): 16k bodies step in
    2.69 ms at 1 sub-step, 4.29 at 4, 6.42 at 8, against 1.93 ms for detection alone; 4k bodies in
    0.47, 0.77 and 1.18. The sandbox's `[`/`]` change the sub-step count live.
- **Internal faces: no ghost collisions on tiled floors.** A crate whose corner sits exactly on the
  seam between two floor tiles touches the next tile's *side* as much as its top, and a horizontal
  normal there stopped a sliding crate dead — measured, after exactly one tile. Faces two static
  boxes share (same orientation, coplanar, covering the whole face) are marked internal from the
  broad phase's static pairs each query, and the narrow phase never reports a normal through one
  (`narrow.separationCulled`); if every candidate face is internal, the unculled answer stands, so a
  body buried in a block is still pushed out. No dirty tracking: a static body moved by hand is
  re-examined on the next query. `"a crate sliding across tile seams does not snag on them"` fails
  without it. The box version of Box2D's chain-shape ghost vertices.
- **Static wins.** When infinite masses disagree about a dynamic body — a kinematic platform
  pressing a crate into a wall — there is no right answer, but through the level is the worst one.
  `solve` therefore solves contacts with a static body after all others in every pass, so the static
  body's answer is the last word, and ends with a pass correcting static contacts' penetration
  *fully*, down to `slop`. Measured on `"a crate squeezed between a moving kinematic body and a wall
  stays out of the wall"`: with neither, the crate's face walks from 1.5 to 5.2, through the wall and
  out; with both it holds at one slop from the first step — the touch before the squeeze is a
  speculative contact now, so the one step of overlap that used to be possible there is gone — and is
  eventually squeezed out *backwards*. Removing either fails the test.
  - **Crush reporting is not done.** A dynamic body with opposing infinite-mass contacts is crushed;
    what that means — the player dies, the platform stops, the crate breaks — is the game's decision,
    so the engine would report it rather than act. It waits for a moving platform to test it with.
- **One-way bodies block only what arrives from above:** the other body on the top side, not
  rising, and penetrating no deeper than this step's fall plus four slops (a speculative contact's
  negative depth always qualifies). The depth bound is what stops a body that rose halfway through
  and started falling from being snapped up on top.
- **`moveAndSlide` is the character controller, and it is not the solver.** Sub-steps no longer
  than half the body's smallest extent (so the centre never crosses a surface within one, and
  nothing is tunnelled through), push out along each contact normal, remove the motion and velocity
  into what cannot move. That is the slide; the returned velocity has the blocked part removed, so
  landing zeroes a player's fall for free. It reports floor, wall and ceiling by normal angle, and the
  floor's velocity.
  - **A kinematic mover influences dynamic bodies only through a velocity hand-off.** Dynamic
    bodies block it like anything else; walking or jumping into one from the side or below hands it
    the mover's speed along the normal, and the next `step` moves it — where its own contacts, the
    floor under a crate, can refuse what goes into them. Standing on one never pushes it.
  - **Velocity is removed only by what cannot move.** Pushing a crate keeps the mover's speed into
    it; the mover is still held back by position, so it advances as fast as what it pushes. Removing
    that speed made the player re-accelerate from zero each step and push at a crawl two crates'
    friction could stop. `"pushing two and three crates along tiled ground moves them every time"`
    covers ten start offsets with the sandbox's own numbers.
  - **It used to move the dynamic body's position and keep going**, which drove a crate the player
    landed on into the floor every frame, squeezed between two infinite masses, until past half a
    tile the narrow phase said the shortest way out was *down*. The off-centre landing, hard landing
    and side-push tests fail against that version.
  - **Not shape casts.** A cast stops exactly at first contact, but needs swept-shape maths per
    shape pair; step-and-push reuses the narrow phase. A raycast and shape-cast API is a listed next
    step. Linear in body count per sub-step; a spatial index is the change when a level is not cheap.
- **Two kinds of test.** `dynamics_test.zig` derives its expectations by hand — Euler's exact
  free-fall numbers, the friction stopping distance, momentum exchange at equal and 1000:1 masses,
  resting heights within slop — and every mechanism has been broken once to see one fail.
  `invariants_test.zig` covers what nobody thought of: 64 seeded scenes (tiled floor, walls, ledges,
  crates and balls, a randomly driven player, 1–8 sub-steps) checked after every frame for non-finite
  values, nothing through the floor or a wall, no overlap deeper than 0.25, resting depth once
  settled, and a bit-identical replay. A failure prints the seed, frame and pair, and replays exactly.
  It found the falling-player and one-pass bugs above on its first runs. `runScenario` takes only a
  seed, the shape Zig's `--fuzz` can drive.
- **A subsystem-local store**, per the root `CLAUDE.md`. The world keeps its own position and shape
  per body, and the game writes positions in with `setTransform` each frame. Reading a game's entity
  store directly would tie physics to one entity layout. `User` is what comes back with a contact —
  the sandbox uses `EntityHandle` — so the game needs no reverse map. Bodies live in an
  `EntityStore(Body)` for the generational handles, behind a distinct `BodyHandle` type so a body
  handle and an entity handle cannot be swapped.
- **Colliders ignore the body's scale; rotation applies.** A body's transform is usually a sprite's,
  and a sprite's scale is its *visual* size — padded, trimmed, animated. Deriving the collider from it
  would let art changes move gameplay, which is why Box2D, Chipmunk and Godot give shapes their own
  dimensions. `Collider` is plain data (`shape` union plus a rotated `offset`), so it sits on an
  authored entity type as a `?Collider` and serializes by reflection.
- **Two shapes, circle and box.** A box turns with its body; there is no separate AABB shape, because
  one ignoring its body's rotation would disagree with the sprite drawn there. Polygons and capsules
  slot into `Shape` and `narrow.collide` when something needs them.
- **Touching is not a contact — for detection.** `findContacts` and the queries demand positive
  depth, so boxes resting edge to edge report nothing there — no flicker at exactly zero. The solver
  sees touches anyway, as speculative contacts with a depth of zero or less. The broad phase is
  inclusive on touching edges, so it never drops a pair the narrow phase would accept.
- **Box-box is SAT over all four face normals**, which for two rectangles is the exact test, not an
  approximation. Testing only one box's axes misses a diamond off a square's corner — overlapping
  bounds and overlapping projections on the square's axes, separated only by the diamond's 45° face.
  `"a diamond off a square's corner is separated by the diamond's own face"` pins it, and fails when
  the loop is cut to `axes[0..2]`.
- **The broad phase is sort-and-sweep on x, not a spatial hash.** No tuning knob: a hash needs a cell
  size that is wrong for any world mixing large and small bodies. It degrades when many bodies share
  an x-range; a second axis or a tree is the answer then. Pinned against brute force on 200 random
  boxes.
- **`broad.SweepAndPrune` carries its sort order between calls (temporal coherence).** Bodies barely
  move between frames, so last call's order is nearly right: keys are recomputed from the current
  bounds and an insertion sort repairs the order, falling back to a full sort after `16 × n` moves so
  a teleporting world costs a sort, not a quadratic. Pairs are put in `(a, b)` order by a counting
  sort on `a` and an insertion pass over the tiny per-`a` buckets, instead of a comparison sort.
  Measured with `zig build bench-physics --release=fast` on an M4:

  | bodies | static before | static after | moving before | moving after |
  |---:|---:|---:|---:|---:|
  | 4,096 | 481 µs | 174 µs | 606 µs | 304 µs |
  | 16,384 | 3,359 µs | 1,385 µs | 3,394 µs | 1,695 µs |

  - **The carried order is a hint, so it cannot be wrong.** It is a permutation of `0..n-1` and every
    key is re-read, so after moves — or a remove and add that reshuffled slots — the sort still yields
    the true order; staleness costs moves, never pairs. A different body count rebuilds it. A draft had
    the world call `invalidate` on every add/remove; deleting it broke no test, which is how it was
    found unnecessary. `World`'s "carried sort order gives correct contacts through moves and through
    bodies coming and going" compares against a freshly built world every frame.
  - **The insertion sort's give-up path must put back the element it was moving.** The first draft
    returned mid-shift, leaving a duplicate and losing a body from the order; "a frame where everything
    teleports still finds every pair" is what caught it.
  - **The sweep reads `bounds` through each entry's slot, and that is the fast layout.** Copying the
    bounds into sorted-order arrays first, so the sweep reads sequentially, measured 3× *slower* at 16k
    bodies (3,037 µs of sweep against 970), with or without hoisting slices into locals — so it is not
    aliasing. The mechanism was not established; measure before "fixing" it.
  - Where the time went before, at 16k moving bodies: the full order sort 1,113 µs, the sweep 981, the
    pair sort 779, narrow phase and contacts 287. Now the order repair is ~150 and the pair ordering
    ~130; the sweep is what remains.
- **Deterministic, and the order is part of the contract.** Contacts come out sorted by `(a, b)` handle
  index, independent of where bodies are in space (the sweep's own order is not). That makes the
  results reproducible, and makes "started touching" events a linear merge of two calls' results — the
  world tracks no begin/stay/end state of its own, which would go stale the moment a game moved a body
  by hand. Skipping the per-bucket pair ordering fails the brute-force and the carried-order tests.
- **Layer masks are symmetric**: a pair collides only when each body's mask has a bit of the other's
  layer, so neither side's settings can force a contact on the other.
- **SIMD was tried three ways and none beats the scalar pipeline; don't repeat it without new
  information.** Measured with `zig build bench-physics --release=fast` on an M4 (4 lanes), random
  circle/box mixes at constant density, against the scalar path on the same bodies:

  | bodies | batched narrow phase | fused sweep, 3 kernels per lane | SIMD filter + scalar narrow |
  |---:|---:|---:|---:|
  | 256 | 0.42× | 0.56× | 0.98× |
  | 1,024 | 0.43× | 0.69× | 1.04× |
  | 4,096 | 0.79× | 1.26× | 1.06× |
  | 16,384 | 1.40× | 0.67× | 0.94× |

  - *Batched narrow phase* (pairs bucketed by shape kind, gathered into structure-of-arrays lanes):
    the gather and scatter cost more than the arithmetic saved, and the narrow phase is only ~7% of
    `findContacts` anyway — 236 µs of 3,323 µs at 16k bodies — so even a free one would barely show.
  - *Fused sweep* (bodies stored structure-of-arrays sorted by `min_x`, body `i` broadcast against
    the next `lanes` contiguously — no gather): at realistic densities a body has one to three real
    candidates, so most lanes fail the bounds test, yet every chunk ran all three shape kernels.
  - *SIMD filter* (bounds and layers vectorised, scalar `narrow.collide` on passing lanes): parity,
    because a candidate run that short is a few scalar comparisons either way.
  - The time is in **sorting and memory traffic**, not arithmetic: at 16k bodies the sort and layout
    alone were ~1.1 ms of ~3.4 ms. That is what temporal coherence attacked — see above.
  - All three were bit-identical to the scalar path (each lane ordered its pair by slot so the
    kernels saw the scalar argument order), checked by exact-equality tests on random worlds and on
    hand-built ties, with every kernel mutation caught. Correctness was never the problem; speed was.
- `queryPoint` returns every body containing a point, in handle order. Draw order is the caller's — the
  world has no notion of it — so an editor picking the topmost sprite sorts the hits itself.

## scene/

A game defines **two** entity types, and `engine.scene` knows only the first:

- **Authored** — plain data: a fat struct, a `union(enum)` of kinds, or a struct with a kind union
  inside. What a level file holds and what an editor edits. `scene.Scene(Authored)` holds it keyed by
  `EntityUuid`, and `Scene.save`/`Scene.load` write and read it as JSON through
  `std.Io.Writer`/`std.Io.Reader`, by reflection, so the game writes no serialization code.
- **Live** — whatever the game plays with: pointers, handles into systems, caches, its own layout. The
  engine never sees it.

- **A scene reaches the game as an asset, as bytes.** Registered with
  `zig build asset-reg -- add --scene=scenes/level.json`, loaded with `assets.loadScene(handle)`, and
  turned into authored entities with `Scene(Authored).parse(gpa, assets.sceneBytes(handle).?, &diag)`
  — `parse` is `load` over a fixed reader. `parse` takes bytes rather than an `Assets`, so the
  primitive does not depend on the asset service; `Scene.loadAsset` is the one-call path on top (see
  the helpers section above). The result borrows nothing from the bytes, so the game can `unload`
  them straight after.
- **Two types, not one with transient fields.** It was one type, and keeping in-play state in it
  needed `scene_transient`, a handle↔uuid translation context threaded through the serializer, a uuid
  side table in the store and a two-pass load — all to let one struct be both the file and the game.
  Splitting them is Handmade Hero's stored/sim entity design: compact stored entities, unpacked into
  the form the frame works on, references remapped on the way. It is the fat-struct approach at scale,
  not a retreat from it — both types are fat structs. The cost is a second type per game, which is a
  few lines when the two overlap; a live type may simply embed its authored one.
- **Authored references are `EntityUuid`, in memory as well as on disk.** A uuid serializes as
  itself, so the serializer translates nothing, and it is what an editor needs anyway: stable across
  save, load, copy-paste, undo and prefab overrides. Lookup is a hash, which is fine off the hot path.
  Live references are `EntityHandle`s, and the two being different types is what makes mixing them a
  compile error.
- **An `EntityHandle` in authored data is a compile error with its own message**
  (`data.owner: EntityHandle is a live-entity handle — authored data refers to entities by
  EntityUuid`). Without it a handle would serialize silently as `{ index, generation }` — verified by
  removing the guard and watching a probe compile and save.
- **Building the live world is game logic, and the engine offers no `instantiate`.** The game loads a
  `Scene`, walks `uuids()`/`entities()`, and builds its live world. The one subtle part — reserve a live
  slot for every entity before building any, so a reference may point at an entity later in the file —
  is about fifteen lines, and is pinned by `"a live world is built from a loaded scene"` in
  `scene_test.zig`, which fails if the reservation pass is folded into the build pass. The sandbox
  (`sandbox/src/Application.zig`, `onInit`) is the full working example, end to end from the
  scene asset to a live `EntityStore`. A helper would
  have had to grow options for streaming, partial loads and merging, which is a library turning into a
  framework. The `src/runtime/` module plays no part either way.
- **A uuid reference that names nothing is found by whoever resolves it**: the game while building its
  live world (the recipe test makes it an error), or a future editor when an entity is deleted.
  `save` and `load` do not check, and cannot: a reference may legitimately point outside the file once
  scenes link to each other.
- **`load` returns a new `Scene`**, so a failed load returns an error and nothing else — there is no
  half-loaded state to clean up, and no "load into a non-empty container" case. The testing
  allocator's leak check is what proves the partly built scene is freed.
- **Entities are written sorted by uuid, not in insertion order**, so an unchanged scene saves to the
  same bytes: load-then-save is byte-identical, and a diff shows only what an edit touched.
- **Fields are matched by name, so the authored type can evolve under existing files.** A field the
  file lacks takes its default, or fails with `error.MissingField` if it has none; a field the type no
  longer has is ignored, because refusing it would turn every field removal into a migration. A union
  variant the type no longer has is an error — there is nothing to fall back to.
- **Numbers are parsed in the field's own type.** `load` asks `std.json` to keep numbers as text
  (`parse_numbers = false`), so an `f32` is parsed as an `f32` and a `u64` as a `u64`, never through
  an `f64`. Floats are *written* with `{d}` in their own width for the same reason: `Stringify.write`
  widens to `f64` and prints an `f32` 0.1 as `1.0000000149011612e-1`, which no editor or diff wants.
- `Diagnostics` exists because a Zig error carries no payload, and "`MissingField`" with no field name
  is useless in a real file. It records the innermost failing path (`data.kind.door.opens`) and the
  entity's uuid. Logging the path instead was not an option: an `.err` log fails the very tests that
  check those errors.
- **Unsupported types are compile errors naming the field path**, not silent skips: untagged unions,
  non-exhaustive enums, tuples. These cannot be unit tests in Zig; each was checked once by hand.
- **Pointers and slices are rejected for good, and the error says what to use instead:**
  `data.owner: *u32 cannot be saved in a scene — for owned data use BoundedString(N) or
  BoundedArray(T, N); to refer to an entity use EntityUuid, to an asset an asset handle; in-play state
  belongs in the game's live entity type`.
  - **A pointer is an address, meaningless on disk**, and every legitimate reference already has a
    type that serializes: `EntityUuid` for entities, asset handles for assets.
  - **An owned slice was the convenient answer for strings, and the wrong one.** It gives an entity
    ownership semantics: copying an entity makes two owners of the same bytes, every edit has to go
    through an allocator, and every destroy path has to remember a free.
  - **Strings and short lists are `BoundedString(N)` / `BoundedArray(T, N)`** (`src/utils/bounded.zig`,
    re-exported as `engine.BoundedString`/`engine.BoundedArray`), stored inline so an entity stays a
    plain value — copying it is a `memcpy`. Overflow is `error.CapacityExceeded`, never truncation:
    cutting text at a byte limit can split a UTF-8 character. The length is the smallest integer that
    counts to N, so a `BoundedString(32)` is 33 bytes.
  - The serializer recognises both by **type identity**, ahead of the `jsonStringify` check, and the
    containers deliberately have no `jsonStringify` of their own: their elements are walked by the
    scene code, so every rule — the `EntityHandle` guard included — applies inside one too. A
    `BoundedString` is written as a JSON string and must be valid UTF-8 to save
    (`error.InvalidUtf8`); on load `std.json` has already validated it.
  - **Their unused tail is `undefined`, so compare with `eql`, not `==`.** Zeroing the tail would make
    byte equality work only for element types with a valid zero value, and cost a write per `pop`.
  - **Long text — dialogue, anything translated — belongs in assets**, referenced by handle, not in
    entities. Interned `StringId`s (fast comparison, stored once) are deferred until something
    compares names often enough to need them.

## entities/

- **`EntityStore(Live)` is an optional engine container for live entities**, opted into by using it,
  like `BatchRenderer`. It never belongs in `src/runtime/`: the runtime runs the loop and knows no
  entity type.
- **Generational handles**: a lookup is an array index plus a generation check, with no hashing, and
  a handle to a destroyed entity misses instead of reaching whichever entity reused its slot.
  `EntityHandle` is non-generic so a live type can hold `?EntityHandle` fields without defining itself
  in terms of itself.
- **It knows nothing about uuids or scene files.** It used to carry a uuid per slot and a uuid index,
  for the one-type design's save; with authored data in its own `Scene`, a game that builds its world
  from one keeps its own uuid → handle map for exactly as long as it needs it — usually the length of
  the load.
- `create(undefined)` is legitimate, and is how the live-world recipe reserves a slot before filling
  it. `clear` keeps capacity and stales every handle, which is what unloading a level wants.
