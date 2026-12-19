# src/metal/

Module name `metal_api` — `core`'s GPU interface on Metal, the backend every program built for macOS
runs on. Made for a macOS target alone (`build/internal/modules.zig`). The interface's
own rules are `src/core/CLAUDE.md`'s; this file holds what is Metal's.

- **Layout**: `backend.zig` (the backend and its `Gpu.Context`), `device/` (the device and what it
  can do, and `Queue`, a command queue and its timeline), `resources/` (the resource
  manager, the global tables, pipelines and the format conversions), `transfer/` (uploads),
  `recording/` (frames and their recorders), `tests/` (the device tests, on the shared device of
  `tests/harness.zig`, `metal.testing` to code outside the module). What every backend keeps alike —
  the destruction queue, the tables' allocator, the constants' rules, what a write, a texture upload,
  a pass and a target may ask, which frame a slot's readings are — is `gpu_parts`'.
- **The interface's rules, kept as `src/core/CLAUDE.md` states them**: every refusal by name at the
  point the interface says, destroyed resources waiting for their submissions on two timelines, a full
  table waiting for what was destroyed, a texture written once, a dynamic buffer one allocation per
  slot. The device tests go through the interface, and reach the backend's internals only for what it
  cannot show — a pipeline's group size, which slots of a target were drawn.
- **Two queues, each a timeline** (`device/Queue.zig`): a command queue and a shared event its
  submissions signal the next value of — the graphics queue's frames, the transfer queue's upload
  batches — so a ticket is a value and "finished" a comparison.
- **A frame's command buffers are committed in the order they were vended, never enqueued when
  vended**: a command buffer enqueued and never committed — a canceled frame's — stalls every command
  buffer after it on the queue, for good. Commit order is the queue's order.
- **A surface's drawables are handed over by a display link** before the frame (`handDrawable`,
  Cocoa's `CAMetalDisplayLink`, the one window system Metal presents through): a frame handed none
  draws nothing there and never asks the layer, and one handed and not drawn is released after the
  frame (`dropHandedDrawables`). Not asked of the layer at a frame's first pass (`nextDrawable`), which
  returns at once while the window is off screen and leaves the frame unpaced.
- **A surface's drawables are always readable** (`framebufferOnly = false`, `ResourceManager.createSurface`),
  so a frame can be copied out (`copySurfaceToBuffer`). **Not set only while a capture is asked**: a
  capture is asked by a step, and the drawable the frame after it draws into was handed over before
  that step ran, so a toggled layer would put the capture a frame or more late — after drawables made
  before the change are used up — and need a path that waits for one. The cost is that Metal may not
  keep the drawables in its display-only form; not measured, and nothing renders differently. Metal
  copies a display-only drawable without a word unless its validation layer is on (`MTL_DEBUG_LAYER=1`),
  so the copy asserts it is not one.
- **Uploads stage through a shared buffer per write**, copied by one blit batch on the transfer queue
  (`transfer/TransferContext.zig`) and freed when its value passes, under the interface's staging
  budget and its refusals (`error.StagingMemoryBudgetExceeded`). Static buffers and textures are
  private; dynamic and readback buffers shared, written and read in place.
- **One residency set holds every live buffer and texture**, attached to the graphics queue and
  committed before a frame's command buffers are: a shader reaches resources through addresses and
  table elements, which Metal cannot see. A target a pass samples is named to the encoder as well
  (`useResource`, from `RenderPass.Desc.sampled_targets`), so Metal orders the pass after the one that
  drew it.
- **The global tables are two shared argument buffers of resource ids** (`resources/GlobalTables.zig`),
  bound at buffers 0 and 1 of each stage whose function reads them; a sampler is made to support
  argument buffers, or it has no id.
- **Each stage's constants are found by reflection** (`resources/Pipeline.zig`): the converter puts
  them after the tables a function reads, buffer 0 in one that reads none and 2 in one that reads both,
  and it has no option to fix the index. A push is kept per pass and sent again to each pipeline bound
  after it under the same layout, since the interface's constants outlive a bind.
- **Front faces are wound as the interface says**: the converter flips y at the end of every vertex
  shader into Metal's clip space, y up, which puts each triangle on the target where the interface's
  clip space, y down, puts it, and Metal judges a triangle's winding where it lands, in the target's
  pixels, as the interface does. Reversed, a single-sided mesh shows its back (`tests/rendering/renderer3d.zig`'s culling probe).
- **Autoreleased objects are kept by a retain inside a pool of their own**: a command buffer, an
  encoder, a drawable, a pass's descriptor come back autoreleased, and a program's thread has no pool,
  so each function that asks for one pushes a pool, retains what must outlive it and releases that
  itself.
- **The bindings are darwin-zig's** (a pinned URL package): Apple's frameworks as Zig, generated at
  build time from the SDK installed where it builds, through Xcode's libclang — Foundation, Metal and
  QuartzCore — so every call is checked against the SDK's own declarations and nothing of Apple's is
  committed. Not hand-written `extern`s and `objc_msgSend` casts, which would be a second, unchecked
  copy of the SDK. A fix the bindings need goes to darwin-zig (or apple-api-registry, which it
  generates from) as a commit of its own, and the pin moves after.
- **macOS 15 and a Metal 3 device with tier-2 argument buffers** (`device/Device.zig`), refused by name
  at start otherwise: macOS 15 for residency sets — one holding every live resource, made resident
  for each command buffer — Metal 3 for resource ids and GPU addresses written straight into argument
  buffers, and tier 2 for the global tables' arrays of textures and samplers. Every Apple-silicon Mac
  has the device; an Intel Mac's GPU does not, and no program for macOS runs on it.
- **`Gpu.Limits` is mostly Metal's feature tables**, the same for every Metal 3 device, since Metal
  reports few limits; what the device does report — its sampler count, its largest buffer — is read
  from it.
- **Compute pipelines are a map of their own under the pipelines' handles** (`resources/ComputePipeline.zig`),
  dispatched in groups of the size the shader's SPIR-V declares (`gpu_parts.spirv.findLocalSize`): the
  converter carries no `local_size` into MSL, and Metal's dispatch takes it. A compute pass is an encoder
  of its own on the recorder beside the render pass, made from a pass descriptor so it can be timed, and
  **names what the pass declares with `useResource`** — reads, writes — so Metal orders it against the
  passes around it, as a render pass's sampled targets are named. **Leaving one out fails no test
  here**: one command buffer's compute passes ran in order on an M4 Pro whether or not they were named,
  so the rule is kept for what Metal promises, not for what this GPU happens to do.
- **A mesh pipeline is a `MeshRenderPipelineDescriptor`** (`resources/Pipeline.zig`), the same
  attachments as a vertex pipeline's, its mesh function's bindings read by reflection as a vertex
  function's are, and the constants and the global tables set on the mesh stage. **Its threadgroup size
  is read from its SPIR-V** (`gpu_parts.spirv.findLocalSize`), as a compute pipeline's is, since the
  converter carries none into MSL and `drawMeshThreadgroups` takes it — the reason a mesh shader is
  compiled to SPIR-V 1.5 (`build/CLAUDE.md`). No object function: each draw's object threadgroups are
  of one thread, which Metal ignores.
- **A pass is timed through a counter sample buffer** (`resources/resource_manager.zig`'s `PassTimes`): one
  per frame slot of the device's timestamp counter set, two samples a slot — the pass's first stage
  starting and its last ending, sampled at stage boundaries, the one place every Apple GPU samples
  (`Device.timestamps`, `null` on a device that cannot). Which slots a frame named is kept per frame
  slot and committed with the frame (`commitFrameUsages`, `gpu_parts.FrameReadings`), so a canceled
  frame's samples, never written, are never read. **A finished frame's times are kept when its slot is
  recorded again** (`PassTimes.beginNaming`): a program running frames ahead of the GPU reuses each slot
  the moment its frame finishes, so read after its next submit the frame would always be gone, and a
  GPU-bound program would read nothing. The samples are the GPU's ticks; they are made nanoseconds by the ratio of
  the two clocks between the device's start and the read (`Device.ticksToNanoseconds`, from
  `sampleTimestamps`).
- **Counters are a shared buffer per frame slot** (`resources/resource_manager.zig`'s `Counters`),
  resident, zeroed by the CPU the first time a frame asks for them — safe, since a frame begins on a
  slot only once the frame before it there has finished — and committed with the frame as pass times
  are: a canceled frame's are never read, and **a finished frame's values are kept when its slot is
  asked for again** (`Counters.beginCounting`), for the reason a pass's times are.
- **The backend logs under `metal`**, at `warn` unless a program's root says otherwise
  (`default_log_scope_level`).
