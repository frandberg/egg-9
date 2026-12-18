# src/vulkan/

The concrete Vulkan backend implementation of `core`'s GPU interfaces. The root
`CLAUDE.md` holds the build commands, the layering diagram and the project-wide design
principles; `src/core/CLAUDE.md` holds the contract this implements, and `src/glfw/CLAUDE.md`
the window-system side.

## Layout

The root holds the backend and nothing else (root `CLAUDE.md`, Structure): `root.zig` and
`backend.zig` (`Backend`, the `Gpu.Context` implementation). Its parts:

- **`device/`** — bringing a device up: `Loader` (opening the Vulkan library, through
  `utils.DynamicLibrary`), `device` (instance, device, VMA; files import it as `device` and the
  engine's interface module as `core`), `Queue` (queue families — chosen by
  `TransferQueuePreference` — queues, timelines and tickets), and `Wsi` (what a window system hands
  the device to present).
- **`recording/`** — the frame side: `RenderContext`, `FrameContext`, `RenderPass`, and the
  `PerFrameCommandPool` only they use.
- **`transfer/`** — the upload side, apart from frames: `TransferContext`.
- **`resources/`** — what the resource manager creates and tracks — its queue of what was destroyed
  and waits for its submissions is `gpu_parts.DestructionQueue`, shared with every backend, as are what
  a write, a texture upload, a pass and a target may ask (`gpu_parts`) — the global
  tables, and `format`,
  the core ↔ Vulkan conversions: each Vulkan format question, such as an image's aspects, is
  answered once there. A texel's size is not a Vulkan question, and is `core`'s
  (`Format.Color.texelSize`), which readback sizes its rows by too.
- **`tests/`** — the device tests and their harness.

`Backend(gpu_config)` implements `core.Gpu.Context` and owns real GPU resources; `resources/` owns
lifetime and tracking for buffers, images, pipelines, swapchains and the rest. `device/Loader.zig`
opens the Khronos loader and resolves `vkGetInstanceProcAddr` at *run time*; the runtime
constructs it (`gpu_backend.Bootstrap.init`, `src/runtime/platform/gpu_backend.zig`). It is always
the loader, never an ICD opened directly: layers and `VK_KHR_portability_enumeration` are *loader*
features, which a bare MoltenVK would refuse at instance creation. The `vki`/`vkd` dispatch tables are heap-allocated on purpose (`device/device.zig`,
`Core.vki`): the proxies hold a pointer to their table and the core is copied by value, so an inline
table leaves them pointing at a dead stack slot, which Debug survives and Release does not.

**This backend names no window system.** What presenting needs from one arrives as `Wsi` (the
instance extensions and a presentation-support query) and surfaces arrive made (`adoptSurface`); the
`vulkan_glfw_integration` module builds both from GLFW (`src/vulkan_glfw/CLAUDE.md`). Modules named
`*_integration` bridge two concrete backends across what would otherwise be a subsystem boundary.

## Decisions

- **Compute is not recorded yet** (`Gpu.Pipeline.ComputeDesc`, `rendering.ComputePass`):
  `Limits.compute` is `false`, a pipeline and a pass are refused with `error.ComputeUnsupported`, a
  dispatch with `error.ComputePassInactive`, and what comes with compute — an indirect draw and a buffer
  cleared — with `error.ComputeUnsupported`. A render pass's `read_buffers` need no barrier while nothing
  here writes a buffer but the transfer queue, whose writes are ordered already; each must still be a
  buffer. So the 3D renderer draws a clustered mesh by its levels here. Metal explores it first; here it is compute pipelines, a
  pass's declared reads and writes made barriers, and `vkCmdDispatch`.
- **Pass times are not recorded yet** (`Gpu.PassTimes`): `Limits.pass_times` is `false`, a set is
  refused with `error.PassTimesUnsupported`, and a pass naming a slot with `error.PassTimesNotFound`.
  Metal timed passes first, by the rule that a new part of the GPU interface is explored on Metal
  before Vulkan; here it is timestamp queries at a pass's start and end, read a frame late, made
  nanoseconds by `timestampPeriod`.
- **Mesh shaders are not run yet** (`Gpu.Pipeline.Primitives.mesh`): `Limits.mesh_shaders` is
  `false`, and a mesh pipeline, a layout of constants a mesh shader reads and a mesh draw are each
  refused with `error.MeshShadersUnsupported`. Here it is `VK_EXT_mesh_shader`, where a device has it —
  MoltenVK has not — and `vkCmdDrawMeshTasksIndirectEXT`.
- **Counters are not kept yet** (`Gpu.Counters`): `Limits.counters` is `false`, a set is refused with
  `error.CountersUnsupported`, and asking a frame for one with `error.CountersNotFound`. Here it is a
  host-visible buffer per frame slot, zeroed when its frame first asks and read once its timeline
  value passes, as Metal's are.

- **Frame pacing is `GpuConfig.max_frames_in_flight`, comptime, default 3.** The program declares
  it in its platform (`application.Desc.platform`, under `gpu`) — what every backend means alike, as
  the table sizes are; only Vulkan's own tuning sits under `gpu.backend.vulkan` —
  `Backend(gpu_config)` binds `const frames = gpu_config.max_frames_in_flight`, and every per-frame type
  takes it as `comptime frames: u32` and sizes its arrays `[frames]` exactly. There is no ceiling and
  no runtime slot count, and `core.Handles` carries no pacing policy: a resource that needs the depth
  is parameterized on it.
  - **It is a plain field, not a `comptime` field.** The value is comptime-*known* because
    `Backend` takes its `GpuConfig` at comptime — that is what lets it be an array length.
    Writing `comptime max_frames_in_flight: u32 = 3` would pin it to the default and no app could
    choose 1, 2 or 4, which is the whole point of the field. Do not "tidy" the keyword in.
  - Parameterized on `comptime frames: u32`, not on `GpuConfig`: one number is all any of them
    needs, and it matches `Queue.Queues(comptime roles: Queue.Roles)` taking only the roles
    `deriveQueueRoles` reads off the config — the same roles device selection requires. Seven types carry
    it —
    `Buffer.Slots`, `PerFrameCommandPool`, `OffscreenTarget`, `Swapchain`,
    `ResourceManager`, `RenderContext` and `RenderPass`. The last three are generic only because they
    *hold* the others — `RenderPass` purely for its `*const ResourceManager` field. `FrameContext`
    is not generic: it has no per-frame arrays.
  - **A `frame_index` parameter is a *slot*, already reduced to `0..frames`.** `RenderContext` is the
    only thing that holds the frame counter (`frames_submitted`) and it reduces once;
    `Buffer.Slots.forFrame` and `OffscreenTarget.imageForFrame` both assert the range rather than
    either applying a second `% frames`, so a caller handing one a raw counter fails loudly instead of
    aliasing a slot.
  - **An out-of-range depth is a `@compileError`** in `Backend(cfg)`, range 1..8. The arrays are
    exact, so a typo'd `30` would create 30 `VkCommandPool`s, 30 images per offscreen target and 30
    whole allocations per dynamic buffer. Depths above 4 are also already pathological for input
    latency.
  - `max_swapchain_images` is a **separate ceiling, on purpose** — the driver chooses the image
    count, so `attachments` and `render_finished` semaphores are per swapchain *image* with a live
    `image_count` behind them, while `image_available` and submission tickets are per frame slot.
    That asymmetry is why `Swapchain` keeps one of each.
- **Swapchains present in FIFO, in step with the display** (`resources/swapchain.zig`). A program
  draws a frame whenever it can, between its steps as well as on them, and FIFO's acquire is what
  holds it to the display's rate. Not mailbox: it never blocks, so the frames it replaces are drawn
  for nothing and a loop with nothing else pacing it spins. `present` says whether it showed
  anything, so a loop whose windows are all minimized waits for its next step instead.
- **A resolve writes in the color output stage, a depth resolve too** (`Image.Usage.depth_resolve`):
  a pass's resolve into a depth target leaves it in a depth layout, written by
  `COLOR_ATTACHMENT_OUTPUT` with `COLOR_ATTACHMENT_WRITE`, so the barrier out of it has to wait on
  those, which a barrier out of `depth_attachment` does not. A resolve also takes its view only when it
  resolves: MoltenVK resolves into any view it is handed, whatever the mode says.
- **A canceled frame takes back its transitions.** An image's `last_usage` is what the frame being
  recorded leaves it in; `submitted_usage` is what the last submitted frame does. `Backend.submit`
  commits one to the other for every offscreen and swapchain image (`ResourceManager.commitFrameUsages`),
  and `Backend.cancelFrame` — what a failed submit and `harness.abandonFrame` call — restores it, since
  nothing recorded in a dropped frame runs. Without it the next frame on that slot skips the barrier
  out of a layout the device never reached. `RenderPass.begin` checks everything it can refuse before
  recording a transition, so a refused pass leaves its targets alone too. Textures are not in it: they
  are transitioned on the transfer queue, never in a frame. `tests/frames.zig` covers both.
- **The app never learns how many frames are in flight at run time**: a per-frame resource is **one
  object whose N-fold multiplication is backend-internal** (`RenderContext`'s one
  `PerFrameCommandPool` → N `VkCommandPool`s; one `createDynamicBuffer` handle → N `VkBuffer`s; one
  sampled offscreen target → a run of N global table elements). The program declares the depth in its
  platform, and the app never indexes a slot; the backend picks.
  - A live `setMaxFramesInFlight` is **impossible by construction**, and that is the trade the
    comptime field makes: the depth is part of every per-frame type, so changing it means different
    types. Not a runtime depth under a ceiling, which would bring back arrays sized to the ceiling
    and runtime slot counts for what is a build-time decision.
- **`RenderContext` owns the one command pool, and there is no handle for one.** A command pool has
  nothing to configure (one queue family, one set of flags), so there is nothing for a caller to own;
  what it does have is a frame slot, which only `RenderContext` knows. Not one pool per render
  system: each would cost a `vkResetCommandPool` per frame and still not make concurrent recording
  safe, because pools are externally synchronized — the granularity that matters is one pool per
  (recording thread × frame slot). One pool vends as many buffers as a frame asks for, so sharing it
  costs no capacity and keeps one free list.
- **`Buffer.Slots` is a union, not an array plus a count.** `static: Buffer` versus
  `dynamic: [frames]Buffer`, so "a static buffer keeps a single allocation" is a property of the
  type rather than a slot-count check, and `forFrame`'s `error.DynamicBufferNeedsFrameScopedWrite`
  falls out of the tag instead of being a guard.
- **Dynamic buffers are the one per-frame resource whose per-slot payload is not handle-sized**,
  which is why the depth has an upper bound at all. `Buffer.Slots.dynamic` gives one
  `createDynamicBuffer` handle `max_frames_in_flight` whole `VkBuffer`s, because "dynamic" means the
  CPU rewrites it every frame through a persistent mapping — a single allocation has frame N
  overwriting bytes frames N-1 and N-2 are still reading, with no copy to order against. So their
  GPU memory multiplies by the depth (the sprite pass's quad buffer: 64 KB → 192 KB at the
  default 3). Sizing one for a worst-case batch pays that price once per frame slot.
  `Buffer.Slots.static` keeps a single allocation — nothing rewrites it per frame.
  - Writing one needs the frame's slot, so `beginBufferWrite`/`endBufferWrite`/`cancelBufferWrite`
    exist on **`CommandBuffer`**, for exactly the reason `offscreenTextureIndex` does. The `Context`
    forms remain because `uploadBufferSlice` is built on them for static buffers, but they reject a
    per-frame buffer with `error.DynamicBufferNeedsFrameScopedWrite` rather than silently writing
    slot 0.
  - **A shader reaches a dynamic buffer through its address instead.** Every `.storage` buffer is
    created with `shader_device_address_bit` and its address is read once, at creation, into
    `Buffer.device_address` — one per slot for a dynamic buffer, since each slot is its own
    `VkBuffer`. `CommandBuffer.gpuAddress` returns the recording slot's, so the caller pushes it as a
    constant and no descriptor is involved. Three things have to agree for this to be legal, and
    missing any one is a validation error rather than a compile error: the device feature
    (`Features.buffer_device_address`), VMA's `AllocatorCreateFlags.buffer_device_address` (so the
    memory is allocated with `VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT`), and the buffer usage bit.
    `tests/buffer_address.zig` covers the per-slot address.
- **Device selection requires descriptor indexing and buffer device addresses**; a device without
  them is not selected (`device/device.zig`, `Features`). Not optional with a fallback: there is no
  non-bindless drawing path and no vertex-buffer path for `Renderer2D`'s quads, and a fallback would
  never run on a machine that offers these, so it would rot. Both are required headless too: the
  global tables are made with the device whether or not anything draws, and addresses are a property
  of buffers, not of drawing.
- **Uploads are not tied to frames.** Staged copies go to a *transfer queue* on their own
  timeline, submitted by `TransferContext.submit` whenever a batch is ready — never as part of a
  frame. `Backend.submit` is therefore just render work plus presentation sync. This is the
  documented pattern for streaming engines, not an invention; see Khronos's "Non-Blocking Data
  Uploads" and "Synchronization and Streaming" tutorial chapters.
  - **Residency is per-resource, not per-frame.** `AssetManager` records the upload ticket on each
    entry, and `Assets.texture()` returns `null` until the transfer queue has passed it. *Resident*
    means "the GPU finished the copy", not "`loadTexture` returned". Callers substitute a
    placeholder of their own — see `src/core/CLAUDE.md`, there is no engine-provided one;
    `Assets.wait` blocks, and is for load-time paths only.
  - The frame submission still carries a timeline wait on the transfer queue's **already
    completed** value. That is for *memory visibility* — a semaphore signal alone does not make
    another queue's writes visible — and it costs nothing, because the residency gate guarantees a
    frame only touches resources whose transfers already finished. Do not mistake it for a
    scheduling dependency and do not remove it.
  - `Queue` is deliberately thin: `submit(allocator, SubmitDesc) !SubmissionTicket`. Not a shared
    submission builder with a tracker state machine: render frames and upload batches use their
    queues differently enough that an accumulator obscures what each does. Each system composes its
    own `SubmitDesc` and stores a plain `?SubmissionTicket`, so a failed submit simply leaves every
    slot untouched.
  - `EGG9_TRANSFER_QUEUE=dedicated|graphics` (default `dedicated`) picks the family. A
    transfer-only family is separate DMA hardware; the graphics family always *supports* transfer,
    so capability is never the question. Forcing `graphics` on hardware that has a dedicated family
    is the only way to exercise the shared path there — and conversely, a machine with no dedicated
    family (MoltenVK, most integrated GPUs) never exercises concurrent sharing at all. Under
    `dedicated` a family that neither renders nor computes ranks first, a compute family next and the
    graphics family last (`Queue.scoreFamily`); under `graphics` the graphics family ranks first, so
    neither depends on the order the driver lists families in.
    **The runtime reads it; the backend is handed it** (`Backend.init`'s `transfer_preference`,
    parsed by `readTransferQueuePreference`): the application contract makes what is decided from
    the environment the runtime's, and the backend never sees the environment. The device-test
    harness reads it the same way.
  - **A texture is written once** (`src/core/CLAUDE.md`): `ResourceManager.beginTextureWrite` refuses
    an image whose `last_usage` has left `undefined`, or one with a write open. A second copy would
    have to transition from `shader_read`, whose stages a transfer-only family does not have, and could
    not be ordered against the frames sampling it.
  - **A texture's mip levels go up in one copy, with a region per level**, after one transition of
    the whole image (`Image.mip_levels`; every barrier covers all its levels, so one `last_usage`
    describes them). The levels are made on the CPU by the loader. Not `vkCmdBlitImage` on the
    transfer queue, which a transfer-only family cannot run: it would work only where the transfer
    queue is the graphics one.
  - **Staging offsets are aligned as a copy region requires**: a buffer-to-image copy's
    `bufferOffset` must be a multiple of the texel size, and of 4 on a queue without graphics or
    compute. Staging is shared with buffer writes of any size, so without the alignment a texture
    written after a 3-byte buffer write lands on an offset no region may name.
    `tests/textures.zig` covers it, and the validation layer catches a misplaced region too.
  - Resources written on transfer and read on graphics use **concurrent sharing** when the families
    differ (`device.Handles.sharingWithTransfer`), not ownership transfers. An acquire barrier would
    have to be recorded into a *graphics* command buffer, coupling uploads back into the frame they
    are separated from. The cost is possibly losing image compression; `Swapchain` makes the same
    trade for graphics/present.
- **Memory goes through VMA** (`zigsel/vma`, which compiles VulkanMemoryAllocator and links
  libc++ inside its own static library). The allocator is created in `device.Core.init` after the
  device, destroyed before it, and carried on `device.Handles`, so `createBuffer`/`createImage`
  allocate and bind in one call, and VMA — not a hand-rolled memory-type search — picks the type.
  `resources/memory_usage.zig` holds the only remaining decision: `.device_local` → `usage = .auto`,
  `.host_visible` → `.auto` plus `mapped` and `host_access_sequential_write`. That last flag permits
  write-combined memory, so **host-visible mappings are write-only — never read back through one**.
  - **Readback is a third kind, `.host_readback`, not a relaxed `.host_visible`.** It asks for
    `host_access_random`, which gets memory the CPU can read at normal speed — cached where the device
    has it, so `readbackBytes` calls `vmaInvalidateAllocation` before handing out the mapping (a no-op
    on coherent memory, required on non-coherent). Relaxing `.host_visible` instead would cost
    every staging page and dynamic quad buffer their write-combined memory for the sake of one
    screenshot path. `Buffer.host_readable` is what lets `readbackBytes` refuse any other mapping.
  - **The copy is a `CommandBuffer` call because only the recorder knows the frame slot.** An
    offscreen target is one image per slot; a copy issued through `Context` after the fact would read
    whichever image it guessed, which at depth 1 is always right and at depth 3 is usually an earlier
    frame. `tests/readback.zig` clears each frame to its own color and reads every one back.
  - **`readbackBytes` waits for device idle**: there is no per-copy ticket to wait on, and a readback is a screenshot or a test, not a per-frame operation.
    The copy also ends with a transfer → host barrier, because a fence or idle wait does not on its own
    make device writes visible to the host.
- **Destroying a resource queues it; it is freed once no submission can name it**
  (`gpu_parts.DestructionQueue`, `src/gpu_parts/destruction_queue.zig`). Every `destroy*` that frees what a command may name — buffer,
  texture, sampler, offscreen target, pipeline — takes the handle out of its map at once
  and queues the resource with what it waits for: the newest submission on the graphics queue's
  timeline and on the transfer queue's. The backend destroys what has passed when a frame begins, after
  each destroy and in `waitIdle`, oldest first.
  - **A destroy while a frame records waits for that frame**, which may have named the resource and
    has no timeline value yet: its entries wait for no value until the frame is submitted, then for its
    value — or, canceled, for what was submitted before it, since nothing it recorded runs. Not the
    graphics queue's next value guessed at the destroy: where uploads share the graphics family their
    batches take values from the same timeline, so the frame's value is known only when it is
    submitted.
  - **Keyed on timeline values, not on frame slots**: an upload's copy into a texture is on the
    transfer queue, which no frame slot sees, and a frame slot recycles only when the slot comes round.
    A destroy that finds an unsubmitted upload batch submits it first (`backend.zig`), so the copy has a
    value to wait for; a buffer or texture with an open write is refused with a logged error.
  - **The queue never allocates when a destroy runs.** Each creation reserves room for every
    resource alive and itself (`DestructionQueue.reserve`), so a destroy — `void`, often on an
    `errdefer` path — has no out-of-memory case that would force it to leak the resource or free it
    under a frame.
  - **A full table waits for what holds its elements.** A texture's or sampler's element, and a
    sampled target's run, are handed back when the resource is freed, so a `createTexture`,
    `createSampler` or `createOffscreenTarget` that finds the table full waits for the destroyed
    resources holding room whose frames were submitted, and tries once more. Never for the frame being recorded, which only its own
    submission moves on: that is the error. `tests/bindless.zig` covers the recording frame, a
    canceled one and the full table.
  - **The surface's destruction still waits for the device** (`ResourceManager.destroySurface`): a
    swapchain's images are released by presentation, which no timeline value covers.
  - **`destroyTexture` is where the timing matters most, and nothing else catches it.** Validation
    cannot see a texture sampled after it was freed: `PARTIALLY_BOUND` and `UPDATE_AFTER_BIND` exist to
    stop the validator checking stale table elements. On MoltenVK the validation layer does not report
    an offscreen target destroyed straight after the frame that drew into it either, so the device
    tests check the queue's timing through table elements, whose reuse they can see, and the queue's
    own unit tests check its rules.
- **Loader resolution is platform-shaped, and the shape is not obvious.** macOS is the only
  platform that resolves the library from `$VULKAN_SDK`, because it is the only one with no system
  Vulkan — and there only the device tests open it, a program for macOS being built on Metal. On Windows `vulkan-1.dll` lives in System32 courtesy of the driver's
  Vulkan Runtime, and on Linux `libvulkan.so.1` comes from the distro's vulkan-loader — both are
  opened by bare name and `VULKAN_SDK` is deliberately ignored. The SDK ships no loader on Windows
  (only the `vulkan-1.lib` import library), so there is nothing to point at. Opening by bare name is
  also what lets the OS search order work: `LD_LIBRARY_PATH` (which the SDK's `setup-env.sh` sets),
  or a DLL beside the executable. Layers are unaffected: the loader finds those via the registry or
  `*_layer.d`. This matches `installPortableAppWindowsLinux`, which bundles no Vulkan library at
  all. `utils.DynamicLibrary` exists because `std.DynLib` has no Windows support; it delegates to std
  everywhere else.
- **The backend logs warnings and errors by default** (`default_log_scope_level`, which the runtime's
  root appends to the program's `std_options`). Below them is a running commentary — the loader's
  layer callstack a line at a time, every device and swapchain made and destroyed — 26 lines in a
  three-second platformer run, a program's own log lost among them. A program shows them with a
  `log_scope_levels` entry for `vulkan` (the root `CLAUDE.md`'s logging bullet).
  - **Every line is under `vulkan`**, the driver's through the debug messenger included.
  - **The messenger asks the driver for what the log would show** (`findLeastLogged`, from
    `std.log.logEnabled`; `findMessageSeverities`, errors always), so what the level filters out is
    never sent. A test root keeps Zig's defaults, so the harness's messenger still reports every
    validation error.
- **The backend is tested against a real device, headless — `zig build test-gpu`.** The root
  `CLAUDE.md`'s `### Testing` holds the tiers; these are the facts that make this module's half work:
  - **Headless is a config, not a mode.** `presentation = false` with `wsi = null` gives a
    real instance, device, VMA allocator and frame loop: the loader knows nothing of WSI,
    `device.Core.init` adds no surface extensions or present queue, and `submit` collects swapchain
    sync only when presenting. Only a `.surface` attachment ever acquires a swapchain image.
  - **Vulkan itself is never linked.** Entry points come from `dlopen` + `vkGetInstanceProcAddr`, VMA
    uses dynamic functions, so a test binary needs only `VULKAN_SDK` on macOS to find the loader, and
    nothing on Windows or Linux.
  - **One harness, `tests/harness.zig`, and one device per config, process-wide**
    (`harness.device(cfg)`). The golden test uses the same one as `vulkan.testing`, which `root.zig`
    exports only when `builtin.is_test` — anything else naming it is a compile error, so it cannot
    reach an app; two copies of device setup would drift. Never torn down, and allocated from
    `page_allocator` so `std.testing.allocator`'s per-test leak check does not see it. Generic
    over the config because `max_frames_in_flight` changes the `Backend` type, and the frame-slot
    tests need several depths. Tests share it, so each destroys what it creates, and every frame loop
    `errdefer`s `harness.abandonFrame` — without it one failure mid-frame turns every later test on
    that device into `error.FrameAlreadyActive`.
  - **The frame counter is shared too.** A test cannot assume its first frame is slot 0; the readback,
    address and bindless tests are written to hold whatever slot they start on.
- **The global tables (`resources/GlobalTables.zig`) are two descriptor sets for the device's life**:
  a texture array and a sampler array, each at binding 0 of its own set, partially bound,
  update-after-bind and update-unused-while-pending — the textures set 0 and the samplers set 1 of
  every pipeline layout (`ResourceManager.createPipelineLayout` gives every layout both;
  `RenderPass.bindPipeline` binds them). Sized by `GpuConfig.max_textures`/`max_samplers`, checked against the update-after-bind
  limits at `Backend.init`.
  - **One table for the device, not one per render system.** A set per system — its own layout,
    pool, sampler and slot map — gives the same texture a different number in each. Here a texture
    gets one index at creation and keeps it until destruction, and anything may sample it by that
    number. Nothing above the backend sees a layout, a pool or a set: the interface is "a texture has
    an index" (`Gpu.Context.textureIndex`), which maps onto Vulkan descriptor indexing, Metal argument
    buffers and D3D12 descriptor heaps alike.
  - **Allocation is reserve, write, commit.** `createTexture`/`createSampler`/`createOffscreenTarget`
    buy the map slot and the table element first, write the descriptor, then record, so nothing after
    the descriptor write can fail and leave an element written with no owner or two targets aliased.
  - **Single indices and runs share one allocator** (`gpu_parts.TableIndices`): first-fit over a sorted,
    coalesced free list before the high-water mark moves. A sampled offscreen target takes a run of
    `frames` elements at creation and gives it back at destruction, so a window dragged through many
    sizes keeps reusing the same run instead of walking off the end of the table.
    `tests/bindless.zig` runs 20 resizes at depths 1/3/4 in a table with room for two runs, covering
    both the reclamation and the slot added to the run's base.
  - **An element is given back only when its resource is freed** (the destruction queue, above), so
    no frame in flight can still sample it when it is handed out again; its descriptor is left naming the destroyed view,
    harmless because the binding is partially bound and nothing samples an element it was not given.
    **Validation cannot see a stale element**: a shader indexing an element it was not given — a
    destroyed texture's, say — is undefined behavior that no validation error reports.
