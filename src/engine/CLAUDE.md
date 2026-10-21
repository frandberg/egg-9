# src/engine/

Module name `egg-9` — higher-level engine features built purely on `core` interfaces. **Where code
goes here is the root `CLAUDE.md`'s Structure section**: this directory holds systems only, and a
component lives under the system that consumes it, and the root holds `root.zig` alone.

The systems: `assets/` (`AssetSet`); `camera/` (the camera and the opt-in `PanZoom` and `Follow`
controllers); `renderer2d/`, the 2D renderer — `Renderer2D` public, its passes (`BackgroundPass`,
`SpritePass`, `LightPass`, `BloomPass`, `PostPass`), its `SceneImages` and its shaders private, and
beside them `Lines` and the screen layer's space (`screen.zig`) — and under it the components it
draws, each a directory: `sprite/`, the `Sprite` component, `SpriteRef`, turning one into a quad and
`SpriteAnimation` with its `Playback` clock; `tilemap/`, the `Tilemap` component and the quads a map
makes; `text/`, the `Text` component, laying a string out and its distance-field quads; and `light/`,
the `Light` and `Environment` components; `entities/`, authored entities — components — stored and saved in
the scene file format, generic over the set;
`physics/`, 2D physics, with its components — `BodyDesc`, and under `tilemap/` the `TilemapCollider`
and the merged bodies a map's solid cells make; `scene/`, what a scene holds — the engine's components
and no others — above the systems whose components it names, and what an app loads. What runs an
app — a game among them — is not the engine's (`src/application/`). The engine forwards `math`,
`utils` and the `asset` vocabulary, and `core`'s interfaces, alongside its own (`root.zig`; the
module surface, below).

**Terminology: "runtime" means only the `src/runtime/` module** — the run loop and platform glue.
App-side data in play is **live** (a live entity, the live world); data a level file holds is
**authored**. Keep the words apart in comments and test names: "runtime entity" reads as if entities
belonged in `src/runtime/`, and they never do.

The root `CLAUDE.md` holds the build commands, the layering diagram and the project-wide design
principles. `src/core/CLAUDE.md` holds the interfaces everything here is built on.

## Layout

- **`camera/` sits outside `renderer2d/` deliberately.** A camera is a *view*, consumed by whatever
  draws (`Renderer2D.render(frame, camera, output)`) — not a thing that records draw work. It also
  has no shaders and no GPU resources, and a second renderer would take the same camera.
- **`renderer2d/` is the 2D renderer: one public type, its private parts, and the components it
  consumes.** The passes, the scene images and the shaders exist to make one kind of frame, and every
  clear and load among them has to agree; so they are private, and the renderer's own API is
  `Renderer2D` (with its value types `Quad`, `BackgroundLayer`, `PointLight`, `Lines`, `Options`). One
  layout: the passes are parts, at the directory's root beside the renderer; the components it draws —
  sprites, tilemaps, text, lights — belong under it, each in a directory of its own (root `CLAUDE.md`,
  Structure). The light and bloom passes sat in `light/` with the components until a cleanup put
  them with the other passes: bloom was never light's, and two layouts in one directory leave the next
  pass with no answer. The facade groups them as `engine.renderer2d` (`.Renderer2D`, `.sprite`,
  `.tilemap`, `.text`, `.light`, `.screen`) in `root.zig` itself, not in a namespace file in the directory: that file would be `renderer2d.zig`
  beside `Renderer2D.zig`, which a case-insensitive disk takes for one file — writing it overwrote
  the renderer once.
  An app wanting a different frame is a different renderer, written against the same
  interface — the device's global tables, `Frame`, `CommandBuffer`. `root.zig` already exports
  `rendering = Core.rendering`, the frame-scoped recording namespace, which is one reason the
  directory is not named `rendering/`.
- The GLSL lives in `renderer2d/shaders/`, beside the passes that use it. The `.zig` files reach the
  compiled SPIR-V through anonymous *module* imports (`@embedFile("batch_vert_shader")`) attached in
  `build/internal/modules.zig`, never by path, and every shader includes `src/core/gpu/bindless.glsl`
  for the global tables through `compileShader`'s include path.

## The module surface

- **Asset loading does not live here.** See `src/assets/CLAUDE.md` for the formats and
  `src/runtime/asset_manager/` for the loader. `engine/root.zig`'s `asset` facade re-exports the
  vocabulary an app uses — handles, kinds, the formats it reads (atlas, tilemap, shader and texture
  metadata) — and deliberately has no `Manager`/`Config`: the loader is a runtime service reached via
  `Context.assets`, not something an app constructs. **Nor `Registry`/`Manifest`**: the authoring and
  install formats were re-exported for the editor's registry index alone; a tool imports the `asset`
  module for them (the editor's build does).
- **`root.zig` is the engine's surface, and `Core` is private so that it is.** It used to be
  `pub const Core = @import("core")`, which made every curated re-export below it a second spelling
  of something already reachable — `engine.Gpu` and `engine.Core.Gpu` being one decl — so
  the facade could be bypassed and nothing had to choose it. With that private, the remaining
  duplicates became visible and went: flat `Config`/`GpuApi`/`WindowSystemApi`/`RuntimeContext`
  restated `application.*`, under neither spelling read by anything. `asset` is snake_case because
  it has no top-level fields, which is the root `CLAUDE.md`'s own test for a namespace.
- **The root namespace mirrors the tree** (root `CLAUDE.md`, Structure): the lower modules an app
  uses — `math` and `utils` forwarded whole, `asset` curated to what an app reads (its handles, kinds
  and the formats an app parses: `AtlasLayout`, `FontLayout`, `Tilemap`, shader and texture
  metadata); `core`'s vocabulary by its own namespaces (`Gpu`,
  `rendering`, `WindowSystem`, `Input`, `InputState`, `Assets`); and one entry per system. **A
  reduction:** it also held `Color`, `Frame`, `CommandBuffer` and `Atlas` flat beside the namespaces
  that hold them, `utils`' `SlotMap`, `SlotHandle`, `BoundedArray` and `BoundedString` loose, and
  `debug_draw` and `time` as files of its own at the root. Each is one spelling now —
  `math.Color`, `rendering.Frame`, `Assets.Atlas`, `utils.SlotMap`, `utils.time.seconds` — so an app
  still imports `egg-9` alone and finds each thing where its module keeps it.

## camera/Orthographic.zig

- **The camera's inverse map is written once: `ndcToWorld(target_size)`**, an affine
  (`origin + ndc.x·x + ndc.y·y`) that `pixelToWorld` applies to a pixel's NDC and the background pass
  pushes to its shader. It was the background pass's own, whose comment called it "the same steps as
  `pixelToWorld`" (root `CLAUDE.md`, Structure: a function lives with the concern it answers).
  `"the NDC map inverts the projection the shader draws with, turned and stretched"` sends NDC points
  through it and back through `viewProjectionMatrix`, a path it shares nothing with; it fails with the
  Y negation dropped or the camera's own scale ignored.
- **`pixelToWorld` and `worldToPixel`, not "screen" — a rename.** They take a render target's pixels
  from its top-left, as a target is addressed. They were `screenToWorld`/`worldToScreen` while
  "screen" meant two other things: the window system's screen coordinates, which must be scaled to
  pixels first, and the renderer's screen layer, whose pixels count from the bottom-left, y up
  (`renderer2d.screen`). One word, one meaning.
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
    pan is — had to keep its own copy and push the whole thing back in. The platformer did exactly
    that, with a field comment saying why. `transform()` returns it; two sources of truth for one
    value is not worth the 24 bytes saved.
  - **`clampZoom` exists so clamping does not mean poking the union.** Bounds on a zoom are the most
    ordinary camera operation there is, and `zoomBy` alone could not express them — so the platformer
    wrote `camera.projection` directly and read `.fixed_scale` off it *without checking the tag*,
    which is a panic the day the projection becomes `.fit_height`. The bounds are necessarily in the
    active variant's own units, which is irreducible for the same reason `zoomBy` exists, and
    `zoomScalar` reads whichever scalar is live.
  - `Orthographic.zig` is PascalCase because it has top-level fields, which is the root
    `CLAUDE.md`'s test for a type. It was `orthographic.zig` beside three correctly-cased siblings
    in `rendering/`.

## renderer2d/SpritePass.zig

- **The sprite pass is immediate, not retained: `draw` records, `render` consumes and clears.**
  It held a generational slot map of quads addressed by `QuadId`, and that was deleted. A retained
  store earns its keep by skipping rewrites for unchanged quads, holding persistent GPU-side
  data, or amortising a culling structure — and it collected none of them, because `render`
  rewrites every quad every frame and must, the quad buffer being `max_frames_in_flight`
  separate allocations. What it cost was a second copy of data the entity already owns, a `QuadId` the
  entity had to carry, and a mirroring discipline where an entity mutation that forgot to write
  through left two sources of truth disagreeing. Scene data belongs to whoever owns the entities;
  see `examples/platformer/src/game/Game.zig`, whose live sprites in a `SlotMap` each hold the `Quad`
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
  - **Three fields, split by access pattern, not by field.** `sort_key` is read `O(n log n)` times by
    the sort and by nothing else; `texture` once per quad by the batcher; `quad_data` once per
    quad by the cull and once by `packQuad`. Splitting `quad_data`'s fields into columns as well would turn
    one random access per quad into several, since the draw order is sorted and the columns are not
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
- **Quads are drawn farthest first, by a stable sort, with no knob.** The depth is
  `transform.translation.z`, extracted by `draw` into the `sort_key` column — still *derived* rather
  than supplied, because it must agree with what the depth test sees: `batch.vert` gives every
  local corner `z = 0` and adds the quad's `origin`, which `packQuad` takes from column 3 of
  `Transform2D.mat4` — `Mat4f` is `[column_count]@Vector(row_count, T)` — so a quad's vertices all
  land on exactly that z. Extracting it at submission rather than gathering it during the sort
  is what lets the comparator read a contiguous slice of keys.
  - **Between equal depths, `Quad.sort_order` decides, lowest first** (default 0; a tilemap's tiles
    are `tilemap.backdrop_sort_order`, −1). It replaced a convention: "hand tiles over before
    sprites", so a map was the backdrop to a crate standing at its depth — kept by hand in the
    platformer's `render`, and copied into the editor's drawing so its view stacked as Play did. A key
    is honoured whoever submits, in whatever order; what is left to submission order is a tie
    between two things of one kind, which every host walking the scene meets in uuid order. `i16`,
    like Unity's sorting order: a few bands, never a second depth. `"at one depth the lower sort
    order draws first, whatever order they came in"` fails with the key ignored. Checked by a probe
    logging both programs' full draw order: every one of the level's 221 touching or overlapping
    equal-depth pairs stacks alike in the editor's view and the game, and walking sprites first
    without the key flips the 9 tile-against-sprite pairs.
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
- **Filtering is per quad (`Quad.filter`), and comes from the asset** — `filter` in atlas and
  texture metadata, which `sprite.resolve` and `tilemap.buildQuads` copy onto the quad. It was
  `Desc.filter`, one sampler for the pass, which made it the game's setting (`game.Art.filter`) and
  every program drawing the game's art had to be told it — the editor copied it. On the asset, a
  pixel-art atlas and a painted backdrop in one frame are each sampled as they were made. The pass
  owns a linear and a nearest sampler, both clamped, pushes both indices, and a flag in each quad's
  texture word picks one (`nonuniformEXT`, since neighbouring fragments may differ). Two indices
  pushed and one bit per quad, not a sampler index per quad: the record stays small and
  `max_samplers` is not capped by a bit field. The golden test's `"each quad is filtered as it asks,
  nearest and linear in one frame"` probes either side of a texel boundary on one quad of each, and
  fails with either sampler used for the whole frame.
- **The pass draws onto a `Target` handed each frame**: colour and perhaps depth attachments, their
  formats, and whether the shader encodes sRGB — the scene images for the world, the output for the
  screen layer. Pipelines are built per set of formats on first use — colour, depth, and whether there
  is a mask — as the post pass's are per output format; they were one, made at `init` from the scene's
  formats, while the scene was all it drew to. The encode is a push constant, `encode_srgb`, for an
  output whose format does not encode on write; the sRGB curve is `shaders/color.glsl`, the one the
  post pass includes too.
- **`Desc.clear_color`.** `null` loads the colour a previous pass drew, which is how `Renderer2D`
  puts the background underneath; depth, where the target has it, is always cleared here, as the one
  pass that uses it — the scene's has, the screen layer's output has none.
- **Textures reach the shader through the device's global table.** Each quad carries its texture's
  global index (`Gpu.Context.textureIndex`) in its `GpuQuad`, and the pass's two samplers travel as
  push constants by their global indices. Nothing is written per frame, per batch or per texture, and
  `render` issues **one** `draw` however many textures a frame uses. Measured when the pass first went
  bindless: 41 distinct textures in 1 draw where the old 16-slot array needed 3, rewriting 17
  descriptors per batch per frame. It owned a table of its own then (sampler, array, slot map); the
  device's global tables replaced it and every other system's — see `src/core/CLAUDE.md` for why the
  table moved below the interface after all, and `src/vulkan/CLAUDE.md` for how it is kept.
  - Resolution happens in `render`, not `draw`. `draw` stays a plain append with no device call,
    which is what keeps the ordering and culling logic testable without a GPU, and it means only
    quads that survived culling cost a lookup.
  - **A quad names a texture, not an offscreen target.** A sampled target has global indices too,
    one per frame slot, but which is current is known only while recording
    (`CommandBuffer.offscreenTextureIndex`); drawing a render target as a sprite means a quad that
    carries a target handle and is resolved on the recorder — small, and waiting for a user.
  - **Per-frame *buffer* descriptors are unsupported**, deliberately: per-frame data reaches a shader
    through a **GPU address** (`CommandBuffer.gpuAddress`, below), and `getBuffer` rejects a
    descriptor naming a dynamic buffer.
- **Quads are pulled, not streamed as vertices.** No vertex or index buffer is bound: `render`
  writes one 80-byte `GpuQuad` per surviving quad into a dynamic `.storage` buffer, pushes that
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
  - **What it bought: 64 B per quad instead of 184** (160 B of vertices plus 24 B of indices; 80 B
    since normal maps, below), and the
    static index buffer is gone along with its three hazards — the `u16` index type that silently
    capped the renderer at 16383 quads, the heap-allocated staging array the index upload needed, and
    the `flushUploads` every growth had to do before `destroyBuffer` would run. The vertex shader now
    does four multiply-adds per vertex that the CPU used to; that is free on any GPU.
  - **`GpuQuad`'s layout is asserted at comptime against the std430 offsets of `Quad` in
    `batch.vert`.** A field reordered on one side only draws garbage with no error anywhere, so it is
    pinned rather than trusted. **The flags ride in the texture word's top five bits** — unlit in bit
    27, distance in 28, nearest in 29, solid in 30, rotated in 31 — which is what kept the record at
    64 B until a normal map needed a second index, a word of its own (`normal_index`, the record 80 B,
    five 16-byte rows); `render` rejects a texture index that would reach them. 27 bits of index is still far past
    any device's table (the M4 Pro's limit is a million, 20 bits). The shaders read the same bits from
    `shaders/quad_flags.glsl`, and `"the texture word's bits are the ones the shaders read"` reads that
    header and compares, so a bit moved on one side alone fails a test rather than drawing the wrong
    flag; it fails with the bit moved in either file. `"the texture word keeps the index, the nearest,
    solid and rotated flags apart"` fails with the nearest bit moved into the index or onto the rotated
    bit, or the solid bit not packed; the distance and unlit bits have tests of their own.
- **A quad's texel is a colour or a distance (`Quad.coverage`)** — `.distance_field` for a font's
  glyph: red is the distance, 0.5 on the edge, and the quad is its tint where the distance is past
  the edge. A flag bit, not a second pipeline: the record and the draw are the sprite's, only the
  fragment's last step differs, and a frame of text and sprites stays one draw in one depth order.
  - **Drawn at its texels' size or larger, the edge is spread over one screen pixel from the field's
    own gradient** (`smoothstep` across `fwidth`-style derivatives in `sprite.glsl`), so it is equally
    sharp at any size. Golden-tested on a hand-made disc field (`"a distance-field quad is its tint
    inside the edge…"`): the tint inside and the clear outside exactly, a pixel on the edge between;
    ignoring the bit and a hard threshold each fail it.
  - **Drawn smaller, each pixel is covered by its share inside the edge**: four samples at the centres
    of its quarters, each read at the mip level made for a quarter (`textureGrad`), each the share of
    its quarter inside — the distance against how far it moves across the quarter, a ramp, exact for a
    straight edge — and their mean. **Found zoomed out in the editor**: one sample per pixel skipped
    strokes thinner than a pixel ("Down + jump" read "Dowr + jum:" at half the default zoom, scattered
    white pixels at a quarter), and the gradient, flat wherever the field ran out within a pixel, made
    every edge hard. The page's mip levels were already sampled; what was wrong was how a pixel's
    coverage came from them. `smoothstep` per quarter, the obvious first version, undercounts a
    quarter the edge only clips.
  - **That needs the field's range, so the quad carries it — a reversal.** "How far the distance moves
    across a pixel" is texels per pixel, from the coordinates' derivatives, over the range. This bullet
    said the shader "needs no per-quad parameter", and that pushing one "would cost record bytes the 64
    have none of"; the record has been 80 B since normal maps, with three words of padding, and the
    range (`Quad.DistanceField.range`, `GpuQuad.field_range`) takes one. The gradient alone cannot say
    it: it is zero where the field has run out, exactly where a minified pixel needs it.
  - Golden-tested on a hand-made straight edge four texels to a pixel (`"a distance-field quad drawn
    smaller than its texels…"`): a pixel three quarters inside covered three quarters, one wholly
    outside the clear, one inside the tint. One sample at any size, the range ignored or not passed,
    and the four samples at one point each fail a probe; `smoothstep` per quarter fails the text
    reference. The text reference changed with it — Inter at 40 pixels per em from a 48 bake is
    minified — with the same ink to a tenth of a pixel's worth (1087 pixels of coverage), edges spread
    a little wider.
- **A quad with no texture is a solid quad of its tint** (`Quad.texture = null`, the solid bit;
  `batch.frag` returns the tint without sampling). Optional rather than defaulted, so a forgotten
  texture is not silently a white square, and no white texture has to be loaded to stand for "none".
  What `Renderer2D.Lines` draws with. The golden test `"a quad with no texture is its tint,
  exactly"` puts a magenta texture at table index 0 — the index a solid quad's word carries, unread —
  and fails with the shader's branch removed, at exactly magenta times the tint.
  - **The golden test passed unchanged on the first run**, all three cases — including depth 3 with a
    decoy in earlier slots, which is what catches a frame handed another slot's address. Checked by
    inversion: swapping the V table, reversing the rotation shift, and handing every frame slot 0's
    address each fail it; the last fails *only* the depth-3 case, which is the decoy doing its job.
- **Capacity grows; it is not a cap.** `Desc.max_quads` (default 1024) sizes the quad buffer, and
  `render` doubles it when a frame submits more rather than returning `error.TooManyQuads`. `draw`
  already grows its own columns, so the cap was only ever about the GPU buffer. Measured: 100k quads
  renders from the 1024 default via growth, with no validation complaints — re-measured after the
  move to pulling. Budget it — a quad is 80 B and the buffer is *dynamic*, so 100k quads is 24 MB at
  a frame depth of 3 (it was 48 MB of vertices before, and 19 MB before normal maps).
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
  - The bound is the quad's transform's own (`math.Transform2D.bounds`, which was the private
    `quadBounds` here before `math` gained one rotation for every site), and ignores `source`: it moves
    texture coordinates, never geometry. It is the **exact** box around the turned quad, and never
    smaller, which is the only safe direction — keeping an offscreen quad costs one 80-byte write,
    dropping a visible one leaves a hole. `Orthographic.worldBounds`
    makes the same trade and is derived from `world_matrix` rather than `visibleExtent` alone,
    since the camera's own scale lives in the transform. Tests project the bound's corners through
    the real `viewProjectionMatrix` rather than re-deriving the expected numbers, which is what
    makes them catch a bound that disagrees with the matrix the shader uses.
  - **This does not save walking your entities** — by the time a quad is here its entity has been
    touched and its `QuadData` copied. Skipping entities wholesale is broad-phase, needs a spatial
    structure, and belongs to whoever owns them: the renderer has no idea how the world is laid
    out. Both are worth having; this one is nearly free and holds regardless of what the caller
    submits.

## renderer2d/SceneImages.zig

- **The renderer owns its scene images and hands them to each pass per frame.** Colour, depth and
  the unlit mask (the light section, below), created at the output's size and recreated when it changes; format, size and recreation travel
  together, so one place owns all three. There used to be a public `SceneTarget` that renderers
  borrowed by `*const` pointer, sitting *above* them the way URP's `UniversalRenderer` or Unreal's
  `FSceneTextures` do, so several renderers could share one depth buffer. With the passes private to
  one renderer, nothing else shares them: the owner is the renderer, and passing the images per call
  rather than by pointer is what let `Renderer2D` stop being heap-allocated.
  - **The scene format is the engine's choice, never the output's**, and defaults to
    `r16g16b16a16_sfloat` — linear, 16-bit float. Every pipeline that draws into a scene is built
    against it, so inheriting the swapchain's would make all of them depend on whatever the driver
    offered; `Swapchain.selectSurfaceFormat` even falls back to `formats[0]`. Pinning it leaves only
    what draws onto the output coping with its format — the post pass and the screen layer — which
    is their job.
  - Linear float rather than an 8-bit display format because a scene is **scene-referred**:
    blending belongs in linear space, values above 1.0 have to survive for exposure and bloom, and
    tonemapping needs something to tonemap *from*. The cost is 8 bytes per pixel instead of 4, which
    scales with resolution rather than with scene complexity. `Options.formats` still lets an app ask
    for LDR, or no depth.
  - **Resizing builds the new images before destroying the old**, so a failure leaves the renderer
    drawing at the old size; destroying waits for the device, affordable because sizes change on a
    resize, not per frame.

## renderer2d/PostPass.zig

- **The post pass turns the scene into the output**: the scene multiplied by the light image where
  the unlit mask lets it, bloom added, exposure and the tonemap applied, then the encode — each
  step the light section below describes. At the environment's defaults it is exactly a copy with an
  encode. **It was `BlitPass`**, the copy it began as; once it lit, bloomed and tonemapped, the name
  and six comments said something false, and a cleanup renamed it.
- **It is not a quad**, which is why it is not the sprite pass drawing one.
  It has no camera, no transform, no batching, no depth and no blending, and the standard
  full-screen *triangle* is generated from `gl_VertexIndex`, so it binds no vertex or index buffer
  at all. Routing it through a quad renderer meant computing aspect → world extent → quad scale →
  view-projection only to arrive back at the identity, and re-deriving that scale on every resize.
  - **One pipeline per output format, built on first use and cached.** The output is an argument to
    `render`, so one renderer can present to a surface and to an offscreen image; each format needs
    its own pipeline and its own encode decision.
  - **It converts scene-referred to display-referred, which is the reason the scene format can be
    pinned.** The scene is linear fp16; the output is whatever the device gave us. Against an sRGB
    attachment the hardware encodes on write and the shader must *not*, or the curve is applied
    twice; against any other format the shader must. The pass decides per output format (`Format.Color.isSrgb`, by name — `Format.Color` mirrors Vulkan's spelling and the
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
  - Orientation is the identity, without a flip, unlike `batch.vert`: `uv.y = 0` maps to
    NDC `y = -1`, which is the top in Vulkan, and samples texel row 0, which is also the top. The
    quad path needs its V inversion because `orthographic` negates Y so world +y is up; the
    triangle writes NDC directly and needs none.

## The passes' shared parts

- **What several passes do is written once, in a part file of its own** (root `CLAUDE.md`, one answer
  per question): `fullscreen.zig`, the full-screen triangle's pipeline, which the background, bloom
  and post passes each built from the same description; `pipeline_cache.zig`, pipelines made per key
  on first use, the sprite pass's per set of formats and the post pass's per output format;
  `record_buffer.zig`, a per-frame storage buffer of records read by address that doubles when a
  frame needs more, the sprite pass's quads and the light pass's lights — the light pass's growth was
  a copy of the sprite pass's, its comment said so. In the shaders, `quad.glsl` (a quad pulled as six
  vertices, its corners), `quad_flags.glsl` (the texture word's bits, which `batch.vert` and
  `sprite.glsl` each wrote) and `lit.glsl` (the light image and the mask applied at a point, for the
  post pass and bloom's first level). Each was a cleanup's; every golden reference stayed byte for
  byte through it.
- **The output's colour format is read once a frame**, by the renderer, and handed to the post pass
  and the screen layer; each read it for itself.

## renderer2d/Lines.zig

- **`renderer.lines(style)` draws lines, polylines and arrows as solid quads** stretched and turned
  (`lineQuad`, tested against its ends and `atan2`), so they are sorted, culled and blended with the
  frame's sprites; no second pipeline. Widths are world units, right for what an app shows at its own
  zoom; an editor's hairline outlines are its UI's, from the same shapes. A value holding the renderer
  and a width and depth, the colour per call, because a colour per call is what the physics view's
  drawer asks for (`physics/debug_draw.zig`), and `Lines` is that drawer as it stands.
- **The renderer's, not a loose helper — a move.** It was `engine.debug_draw` at the engine's root,
  importing the renderer and physics both, with the physics view in the same file (root `CLAUDE.md`,
  Structure: drawing is the renderer's, and subsystems do not import sideways). Admitted by the helpers
  rule all along: the platformer drew its contact view by hand — a white atlas texel stretched into a
  bar, its sprites re-tinted and tinted back every update, a tint field kept twice to do it — and every
  app with physics would.

## renderer2d/Renderer2D.zig

- **`Renderer2D` is the 2D renderer: background layers, then depth-sorted sprites, into scene images
  it owns; lit, bloomed and tonemapped onto whatever output it is handed; then the screen layer over
  that.** The chain is correct only with every clear and load agreeing — the background clears the
  scene; the sprites load colour, clear depth and the mask; the light pass clears its image to the
  ambient; bloom reads the lit scene; the post pass samples them all into the output; the screen layer
  loads the output — and that agreement lives here, once.
  - **The passes are private — a reversal.** They were public, on the argument that an app wanting
    two sprite passes on one depth buffer or a post-process would assemble its own chain from them.
    In practice they exist to make this frame, a public pass is a contract on its internals (the
    scene images, the clear order), and the global tables mean a different renderer needs none of
    them: it is written against `Gpu.Context` the way this one is. The golden test drives
    `Renderer2D` only.
  - **It is handed its output each frame and sizes itself from it**: `render(frame, camera, output)`.
    There is no `resize` and no event to forward — a window resize and a docked viewport being
    dragged are the same case — and the renderer knows nothing of windows. That retired
    `WindowView`, which bundled a window, its surface and the renderer; the app owns the window and
    surface now, and the runtime keeps the surface its window's size (`src/core/CLAUDE.md`).
  - A plain value (`init`/`deinit`): nothing points into it, since the passes take the scene images
    per call.
  - **The scene clear is the first pass's.** The sprite pass loads (`clear_color = null`) and the
    background pass clears, even with no layers.
  - **An output with no area draws nothing** (a minimised window), and the recorded draws are dropped
    as they would have been after drawing.
  - **The screen layer draws in the output's pixels, over everything** (`drawScreen`): a second
    `SpritePass` instance, rendered onto the output after the post pass, with no depth and a camera of its
    own — one unit a pixel, the origin the output's bottom-left, y up, the world's orientation, so a
    sprite or a text is placed the same way in either (`text.Placement.layer`). Display-referred: it
    skips the scene, so nothing the post pass does to the scene reaches a HUD. A second instance, not a
    second `render` of the first, because a pass writes its frame slot's buffer from the start each
    time. `renderer2d/screen.zig` places against the output's corners and edges (`Anchor`,
    `placeAt`). Golden-tested: a screen quad on exact pixels with the world camera far off and zoomed,
    encoded once through an sRGB and a unorm output; the world camera, the origin at the centre and a
    missing encode each fail it.
  - **`render` is the last scene call, not the last call of the frame.** Command buffers are
    submitted in the order they are vended, so an overlay recorded after it — an editor's UI —
    lands on top of the same output. That is why there is no overlay hook.

## renderer2d/BackgroundPass.zig

- **Background layers are not quads.** A background repeats without end and moves at a fraction of
  the camera's speed; a quad sits at one place in the world. With sprites it would take a quad large
  enough for any zoom, or copies re-placed to keep up with the camera — and a repeating sampler,
  which the sprite pass does not use, since clamping is what keeps sprite edges clean. So each layer
  is the full-screen triangle (`fullscreen.vert`, shared with the post pass and bloom), and
  `background.frag` maps the pixel back to the world and into the layer's tiles.
  - **NDC → world is an affine taken from the camera once per frame** (`Orthographic.ndcToWorld`),
    not an inverse matrix, so zoom and rotation are right for free and the shader does two
    multiply-adds. The camera's, not this pass's — it was a private function here, the camera's
    inverse written a second time; see the camera's section.
  - **`parallax` per axis; 1 is fixed in the world, 0 fixed on screen.** Zoom applies to every layer
    regardless. A zoom-independent layer would be a field of its own; nothing wants one yet.
  - **`repeat_y = false` is a band cut off in the shader, not a clamp.** Clamping would smear the
    band's edge row across the rest of the screen; a discard lets the layers behind show through.
    **It samples before it discards**: a mip level is chosen from the derivatives across a 2x2 quad
    of pixels, undefined once one of them has been discarded, so a band's top and bottom rows could
    read a wrong level. `"a background layer drawn at half size samples its first mip level"` pins
    the level; the edge itself is undefined behaviour no probe can reliably show.
  - Immediate, like the sprite pass: `draw` records, `render` draws in recorded order (back first)
    and forgets. Each layer pushes its texture's global index and the index of the pass's repeating
    sampler for the layer's `filter` — its texture's, as for a quad. `"each background layer is
    filtered as it asks"` puts a nearest and a linear band in one frame, and fails with either sampler
    used for both.
  - **Golden-tested by probes derived by hand**: tiling and wrap in both directions, the seam, half
    parallax shifting a layer, the band's edges, a half-alpha layer over another. Inverted: dropping
    the V flip, ignoring parallax and ignoring `repeat_y` each fail probes.

## Helpers an app would otherwise write: `AssetSet`, `SpriteRef`, `PanZoom`, `Follow`

The platformer is the check on these: its `game/Game.zig` is meant to be engine calls plus game logic,
and every one of these replaced code that was plumbing there (see `examples/platformer/CLAUDE.md`). The rule that
admits one: **it is the same code in every app, and getting it wrong fails silently.** The rule that
keeps one out: it decides something only the app can — which is why there is still no
`instantiate`, and why the authored → live loop stays in app code.

- **There is no window helper inside an app any more.** `WindowView` bundled a window, its surface,
  the scene images and the passes, and shrank as `Renderer2D` took the renderer's parts; once the
  renderer was handed its output per frame, what was left was creating a window and a surface — two
  calls an app made directly, once the runtime kept a surface its window's
  size. Then the window left apps altogether: an app declares its canvases, and the runtime makes
  each a window (`src/application/CLAUDE.md`).
- **`assets/AssetSet.zig` is asset *ownership*, for every kind, and nothing else.** `Assets` counts loads, so every load needs
  exactly one unload, and an extra one frees an asset another owner is using (`src/core/CLAUDE.md`).
  The set holds one reference per asset however often it is loaded through it, and `deinit` gives back
  exactly those. A reference is recorded only once its load succeeded, and given back on a later
  failure only then — unloading after a failed load would release another owner's. **Its getters
  (`texture`, `atlas`, `tilemap`) answer for what the set holds, never for what is loaded**: a map a
  hosted game loaded vanished from under the editor when the game stopped, because the editor had
  asked the manager. Each rule has a headless test against a real manager that fails without it
  (`tests/assets/asset_set.zig`, which crosses from the engine into the runtime).
  - **One set, not one per kind — a merge.** It was `AtlasSet` and `TilemapSet`, the same list twice,
    while the platformer counted its background textures by hand with an errdefer of its own; the rules
    are the count's, which knows no kinds.
  - **Sprite resolution left it for `renderer2d/sprite/sprites.zig`** (`engine.renderer2d.sprite`): the set resolved sprites
    into quads as `resolveSprite`, which had it importing the renderer and logging under `.sprite` —
    two jobs in one type.
- **How art is drawn is the asset's: `pixels_per_unit` and `filter` in atlas and texture metadata**
  (defaults 100, Unity's import default, and `linear`; the platformer's art says 16 and `nearest`). It was `world_per_pixel`, a number every
  caller passed — the game declared it (`game.Art`, since removed), the editor copied it from there to
  draw the scene as the game did — which made one property of the art a contract between programs. On the asset, a
  sprite (`makeQuad`), a tile (`buildQuads`) and a background tile (`Texture.worldSize`) are sized the
  same in every program with nothing to restate, and sampled the same (the sprite pass's filter
  bullet). Checked by the first-frame quad probe: identical, since 1/16 is exact either way, and every
  quad `nearest` once the registry said so.
- **`engine.renderer2d.sprite` turns a named sprite into something drawable.** `lookup(set, ref)` loads the
  atlas through the set, finds the name and logs an unknown one (the error alone cannot say which);
  `resolve(set, ref, placement)` is `lookup` plus `makeQuad`: size from the **untrimmed** bounds →
  `Atlas.Sprite.transform`. `lookup` alone is for what needs a sprite's rects without a quad — the
  platformer swaps its player's pose by source rect, and used to resolve three whole quads to read
  `.source` off them.
  - **`resolve` returns a `Renderer2D.Quad`, not a drawable sprite type of its own.** A drawable sprite
    *is* a quad — the same fields — and a second struct with identical fields would be a mirror
    to keep in step. (`engine.renderer2d.sprite.Sprite` is the *authored* component, which names a sprite rather than
    drawing one.) The day a sprite needs more than a quad (animation frames), that is a new type with a
    reason to exist.
  - `makeQuad` is the pure part and is what the unit tests drive, with a hand-built `Atlas.Sprite`;
    `lookup` and `resolve` need a loaded atlas and so a device, and log at `.err` on an unknown name,
    which a unit test cannot (it would fail the test); both compose tested parts — the set's loads and
    `Atlas.find`. The split was checked by a probe diffing the platformer's first-frame quads: identical.
- **`renderer2d/sprite/Sprite.zig` is the standard sprite component**: a `SpriteRef` and a tint, its
  `placeAt(transform)` the `Placement` that `sprite.resolve` takes. **Tints are
  `math.Color` (`engine.math.Color`) throughout** — quads, background layers, placements — not `Vec4f`,
  so a reflected editor knows a colour by its type. The inspector used to guess one from a field called
  `tint` or `color`.
- **Sprites animate by their atlas's frame tags** (`renderer2d/sprite/`): the `SpriteAnimation`
  component names one — beside a `sprite`, whose atlas it plays from — with a speed and whether it
  plays; `Playback` is the live clock an app keeps per animated sprite (`advance`, `play`, which
  restarts only a different animation, `findFrame`), started from a component by `lookupAnimation`,
  which logs a name the atlas lacks as `lookup` logs a sprite's; `resolveFrame` draws one frame of an
  atlas, each its own size and trim. A sprite drawn as its animation shows at a time with no live
  state was `resolveAnimated` here, called by the editor alone; it is the editor's now
  (`SceneDrawing.resolveSprite`), a `Playback` started and advanced by its clock, since drawing an
  authored scene without its game is editor behaviour. **Which frame shows when is the animation's own
  question** (`Assets.Atlas.Animation.findFrame`, `src/core/CLAUDE.md`), so the clock here is only a
  clock. A drawable animated sprite is still a quad, re-resolved as its frame changes — the "new type
  with a reason to exist" the next bullet anticipated turned out to be the clock alone.
- **`renderer2d/sprite/SpriteRef.zig` names a sprite in authored data**: atlas handle plus `BoundedString(32)`
  name, which serializes by reflection as a nested object with no code of its own. Named, not
  indexed, for the reason in `examples/platformer/CLAUDE.md`.
- **`scene.loadAsset` was declined once and admitted later; the reason changed.** It was declined
  because "coupling `engine.scene` to the asset service buys two lines". It buys seven, and the
  part that earns it is turning a parse failure into a log line naming the field and the entity
  (`Diagnostics.format`). `parse` stays the bytes-taking primitive. It unloads the bytes on every path; an app that wants them kept
  calls `parse` itself. It is `engine.scene`'s now, not the generic storage's, because it also
  resolves prefab instances (`scene/`, below) — a loader that did not would be a second, wrong way to
  load a scene.
- **`scene.measureDrawnBounds(scene, *AssetSet)` is the box around what a scene draws** — each
  sprite's quad as the renderer draws it, each tilemap's whole grid — for a camera that frames a level
  or keeps to it. The platformer built it by hand, a sprite guessed at a unit square around its position,
  and the editor through its own drawing; both ask here now. What cannot be resolved draws nothing and
  is left out. Tested against the real manager headless (`tests/assets/asset_set.zig`), inverted for
  the tilemaps and for their scale.
- **`math.Color.fromSrgb8(r, g, b, a)` names a colour as a picker shows it**, converted at compile
  time: the platformer's sky was its linear values worked out by hand.
- **There is no engine type for drawing an authored scene without its game.** `SceneDrawing` was one
  here, and it moved to the editor (`editor/src/scene_view/SceneDrawing.zig`): it interprets the scene a second
  time, imitating the game, and its picking, outlining and caching are editor choices. The pieces any
  host shares stay here, per component — `sprite` resolution, `tilemap.buildQuads`/`bodies`/`grid`,
  `BodyDesc.placeAt`, `Transform2D.contains`.
- **`camera/Follow.zig` follows a point, with a dead zone, smoothing and level bounds.** Every
  side-on game writes it and gets the same two things wrong: smoothing by `rate·dt` (frame-rate
  dependent, overshoots past 1) instead of `1 − exp(−rate·dt)`, and bounds that ignore the view's
  own extent. Each is pinned by a test that fails when inverted.
- **`camera/PanZoom.zig` is a controller beside the camera, not a mode of it.** How a camera moves
  is a gameplay decision; this is the one a debug view, a platformer or an editor viewport wants.
  `update` reads `Input` and `apply` does the maths on an `Intent`, so the maths is tested without
  faking `Input`. It clamps every frame, not only after a zoom, so a range set while out of range
  takes hold at once.
  - **`Intent.anchor` zooms about a point** — what is under the cursor stays under it, as in every
    editor and map. The correction is applied *after* the clamp, so it follows the zoom that happened,
    not the one asked for; the test holds the zoom at the range's top and fails if the order is
    swapped. **`drag`** moves the camera so the world point under one pixel ends under another — the
    view follows the mouse — through `pixelToWorld`, so a turned or scaled camera drags right too.

## No game interface — a removal

- **The engine has no `game/` any more.** `engine.game` was the interface a game implemented so a
  host — the `shell` module's `Shell`, or the editor — could run it: `Services`, `Request`,
  `Hosted(Game)`, `check`. The game is an app now (`application`, `src/application/CLAUDE.md`): it
  declares the canvases it draws to and is handed a `Context`, and the runtime and the editor both run
  it as an `application.Hosted`. `Hosted`, the edge-clearing rule and `check` moved there with their
  tests; `Services` became `Context`; `view_size` became the canvas's own `framebufferSize`. Design
  and what was weighed: `docs/design/app-is-the-game.md`.
- **Still true, and why it lived here**: a game is logic over a live world it builds from a scene,
  and never creates a window or quits the process. What changed is that it no longer needs a second
  contract to say so — a declared canvas the host provides is not a window the app owns.
- **The engine still never names the app contract**, and does not need to: nothing in the engine
  runs an app. An app imports `egg-9` for what it builds with and `application` for what it is.

## physics/

- **The debug view is physics' own, drawn through a drawer it declares** (`debug_draw.zig`,
  `World.debugDraw(contacts, drawer, style)`): every collider outlined, those in a touching contact
  again, each touching contact's normal as an arrow from `b`. The drawer is anything with `polyline`
  and `arrow` — `renderer2d.Renderer2D.Lines` is one — so physics names no renderer and the renderer
  no physics; Box2D's `b2DebugDraw` is the same shape. The shapes are physics' own (`Placed.outline`:
  a box's corners, a circle's sides), so a debug view and the editor trace what the narrow phase
  tests. Tested headless with a recording drawer, which the old view, written against the renderer,
  could not be: the outline counts and the arrow's base each fail when inverted.
- **Detection first, then dynamics on exactly those contacts.** `World(User).findContacts` reports
  every overlapping pair with a unit normal (from `a` toward `b`) and a penetration depth; it was the
  whole subsystem first, and the normal and depth are what the solver now consumes. What a contact
  *means* beyond a push — a trigger, damage, a pickup — stays the app's call.
- **`step(dt)` is one call by default and two public phases when the caller needs a say:**
  `predictContacts`, then `solve`. A caller with a rule of its own clears `Contact.enabled` between
  them. That is the flexibility point instead of a per-pair callback: the rule is ordinary app code
  over an array with all of the app's state in reach, and the solver stays a plain loop. The rules
  every app wants are **data** instead — `Kind`, `sensor`, `one_way`, layer masks — so they cost a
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
  gap; `Contact.isTouching` tells them apart). The solver lets a speculative pair close exactly its gap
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
    0.47, 0.77 and 1.18. The platformer's `[`/`]` change the sub-step count live.
- **Internal faces: no ghost collisions on tiled floors.** A crate whose corner sits exactly on the
  seam between two floor tiles touches the next tile's *side* as much as its top, and a horizontal
  normal there stopped a sliding crate dead — measured, after exactly one tile. Faces two static
  boxes share (same orientation, coplanar, covering the whole face) are marked internal from the
  broad phase's static pairs each query, and the narrow phase never reports a normal through one
  (`narrow.measureSeparationCulled`); if every candidate face is internal, the unculled answer stands, so a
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
    what that means — the player dies, the platform stops, the crate breaks — is the app's decision,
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
    covers ten start offsets with the platformer's own numbers.
  - **It used to move the dynamic body's position and keep going**, which drove a crate the player
    landed on into the floor every frame, squeezed between two infinite masses, until past half a
    tile the narrow phase said the shortest way out was *down*. The off-centre landing, hard landing
    and side-push tests fail against that version.
  - **Not shape casts**, though the world has them now (below). A cast stops exactly at first
    contact, but answers one motion against still bodies; the slide pushes out, removes what is
    blocked and goes on, handing speed to what it pushes, all of which step-and-push does with the
    narrow phase it already has. Rebuilding it on casts would change every number the platformer's body
    probe pins, for no behaviour anyone has asked for. Linear in body count per sub-step; a spatial
    index is the change when a level is not cheap.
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
  per body, and the app writes positions in with `setTransform` each frame. Reading an app's entity
  store directly would tie physics to one entity layout. `User` is what comes back with a contact —
  the platformer uses its entities' handles — so the app needs no reverse map. Bodies live in a
  `SlotMap(.body, Body)` for the generational handles; `BodyHandle` is `SlotHandle(.body)`, so a body
  handle and an entity handle cannot be swapped. It was an `EntityStore(Body)` behind a hand-written
  `BodyHandle` and two conversions, which is what a tag on the handle type replaced.
- **`BodyDesc` is the authored part of a body** — collider, kind, sensor, one-way, layer, mask,
  gravity scale, damping — and an entity's `body` component. Its own type rather than `Body` with
  fields left out, because `Body` is generic over the app's `User` and an authored component cannot
  be: the file is written before any live handle exists. `World.addFromDesc(desc, position, rotation,
  scale, user)` copies every field by name; its test sets each one away from its default and fails if a
  field is dropped. **`BodyDesc.placeAt(position, rotation, scale)`** is the same collider placed —
  what an editor outlines, so the outline is where the body collides; its test compares it with the
  body `addFromDesc` made, and fails if the scale is dropped.
- **A collider has its own dimensions, never the art's; the entity's authored scale applies — a
  reversal.** A sprite's drawn size is padded, trimmed, animated, and deriving a collider from it would
  let art changes move gameplay, which is why Box2D, Chipmunk and Godot give shapes their own
  dimensions. That rule stands. What changed is that `entities.Transform` gained `scale`: this bullet used
  to read "colliders ignore the body's scale", when the only scale there was the art's. An authored
  scale is a deliberate choice about the entity, so `Collider.scaled` applies it when the body is made
  (`addFromDesc`): a box per axis, a circle by its larger axis — a non-uniformly scaled circle would be
  an ellipse, which is not a shape here, and the larger axis keeps it covering what it scaled — and
  the offset with sign, so a flipped entity's collider sits on the mirrored side. It is applied once:
  `setTransform` moves and turns a body, never rescales it. Rotation applies throughout. `Collider` is
  plain data (`shape` union plus a rotated `offset`), so it sits in an authored `BodyDesc` component
  and serializes by reflection.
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
  world tracks no begin/stay/end state of its own, which would go stale the moment an app moved a body
  by hand. Skipping the per-bucket pair ordering fails the brute-force and the carried-order tests.
- **Layer masks are symmetric**: a pair collides only when each body's mask has a bit of the other's
  layer, so neither side's settings can force a contact on the other.
- **Layers and masks are `physics.Layers`, not `u32`**, so a tool knows a bit set by its type — the
  inspector shows one in hex — as it knows a colour by `math.Color`. Saved as the number it holds
  (its own `jsonStringify`/`jsonParseFromValue`), so scene files read as before; the platformer's level
  loads unchanged and the editor saves it byte for byte.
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
- **Casts ask how far a point or a shape moves before meeting something** (`casts.zig`, pure
  geometry; `World.castRay`, `castRayAll`, `castShape`, `castBody`): the hit's body and user, its
  fraction of the motion, the surface's normal pointing back at the caster, and the point (a ray) or
  where the shape's position stops (a shape). **A ray is a circle of radius zero**, so every cast is
  one sweep: a circle against a circle is a ray against their summed radius; against a box, a ray
  against the box rounded by the radius — two stretched boxes and four corner circles; a box against
  a box is the separating axis test over time, the first contact the latest entry over the four axes;
  a box against a circle the circle swept back. Exact for motion without turning.
  - **Starting inside is a hit at 0, along the way out** (`narrow.collide`'s normal); touching is not
    inside, so a cast resting against a wall meets it at 0 moving in and not at all moving away — the
    same line detection draws. A ray grazing a box's edge exactly is not a hit, for the same reason.
  - **A one-way body is met only from above**: on its top face, within `moveAndSlide`'s 45° of its
    up, and never by a cast that starts inside it — a body on its way up through, as the slide lets
    it pass. `castBody` casts a body's own shape as that body collides: its layer and mask both ways,
    and never itself.
  - **Ties go to the lower handle**, and `castRayAll` is nearest first, a tie in handle order, so a
    result never depends on float noise between equal fractions.
  - **One `QueryFilter` for every question** — the casts, `queryPoint`, `queryAabb`: a `mask` of
    layers a body must be on (one-sided, since a query has no layer of its own), `sensors` (off: a query
    nearly always asks what is in the way, and a coin is not ground — Godot's default too), and one
    `exclude`d body, usually the asker's. The point and box queries took a bare mask and found sensors;
    nothing called them but their own tests.
  - **Every body is visited per cast**, behind a bounds check against the box the motion sweeps, which
    made casts three times faster: at 16k bodies a ray takes 105 µs, 314 without it (`bench-physics`,
    M4). A query through the broad phase is the change for a world where that shows; a level is a few
    hundred bodies.
  - Tested on hand-derived numbers per shape pair — a corner clipped and a corner just missed, a
    diamond meeting a square on its own face either way up — and against the narrow phase: 300 seeded
    scenes of turned boxes and circles, where the cast shape touches what it meets and a walk of 1500
    steps along its path finds no overlap before (`casts_test.zig`). Inverted: no corner circles, one
    stretched box, only one box's axes, the wrong face's normal, the far root, no start-overlap test,
    no swept-bounds extension; and in the world, the one-way rules, the self-exclusion, the layers,
    the sort, the sensor filter and the tie each fail a test.
- `queryPoint` returns every body containing a point, in handle order. Draw order is the caller's — the
  world has no notion of it — so an editor picking the topmost sprite sorts the hits itself.

## entities/

**An authored entity is a uuid plus components, at most one of each type.** `entities.Store(Components)`
holds them for a component set given as a struct type — field name for the key on disk and in every
call (`get(id, .transform)`), field type for the component. **The set a scene asset holds is the
engine's, `scene.Components`** (`scene/`, below); `entities/` is the storage and the format, generic so
its rules can be tested on sets of their own. There are **two** entity kinds, and `engine.entities`
knows only the first:

- **Authored** — the components: plain data, what a level file holds and what an editor edits.
- **Live** — whatever the app works with: a fat struct, pointers, handles into systems, caches, its
  own layout, and what each entity *means* to it. The engine never sees it.

- **Named for what it holds — a rename.** This was `engine.scene`, with `Scene(Components)` its
  generic; once the set was closed, the closed set needed a name an app would recognise, and the user
  found `engine.authoring` meant nothing. `engine.scene` went to what an app loads, and the storage
  under it took `entities` and `Store`. "Entities" here are always **authored** ones; live entities
  are the app's (`SlotMap`, below).

- **Components, because an editor has to know what things *are*.** The authored side used to be one
  app-defined fat struct, and an editor saw it only by reflection plus a hand-written `editorView`:
  a transform was a field named `position`, a colour a `Vec4f` the inspector guessed from the name
  `tint`, a collider an optional buried in the struct. Gizmos, colour pickers and tile brushes each
  need to recognise a *kind* of data, and a component type is that kind. The editor knows each by
  type, and since the set is the engine's, by name too.
  - **It is not a runtime ECS**, and that is deliberate: no systems, no archetypes, no iteration
    order anyone depends on. The platformer still builds a fat live struct from it. An app wanting an ECS
    at run time builds that from the components the same way.
  - **One of each type per entity.** Two sprites on one entity raise "which one does the gizmo move",
    and the answer is two entities. The case that looked like it needed many — a ground of hundreds
    of tiles — is one entity with a `Tilemap` and a `TilemapCollider` (below).
  - **Why a struct of components rather than a list of types**: the names on disk are chosen, not
    derived from type names a rename would change, and one comptime type drives storage, the file
    format and the editor.
- **Storage is an entity set plus one sparse `ArrayHashMap` per component type**, keyed by uuid:
  a hash lookup for a query or an editor, dense slices for walking one type (`all`). The entity set
  is separate because an entity with no components is still an entity — an editor creates one empty
  and adds to it. Removal is ordered, so walking a freshly loaded scene follows the file.
- **`Scene.Entity` is the whole entity as one value** — a generated struct with a `?T` per
  component. `entity(id)` reads it, `put` adds one, `replace` makes an existing entity exactly it. It
  is what an undo snapshot or a clipboard holds, and how tests build entities; copying it is a
  `memcpy`, because components are plain data.
- **`query(&.{ .transform, .sprite })`** yields the uuid and a pointer to each named component, for
  every entity that has all of them. It walks the first named component's map and looks the rest up —
  enough for authored data, which is walked at load and by an editor per frame. `"a query yields
  exactly the entities with every wanted component"` fails if only the first is checked.
  - **`constQuery` is the same walk through a `*const Scene`**, yielding `*const` components — what an
    app builds its live world with, from a scene it loaded and keeps nothing pointing into. One
    implementation serves both, differing only in the pointer types, so the query tests cover it;
    single lookups need nothing extra, since `entity(uuid)` is already const and returns every
    component at once.
  - **A scene is kept in uuid order — the order `save` writes — however its entities and components
    were added.** Every insertion that lands out of order re-sorts that map (`keepSorted`); a file
    loads in order already, so loading never does. The order matters because an app creating live
    entities as it walks inherits it, and the sprite pass's stable sort makes it the tie-break
    between quads equal in depth and `sort_order`.
    - **A reversal.** Walk order was insertion order, which a loaded file happened to make uuid
      order. An editor appending a new, pasted or undo-restored entity got a scene that walked one
      way while the same scene saved and loaded walked another — so the editor handed play a
      save→parse round trip, and still drew its own view in insertion order, stacking two
      equal-depth sprites one way while editing and the other while playing. One order everywhere
      removes the difference rather than converting at one of its edges. The test adds out of order
      through `put`, `add` and `replace`, and fails without each re-sort — the `add` case needed its
      own check, since a later `replace` re-sorting the map hid it.
- **`insertCopies` adds copies of a set of entities under fresh uuids** — a group copied by an app, a
  paste, a duplicate — and
  remaps references *within* the set to the copies, leaving references to anything outside it alone:
  a copied door still opens the switch it was wired to unless the switch was copied with it. All or
  nothing. The remap is `values.remapEntityUuids`, a walk over the same type vocabulary as the
  serializer.
- **`entities.defaultValue` is a walk over authored values, beside `eql`**: a starting value for a
  component added at run time or a union variant switched to (each field's own default, the first
  variant — `std.mem.zeroes` refuses a tagged union).
- **What left for the editor, by the shared-library rule** (root `CLAUDE.md`): `canonicalCopy` (the
  save→parse round trip play is handed — "a scene that cannot be saved does not play" is the
  editor's rule), `copyChanged` (one edit carried across a multi-selection leaf by leaf — inspector
  behaviour) and `componentOfType` (a game named its own components then, and only a tool hosting any
  game found them by type; with the set closed, it is gone). Each had come here as "a walk over authored values" or "every tool needs it";
  neither made it something an app other than the editor would call.
- **`entities.eql` compares authored values; `std.meta.eql` cannot.** It compares every byte, and a
  `BoundedString`'s unused tail is `undefined`, so two names reading the same text could compare
  unequal — a change check, an editor's undo among them, would see an edit where there was none. `eql` compares live contents
  only and walks into containers, since `BoundedArray.eql` compares its items byte-wise too. The test
  fails against `std.meta.eql`.
- **The engine's standard components each belong to the system that consumes them** (root
  `CLAUDE.md`, Structure) — `entities/` holds only what every system consumes. They are: `entities.Transform` (`position` with `z` as depth, `rotation`, and `scale` per axis — applied to what
  the entity draws and collides with, negative to flip; it defaulted in at `{1, 1}`, so files from
  before it load unchanged), `entities.Tag` (what code finds the entity by — see `scene/`), `engine.renderer2d.sprite.Sprite` (a
  `SpriteRef` and a `Color` tint, placed by the transform: the art's size is its atlas's
  `pixels_per_unit`, the entity's on top of it its `scale`), `physics.BodyDesc` (below),
  a tilemap's two — `renderer2d.tilemap.Tilemap` and `physics.tilemap.TilemapCollider` (below) —
  and `renderer2d.text.Text` (below).
  - **Scale was left out until an editor needed somewhere to write it.** The reasons for leaving it
    out — a sprite's size is its art, a collider's its own shape — still hold, and are what an
    atlas's `pixels_per_unit` and a collider's extents are. Scale is the third thing: an authored choice about
    one entity, which a scale handle has to land in. It flips with sign: a sprite mirrors, its trim
    offset with it (`Atlas.Sprite.transform` scales the offset by the base's signed scale), and a
    tilemap mirrors its grid.
- **Components are placed by `entities.WorldTransform`, never by the authored `Transform`.** A
  `Transform` is relative to the entity's parent, or to the world when it has none. Where it is in the
  world is computed from it and never stored, as `WorldTransform` (marked `live_only`, so a component
  holding one is a compile error). Every component's `placeAt` takes one: `Sprite`, `Text`, `Light`,
  and a tilemap's grid (`WorldTransform.grid`, which was `Transform.grid`). So an authored transform
  handed to a placement is a compile error, not a child drawn at its offset from the world's origin.
  - **A type, not a flag on `Transform`.** Whether a transform is relative to a parent is what the
    entity's parent says. A `local`/`world` flag beside it would be a second statement of that, able
    to disagree with the first: a "local" transform on an entity with no parent.
  - **Physics keeps its own vocabulary.** `BodyDesc.placeAt` and `World.addFromDesc` take a position,
    a turn and a scale, because a body is placed anywhere: a merged rectangle of tiles, a projectile.
    Physics knows nothing of entities. Whoever adds an entity's body reads them from its
    `WorldTransform`.
  - `WorldTransform.fromRoot` is the world placement of an entity without a parent.
- **A scene reaches the app as an asset, as bytes.** Registered with
  `zig build asset-reg -- add --scene=scenes/level.json`, loaded with `assets.loadScene(handle)`, and
  turned into components with `scene.Scene.parse(gpa, assets.sceneBytes(handle).?, &diag)` —
  `parse` is `load` over a fixed reader. `engine.scene.loadAsset` is the one-call path on top, which
  also resolves prefab instances (see the helpers section above and `scene/` below). The result borrows nothing from the bytes.
- **Format version 2**: `{"uuid": …, "components": {"transform": {…}, "sprite": {…}}}`. Version 1 —
  a fat struct under `"data"` — is rejected with `UnsupportedSceneVersion`; there is no reading it as
  components, and the one real file was migrated by a script and checked byte-stable.
- **Entities are written sorted by uuid, and each entity's components in `Components`' declaration
  order**, so an unchanged scene saves to the same bytes whatever order things were added in, and a
  diff shows only what an edit touched. Writing components in map order fails the byte-format test.
- **Two types, not one with transient fields.** It was one type, and keeping in-play state in it
  needed `scene_transient`, a handle↔uuid translation context threaded through the serializer, a uuid
  side table in the store and a two-pass load — all to let one struct be both the file and the live
  entity. Splitting them is Handmade Hero's stored/sim entity design: compact stored entities,
  unpacked into the form the frame works on, references remapped on the way.
- **Authored references are `EntityUuid`, in memory as well as on disk.** A uuid serializes as
  itself, so the serializer translates nothing, and it is what an editor needs anyway: stable across
  save, load, copy-paste, undo and prefab overrides. Live references are handles
  (`SlotHandle(.entity)`), and the two being different types is what makes mixing them a compile error.
- **A live handle in authored data is a compile error, by the handle's own declaration.** A type with
  `pub const live_only` — the sentence saying why — is refused wherever it sits, JSON hooks or not:
  `SlotHandle` declares it (live entities, physics bodies), `DistinctInt` too (every GPU and window
  handle), and an app may mark its own types. `components.aim.owner: slot_map.SlotHandle(.entity)
  cannot be saved in a scene — a handle into one process's SlotMap(.entity, …); authored data refers
  to entities by EntityUuid…`. Without it a handle would serialize silently as `{ index, generation }`.
  It was one type compared by identity, `T == EntityHandle`, which let every other live handle through
  and had the serializer importing the entity store.
- **Building the live world is app logic, and the engine offers no `instantiate`.** The app loads a
  `Scene`, queries it, and builds its live world. The one subtle part — reserve a live slot for every
  entity before building any, so a reference may point at an entity later in the file — is pinned by
  `"a live world is built from a loaded scene"` in `store_test.zig`, which fails if the reservation
  pass is folded into the build pass. The platformer's game (`init`) is the full working example. The
  `src/runtime/` module plays no part either way.
- **A uuid reference that names nothing is found by whoever resolves it**: the app while building its
  live world, or an editor when an entity is deleted. `save` and `load` do not check, and cannot: a
  reference may legitimately point outside the file once scenes link to each other.
- **`load` returns a new `Scene`**, so a failed load returns an error and nothing else; the testing
  allocator's leak check is what proves the partly built scene is freed.
- **Fields and components are matched by name, so the app's types can evolve under existing
  files.** A field the file lacks takes its default, or fails with `error.MissingField`; a field or a
  whole component the app no longer has is ignored, because refusing it would turn every removal into
  a migration. A union variant the type no longer has is an error — there is nothing to fall back to.
- **Numbers are parsed in the field's own type.** `load` asks `std.json` to keep numbers as text
  (`parse_numbers = false`), so an `f32` is parsed as an `f32` and a `u64` as a `u64`, never through
  an `f64`. Floats are *written* with `{d}` in their own width for the same reason.
- `Diagnostics` exists because a Zig error carries no payload. It records the innermost failing path
  (`components.door.opens`) and the entity's uuid. Logging the path instead was not an option: an
  `.err` log fails the very tests that check those errors.
- **Unsupported types are compile errors naming the field path, raised where `Store(Components)` is
  made**, not silent skips and not at the first `save`: live handles, pointers and slices, untagged
  unions, non-exhaustive enums, tuples, and a type with only one of `jsonStringify` and
  `jsonParseFromValue` (the writer keys on one, the reader on the other). **One comptime walk,
  `serialize.unsupportedReason`, returns the sentence or `null`** — a reversal of "these cannot be unit
  tests": as compile errors spread through the writer and the reader they could not be, since a test
  cannot expect a compile error; returned as a value, each rule has a test that fails with the rule
  removed. The writer and the reader raise the same sentence for a type that skipped the walk.
- **Pointers and slices are rejected for good, and the error says what to use instead:**
  `components.owner: *u32 cannot be saved in a scene — for owned data use BoundedString(N) or
  BoundedArray(T, N); to refer to an entity use EntityUuid, to an asset an asset handle; in-play
  state belongs in the app's live entity type`.
  - **A pointer is an address, meaningless on disk**, and every legitimate reference already has a
    type that serializes: `EntityUuid` for entities, asset handles for assets.
  - **An owned slice was the convenient answer for strings, and the wrong one.** It gives a component
    ownership semantics: copying it makes two owners of the same bytes, every edit has to go through
    an allocator, and every destroy path has to remember a free.
  - **Strings and short lists are `BoundedString(N)` / `BoundedArray(T, N)`** (`src/utils/bounded.zig`,
    re-exported as `engine.utils.BoundedString`/`engine.utils.BoundedArray`), stored inline so a component stays a
    plain value. Overflow is `error.CapacityExceeded`, never truncation: cutting text at a byte limit
    can split a UTF-8 character.
  - The serializer recognises both by **type identity**, ahead of the `jsonStringify` check, and the
    containers deliberately have no `jsonStringify` of their own: their elements are walked by the
    scene code, so every rule — the live-handle guard included — applies inside one too. A
    `BoundedString` must be valid UTF-8 to save (`error.InvalidUtf8`).
  - **Their unused tail is `undefined`, so compare with `eql`, not `==`.**
  - **Long text — dialogue, anything translated — belongs in assets**, referenced by handle, not in
    components; so does bulk data, which is why a tilemap's cells are an asset.

## scene/

**A scene holds the engine's components and nothing else** (`scene/Components.zig`: `tag`, `parent`,
`prefab`, `transform`, `sprite`, `animation`, `body`, `tilemap`, `tilemap_collider`, `text`, `light`,
`environment`), and `scene.Scene` is
`entities.Store` of exactly those. It is what an app uses — `engine.scene.Scene`, its queries — and
was `engine.authoring` until the rename above. Design and what was weighed: `docs/design/closed-scene-format.md`.

- **A reversal: the game declared its own set.** It held the engine's components beside its own
  (`Role`, `Spin`), so no tool could read a scene without the game's code, the editor carried a
  per-game contract to find the engine's among them, and a file's `"role": "coin"` meant nothing on
  its own. Now a scene says what is there and the app says what it means: a coin is a transform, a
  sprite and a body, and what touching it does is game code — like an ECS, where the engine's data is
  general and the logic is the app's.
- **The set names every system's components, so it sits above them**, a directory of its own — not
  in `entities/`, which the renderer imports for `Transform`, nor at the root, which re-exports and does
  not define. Each component still lives with the system that consumes it.
- **An entity's tag is what the app finds it by**, as it finds assets, and what an editor lists it
  by: unique within its scene, never empty, and on every entity of a scene (`entities.Tag`). The build generates `asset_names.<scene>_entities.<tag>`,
  each an `asset.EntityUuid` (`src/tools/asset_registry/CLAUDE.md`), so retagging an entity breaks the
  build of the code that named it rather than losing it at run time. It was a free label for people
  that five coins shared, then the `name` component made the tag — and spelled `tag` once that was
  what it was, since its doc comment still said two entities could share one.
  - **`findTagConflicts` applies the rule to a scene in memory** — what a tool checks before writing a
    scene the build would refuse — through `asset.scene.findTagConflicts`, the one statement of it,
    which the build applies to the file; **`findTagOwner`** is whose a tag is, for a tool about to give
    it to another entity. Tested, inverted. An empty tag is refused where text becomes a tag and back:
    `entities.Store` reads and writes the tag key (`asset.scene.tag_component`) and fails with
    `error.EmptyTag` there. A compile-time check pins that key to the `entities.Tag` component, so the
    build reads tags under the right key.
  - **Every entity has one — a reversal.** The tag was optional, and an editor listed an untagged
    entity by its uuid. A separate display name was weighed and declined by the user: two names for
    one entity, one of which code cannot find it by. So the tag is the name. A scene with an untagged
    entity fails the build (`asset.scene.readEntityTags`, `error.UntaggedEntity`) and `loadAsset`, and
    `findUntagged` is what a tool checks before saving. A prefab's entity has none; its instances
    have their own.
- **Every entity of a scene has a transform**, as it has a tag: every entity is somewhere, and an
  entity without one drew nothing while a sprite or a light on it said only `NoTransform`.
  `findUntransformed` is the rule; `loadAsset` refuses a scene breaking it
  (`error.UntransformedEntity`) and a tool checks before saving. A prefab's entity has none — each
  instance supplies its place — and `Hierarchy` still places a transformless entity at its parent's
  origin rather than failing, for a scene not yet checked.
- **An entity may have a parent (`parent`, an `EntityUuid`), and its `transform` is then relative to
  the parent's world placement** — position, turn, scale and depth, so a child keeps its depth
  relative to its parent. Without one, the transform is relative to the world.
  - **A relation, not a scene graph.** The root `CLAUDE.md`'s "avoid scene-graph complexity" is kept:
    nothing owns an entity, nothing traverses the scene each frame on the engine's behalf, and a
    scene holds only each child's one uuid. `scene.Hierarchy` is computed from it by whoever needs
    world placements: each entity's `WorldTransform`, its children, a parent-first order (each
    entity's descendants the run after it), `isAncestor`. An app builds one when it builds its live
    world, an editor each frame.
  - **The parent is on the child — one uuid, and the children derived.** A children list on the
    parent would be a second statement of the same relation. A reparent would then edit three
    entities, and a child copied without its parent would leave a stale entry in another. With the
    uuid on the child, `insertCopies` keeps a copied group's structure by its existing remap, and an
    editor's undo, diffing the scene, sees a reparent as one entity's edit.
  - **Composition is `math.Transform2D.compose`**, exact whenever the result has no skew: a uniform
    parent, or a child turned by a multiple of a quarter. Otherwise the skew is dropped, the same
    limit a quad's `Transform2D` has. Turns add, so a child turned past a circle stays so.
  - **A parent naming nothing, or a cycle, is `BrokenParent`'s to decide**: `.fail` for a load
    (`error.UnknownParent`, `error.ParentCycle`), `.as_root` for an editor drawing a scene whatever
    else is wrong, with each such entity listed in `broken`. `loadAsset` checks it, so a game's load
    fails on a bad file rather than placing it wrongly.
  - **Bodies: a body is placed at its entity's world placement when it is added.** A dynamic body is
    physics' from then on; only a kinematic or a static body follows a moving parent, moved by the
    app. Following is the app's, as building its live world is: `"a live world follows a moving
    parent: the recipe"` in `scene/hierarchy.zig` keeps each child's own transform and its parent's
    handle, and places the children again, parent first, after whatever moves the parents.
  - **A prefab holds no parent** (`error.ParentedPrefab`), and `resolve` never takes one: where an
    instance is placed is the instance's own, as its tag is.
- **App data that differs per entity is app code keyed by tag** — the saw's spin speed in the
  platformer. A kind of entity the app knows without naming each one is a prefab's instances, below.
- **A prefab is one entity's components without a place, as an asset** (`src/assets/CLAUDE.md`: a
  scene file of exactly one entity, `parsePrefab`). **An instance is an entity naming it**
  (`prefab: asset.PrefabHandle`), with its place and its overrides.
  - **Overrides are whole components.** Each component is the instance's own if it has one, else the
    prefab's — except `tag`, being one entity's, and `prefab` itself. `resolve(prefab,
    instance)` is the one statement of the rule, which loading applies and the editor draws with;
    tested, inverted. Per-field overrides (one tint on one coin, the rest following the prefab) were
    weighed: what Unity does, at the cost of diffing against the prefab on save and field paths in
    the file. Whole components are simple to save and to explain; a changed sprite field freezes the
    sprite, which the editor's "Revert to prefab" undoes.
  - **The engine resolves at load** (`loadAsset`): each instance handed over whole, still naming its
    prefab, so the game finds every coin by `entity.prefab`/`findInstances` without naming one. Nothing
    is spawned: `resolve` completes authored data, and what an entity becomes is the app's
    world-building, as before. Named `resolve`, not `instantiate`, which read as the engine making live
    entities. The alternative — the app merging instances itself — had every app write the same merge.
  - **One resolution, `resolveInstances(into, from, *Prefabs, missing)`, for a scene loaded once and a
    scene redrawn every frame.** `Prefabs` is the cache: each prefab loaded, parsed and unloaded once,
    and a failure kept as its error and logged once; `forget` drops one whose file changed, so the
    next ask loads it again — what an editor writing a prefab, or a hot reload, needs. `missing` says what a prefab that cannot be had
    means — `.fail` for a load, `.keep_own` for an editor drawing a scene whatever else is wrong. It was
    written twice, the editor's copy with a cache of its own, and the two differed when a prefab failed.
  - **Nested prefabs are refused** (`error.NestedPrefab`), as is a prefab file of more or fewer than
    one entity: not built, and an explicit failure rather than half a resolution. Not
    built either: prefabs of several entities, per-field overrides, and editing a prefab in the editor.
  - Checked end to end against the real manager (`tests/assets/asset_set.zig`: two instances, one
    overriding, every file unloaded after), and by the platformer's body probe, byte-identical once its
    coins and crates became instances.
- **The format version did not change.** The envelope is the same, and a component a scene file
  holds that the set does not is ignored by `load`'s existing rule.

## Tilemaps: `renderer2d/tilemap/` and `physics/tilemap/`

- **A tilemap is two components, one per system that consumes it** (root `CLAUDE.md`, Structure):
  the renderer's `renderer2d.tilemap.Tilemap` (which map an entity draws) and physics'
  `physics.tilemap.TilemapCollider` (which map's solid cells it collides as, on what layers, with what
  friction). Each lives under its system. **A split:** it was one `engine.Tilemap` at the systems'
  level holding both systems' data — `map` and `cell_size` for drawing, `layer`, `mask` and
  `friction` for physics. What both need comes from below: the map from the `tilemap` asset, where a
  cell is from `math.Grid`, and the cell size from the map's own file (`cell_size`, which was the
  component's). The two name one map as a rule, which an editor sets together; an entity may have
  either alone — the platformer's foreground grass draws and has no collider.
- **A ground of many tiles is one entity**, whose cells live in a `tilemap` asset
  (`src/assets/format/Tilemap.zig`). One thing to select, move and delete; one place the tiles live,
  which a tile brush writes. Inline in the scene, hundreds of cells would bury every other change in a
  diff, and two scenes sharing a ground would hold two copies.
  - The entity's `Transform` places the **centre of the top-left cell**: its grid is
    `transform.grid(map.cell_size)` (`entities.Transform.grid`), cell `(x, y)` at `(x, -y) · cell_size`,
    scaled and turned with it — row 0 at the top, the file's order. The transform's scale stretches the
    grid, its tiles (each palette entry is resolved at the map's scale) and its bodies alike. Both
    halves take that grid rather than a transform, so physics still names no scene type.
- **Where a cell is, is `math.Grid`'s**: `cellToWorld`, its inverse `worldToCell`, `cellAt` (the tile
  under the player, under a brush's cursor) and `bounds` (the rectangle the whole map covers, empty
  cells included, as a unit-quad transform), through a moved, turned, scaled or flipped map. **A move,
  by the root Structure section:** the grid was the tilemap file's, while drawing, collision, a brush
  and an app all place cells — so it is the maths below them, answered once. `cellAt` and `bounds`
  were editor code first.
- **`physics.tilemap.solidRects` merges solid cells into rectangles covering each exactly once**: the
  widest run along a row, extended down while the rows below match. Not minimal (that is hard in
  general), but exact, deterministic, and one box for a flat floor however long. A body per tile put a
  seam between every pair for a sliding body to catch on; merging removes them at the source, and the
  narrow phase's internal-face culling still covers seams between separate bodies. The platformer's
  ground went from 23 boxes to 2.
  - Tested by painting the rectangles and checking every solid cell is covered once and nothing else
    is — on fixed maps and 200 random ones — rather than by restating the algorithm. Inverted: no
    vertical extension, a run one cell too long, and a rectangle centre off by half a cell each fail.
- **Only cells that collide alike merge, and only along an axis their colliders fill.** A side inset
  leaves a gap between neighbours that one wide box would close; a top or bottom inset a gap between
  rows. One-way cells never merge downward even without an inset: stacked one-way rows are separate
  ledges, each passable from below, where one tall one-way box would let a body up through the lower
  and stand it on the upper. So a plank row is one box and two plank rows two. Each rule has a test
  that fails without it — the whole-cell one-way case needed its own, since a plank's inset already
  stops it merging down and hid the missing check.
- **`physics.tilemap.bodies` describes the boxes; `addBodies` adds them.** One static box per
  rectangle, inset and one-way as its tiles are, every body carrying the app's `user` so a contact
  names the tilemap's entity, its layer, mask and friction the collider component's. `bodies` is
  separate so an editor outlines exactly what physics collides with — it used to outline whole cells.
  Its collider is in the map's own frame and unscaled; `addFromDesc` applies the grid's scale and turn
  as for any entity.
- **`renderer2d.tilemap.buildQuads`** resolves each palette entry once through an `AssetSet` and
  places a copy per cell — one lookup per tile kind rather than per cell, and an unknown sprite name
  logged once. Tiles are drawn at their atlas's scale (`pixels_per_unit`), like every other sprite, and
  behind whatever stands at their depth (`backdrop_sort_order`, the sprite pass's sort key). The quads
  are live data: the app keeps them and draws them each frame. `tileQuads` is its device-free half,
  and its test fails with the order left at the default.
- **Helpers by the rule above**: every tiled game writes these, and getting them wrong fails quietly.
  What the tilemap *means* — that the ground kills nothing and stops everything — is still the app's.
- **The split was checked** by the platformer's 120-frame body probe and its first-frame quads, both
  identical, and by the editor's brush → undo → play probe; `level.json` was migrated by a script and
  re-saved byte-identical through `Scene.save`.

## Text: `renderer2d/text/`

- **A font is an asset baked at build time** (`asset.FontLayout`, `src/tools/asset_baker/`); text is
  its glyphs drawn as **distance-field quads** through the sprite pass (`Quad.Coverage`, above), so a
  word is sharp at any size and zoom, sorted, culled and blended with the frame's sprites — no pass of
  its own.
- **`layout.zig` is pure**: a loaded font and a string in, each glyph's box out, in em from the text's
  origin — the first line's baseline at the alignment's anchor, y up — with no device and no
  allocation. An iterator (`Layout`), each line's width measured as it starts, which per-line
  alignment needs, so nothing is buffered. Kerning by the font's pairs; `\n` a line's height down,
  unkerned against the last; `left`/`center`/`right` per line; a codepoint the font lacks drawn as
  `?`, counted (`missing`) and measured as drawn, so a centred line with one stays centred; bytes
  that are not UTF-8 refused. Each rule has a test on a font made by hand, inverted.
- **`quads.zig` places glyphs in the world**: `makeQuad` a glyph's quad at a `Placement` — the
  transform's turn, scale and mirror applied to where the glyph is as well as to its quad, the em's
  `size` in world units, sampled linearly since the edge is found between texels; `draw` writes a
  string straight to a renderer, immediate and allocating nothing, returning the missing count;
  `buildQuads` makes a `Text` component's quads to keep, as a tilemap's are, logging a missing
  codepoint once rather than every frame; `measureBounds` is the rectangle a text covers, turned and
  scaled with it as a tilemap's grid `bounds` is — what an editor picks and outlines by, and whose box
  `scene.measureDrawnBounds` counts.
- **`Text` is the component**: a font, a `BoundedString(128)` — inline, as every authored string is;
  long text belongs in an asset — a `size` (the em's height in world units), a `color` and an
  `alignment`. Placed by the transform, its position the first baseline.
- **Zoomed out, text fades rather than breaking up**: drawn smaller than baked, each pixel is covered
  by its share inside the glyph (the sprite pass's distance bullet), from a page mipped five levels
  deep (`src/tools/asset_baker/CLAUDE.md`). Below a few pixels to the em it is a grey line, which is
  all a pixel can hold.
- **Golden-tested in a real baked font**: Inter, from the fixture pipeline, written "egg-9" — white
  exactly inside the hyphen's bar, the clear exactly beside and above, and the reference
  (`references/text.png`) for the curves. A glyph centred from its plane's bottom fails the probe.
- **Screen-space text is the same text on the screen layer** (`Placement.layer = .screen`, the
  renderer's section): placed in the output's pixels, so a HUD needs nothing of its own.
- **Not built**: the root `CLAUDE.md`'s Next lists it, once.

## Light: `renderer2d/light/`

- **The `Environment` component says how a scene is lit and how its light reaches the screen**: an
  ambient level (`null` is unlit), exposure, a tonemap (`none`, `reinhard`, `aces` — Narkowicz's fit)
  and bloom. One per scene, found by `scene.findEnvironment` (the first in uuid order), so an editor
  shows a scene as its game does; an app sets `Renderer2D.environment` from it.
- **Off is exact.** Every default draws as an unlit renderer did — the post pass's exposure is a multiply
  by 1 and `none` returns its input — so every golden reference stayed byte-for-byte when this landed,
  which is the regression check. A scene with no environment is unchanged.
- **Exposure and the tonemap are the post pass's**, ahead of the encode — what the blit's own
  comment said it would become, and why it was renamed. The curves are `shaders/color.glsl`'s, beside the sRGB one.
  Golden-tested by probes computed from each curve — Reinhard, ACES, exposure 2, and the defaults —
  each inverted.
- **Lights draw into a light image the scene is multiplied by** (`LightPass`): an fp16 image the
  scene's size, cleared to the ambient, each light a quad over its radius added on top —
  `(1 - d / radius) ^ falloff` times its colour and intensity — and the post pass multiplies the scene
  by it before exposure. The image exists only once a frame is lit; an unlit frame drops its lights.
  - **A light image rather than lights evaluated per sprite**: each light touches the pixels it
    reaches, once, however many sprites are under it. Normal maps kept that shape (below): the
    sprite pass writes what the light needs to know of each pixel, and the light pass reads it.
  - **The `Light` component** is a light at its entity: a colour and an intensity every kind has,
    and a `kind` union holding what one kind has of its own — `point`, its radius and falloff, the only
    kind so far. Placed by `placeAt`, a point light's radius scaled by the larger axis of the entity's
    scale. `Renderer2D.drawLight` records one for a frame, immediately, as quads are; lights are culled
    against the camera by the box they reach.
    - **A kind in the data, not in the name — a reshaping.** It was a bare `light` with `radius` and
      `falloff` beside the colour, and nothing in the scene file or the inspector said it was a point
      light; that was known only from this file. One component with a kind is Unity's `Light.type`,
      and an entity casts one light anyway (one of each component). The other shape — a component per
      kind, Godot's `PointLight2D` beside `DirectionalLight2D` — would let an entity hold two kinds, and
      put shared fields in each. A spot or an area light is a variant, and `placeAt`'s exhaustive
      switch is where it must be drawn. The level and the coin prefab were migrated by moving the two
      fields into `"kind": { "point": … }`; the editor reads the authored radii back and re-saves the
      level byte-identical.
  - Golden-tested on hand-derived probes: a light's centre and edge, beyond its radius the ambient
    alone, the clear lit too, and unlit the scene untouched — a light image not cleared to the
    ambient, no composite, the falloff ignored, a fixed radius, and lights drawn unlit each fail.
- **An unlit quad keeps its colour in a lit scene** (`Quad.unlit`, and `unlit` on `Sprite` and
  `Text`): a glow, a lamp, a sign. The sprite pass writes a second attachment into the scene, an r8
  **unlit mask** (`SceneImages.mask`), under the same alpha blend as the colour — an unlit quad writes
  1, a lit one 0 — so the mask follows coverage: an unlit quad covers what is beneath it, a lit quad in
  front uncovers it. The post pass mixes `scene × light` toward `scene` by it.
  - **A mask and not a second pass for unlit quads after the light**: drawn after, an unlit quad
    behind a translucent lit one would land on top of it, and its depth would be rejected under the
    transparent texels of anything nearer, since every texel writes depth.
  - **Two fragment shaders sharing one body** (`shaders/sprite.glsl`): `batch_lit.frag` writes the
    colour and the mask, `batch.frag` the colour alone for the screen layer, which has no mask — a
    shader writing an output with no attachment is not something to rely on. The pipeline is chosen
    by whether the target has a mask, cached per format set like the rest.
  - The flag is a bit of the texture word (the sprite pass's section has the layout).
  - **Debug lines are unlit** (`Lines`): a debug view is read, not seen at dusk.
  - Adding `unlit` to the components migrated the platformer's level and prefabs once, by parsing and
    saving them; the change is the new field and nothing else. Golden-tested in a black ambient: a lit
    quad black, an unlit one exactly its tint, a lit quad in front of it black again; ignoring the
    mask, not writing it, not blending it by coverage and not packing the bit each fail.
- **A normal-mapped sprite is lit by how squarely each pixel faces the light.** A quad may carry a
  normal map (`Quad.normal_map`), which sprite resolution takes from its atlas's normal page
  (`Assets.Atlas.normal_page`, `src/assets/CLAUDE.md`), so every sprite and tile of the atlas has its
  normals with no per-sprite data.
  - **A normal buffer, written like the mask**: the scene's third image (`SceneImages.normals`,
    `rgba8_unorm`), the lit sprite pipeline's third attachment under the colour's alpha blend — `rg`
    the pixel's normal in the world, `b` a weight, 1 for a normal-mapped quad and 0 for one lit flat,
    `a` the coverage that drives the blend. The top surface wins and a translucent edge mixes, as for
    the mask; a flat quad in front covers a normal-mapped one with weight 0. Text, solid quads, lines
    and the background are flat.
  - **The light pass shades by it**: each light fragment fetches its pixel's normal and scales its
    falloff by `mix(1, max(N·L, 0), weight)`, `L` toward the light at its `height` above the plane
    (`Light.Point.height`, world units, scaled by the entity as the radius is). **Weight 0 is the light
    as it was, exactly**: every golden reference, the lit ones included, stayed byte-for-byte when this
    landed, and a sprite with no normal map looks as it always did. The alternative — every sprite
    facing the viewer, `(0, 0, 1)` — would have shaded every lit sprite by its light's height, a
    different look for everything that did not ask for one.
  - **Into the world with the quad**: the page's normals are in its own frame, x right and y up in
    the image; a `source_rotated` sprite's are turned back anticlockwise with its texcoords, then
    mapped by the quad's two axes, unit length, so a turned or flipped sprite is lit from the right side.
    A non-uniform stretch is not applied to the normals — a stretched bump keeps its slope.
  - **A word of its own in the record**: the texture word has no bit to spare, so `GpuQuad` grew to
    80 B with `normal_index` (no map is `no_normal_map`, which a test reads from `quad_flags.glsl`).
  - Golden-tested in the dark with one light (`"a normal-mapped quad is lit by how squarely it faces
    each light, turned and flipped with it"`): facing the light and facing away, a flat quad beside it
    and one in front of it, the quad turned 180°, flipped, and rotated in its page — each value derived
    by hand from `N·L` through the buffer's eight bits. Inverted: the quad's axes ignored, the page
    rotation ignored, the weight ignored (which fails the existing lit test too) and the normal never
    written each fail a probe.
- **Bloom is a dual-filter chain** (`BloomPass`): the lit scene downsampled into up to six half-size
  fp16 levels — the first keeping only what is above the threshold, read through the same lit formula
  the post pass uses (`color.glsl`'s `lit`, one statement for both) — then each level, enlarged and
  blurred, added into the one above it; the post pass adds the top level at the bloom's intensity,
  before exposure and the tonemap. The chain is made the first time a frame blooms and remade with the
  scene's size. A chain rather than one wide blur: each halving doubles a tap's reach for the same cost.
  Golden-tested by its order — a neighbour lifted well above the clear, the far corner less and close
  to it, nothing without bloom — since its exact shape is the filter's; no add, no threshold, a wrong
  intensity and bloom when off each fail.

## Live entities: `SlotMap`

- **An app's live entities go in a `SlotMap(.entity, Live)` if it likes** — `utils`' generational
  container, re-exported. Optional, opted into by using it, like `Renderer2D`, and never in
  `src/runtime/`: the runtime runs the loop and knows no entity type.
- **One container, where there were three — a merge.** The engine had an `EntityStore` for live
  entities (in an `entities/` directory that is the authored store's now); the physics world kept its bodies in one behind a `BodyHandle` with conversions
  both ways, and the Vulkan backend's staged writes had a third, written out by hand. A tag on the
  handle type (`SlotHandle(.entity)`, `.body`, `.gpu_write`) gives each its own handle type with one
  implementation. Its free slots are threaded through themselves, so removing never allocates —
  `EntityStore.destroy` had an out-of-memory path that leaked the slot. The body probe was
  byte-identical across the merge, handle indices and generations included.
- **Generational handles**: a lookup is an array index plus a generation check, with no hashing, and
  a handle to a destroyed entity misses instead of reaching whichever entity reused its slot.
  `SlotHandle` is generic over the tag alone, never the value type, so a live type can hold
  `?SlotHandle(.entity)` fields without defining itself in terms of itself. `validate` says whether a
  handle is stale (its value was removed) or was never issued; `take` removes a value and hands it
  back.
- **It knows nothing about uuids or scene files.** It used to carry a uuid per slot and a uuid index,
  for the one-type design's save; with authored data in its own `Scene`, an app that builds its world
  from one keeps its own uuid → handle map for exactly as long as it needs it — usually the length of
  the load.
- `create(undefined)` is legitimate, and is how the live-world recipe reserves a slot before filling
  it. `clear` keeps capacity and stales every handle, which is what unloading a level wants.
