# src/mixer/

Module name `mixer` — `core.Audio`'s one implementation, in portable Zig, on `core`, `math`,
`utils` and `config`. Only the output that calls `Mixer.render` is per platform; this file holds what is the
mixer's. The interface's rules are `src/core/CLAUDE.md`'s.

- **Layout**: `Mixer.zig` (the principal type: `core.Audio` on the app's thread, `render` for the
  output, `pump`), `Graph.zig` (the audio thread's side: voices, buses, `render`), `command.zig` (what
  passes between the threads), `ring.zig` (the queue they pass through), `SoundData.zig` (a sound's
  frames as both threads hold them), `resample.zig` (a sound read between its frames), `spatial.zig`
  (a voice's gain in each speaker).
- **Ours, not the platform's mixer** (`AVAudioEngine`'s): one mixer on every platform, so a game sounds
  the same on each, and its tests run the real mixer with no device. The output is a render callback
  and nothing more.
- **One rate, 48 kHz, stereo f32 interleaved** (`Graph.rate`), whatever the device's: every voice is
  resampled to it — which pitch needs anyway — and the output converts it to the device's, after a
  device change too. Not the device's rate, which would make every voice's step depend on hardware that
  changes under it.
- **A voice resamples by a 4-point Hermite curve** (`resample.zig`): exactly the sound's frames at a
  whole position, so a sound at 48 kHz and pitch 1 plays its samples untouched, and within 1e-4 of the
  true curve for a 1 kHz sine read anywhere between (its test). Outside a one-shot sound is silence,
  and a looping one goes round, so the curve is smooth across the loop.
- **Gains move a block at a time, 128 frames** (`Graph.block_frames`): a voice's pan and its buses'
  gain are worked out at each block's end and moved linearly across it from the last block's, so a
  change — a mute, a bus's volume, a moved voice — is never a step that clicks. A voice's own volume
  and fade move frame by frame, landing on their target exactly where they end, since a stop's fade
  is what ends the voice.
  - **The blocks are a grid across `render` calls** (`Graph.block_offset`), not restarted by each:
    an output calls with whatever length its device asks, down to a frame, and a block restarted per
    call would end its ramps at the call's end — one frame long, a step, on a device asking a frame at
    a time. A change to a voice's pan or place, or to a bus's volume or mute, is heard from the next
    block, a few milliseconds at most; a voice's volume, fade, stop and pitch from its next frame. A
    render of any length is the same frames as one in whole blocks (its test).
- **A volume is bounded, and so is a chain's** (`Voice.max_volume`, 1000, +60 dB): buses multiply
  down a chain, and a chain of buses each at any finite bound still reaches infinity at enough depth
  — thirteen at +60 dB — and then NaN in every voice under it. So a volume past the bound is refused
  by name, and the product down a chain is held at it on the audio thread.
- **Pan by an equal-power law for a mono voice, by balance for a stereo one** (`spatial.zig`): a mono
  voice is as loud wherever it is panned, both gains √½ at the middle; a stereo voice at the middle is
  its two channels as they are, which equal power would turn down by 3 dB.
- **A placed voice is heard from its place, in the listener's frame** (`spatial.placedGains`): its
  offset turned by the inverse of the listener's rotation, attenuated by its distance and panned by
  the equal-power law by how far to the listener's right it is — the right axis's cosine, so a voice
  ahead, behind or overhead sits in the middle. No HRTF and no doppler yet: an HRTF panner replaces
  this one behind the same `placement` and `spatial`, and doppler adds a velocity to
  `Voice.PositionUpdate`, zero by default — neither changes what a caller writes today.
  - **A placed stereo sound is mixed to mono first**: one point has one sound; panning its two
    channels apart would make the place say nothing.
  - **The rolloffs** (`spatial.attenuate`): `inverse` is min/d, how pressure falls in the open;
    `linear` reaches silence at `max_distance`; `exponential` is (min/d)², steeper, for a sound that
    should die off fast. Every one is clamped: whole within `min_distance`, held at `max_distance`
    beyond it — OpenAL's clamped models, so a far voice is quiet rather than gone unless it is linear.
  - **A voice hears the listener of the nearest bus above it that has one**, the root's the origin
    facing +z until set: so a host's bus holding a game's voices has the game's listener, and a
    host's own voices beside it keep the host's.
  - **2D is the same math**: a 2D world listens from `Transform3D.fromTransform2D(camera)` and places
    at z 0, which is the same layout as on a 3D world's ground (`spatial.zig`'s test).
- **Paused freezes, muted only silences**: a paused voice, or one under a paused bus, holds its
  position and its ramps; a muted one plays on unheard, as a radio turned down does.
  - **A stopping voice held silent ends the next time the graph renders**: a held fade never
    advances, so waiting for it would keep the voice — and its slot, which `isPlaying` already calls
    free — for as long as the pause lasts. It makes no sound, so ending it is no click.
- **The real-time rules** (`Graph.zig`): on the audio thread nothing allocates, locks, logs, waits or
  calls into Objective-C, and no input reaches a panic. Everything the graph touches — its voices up
  to their most, its buses, its per-block arrays — is allocated at `init`. A command with an index
  out of range is dropped rather than trusted.
- **A voice ends on the audio thread and the app's thread is told** (`Event.voice_ended`): a voice's
  slot stays the app's thread's — not played into again — until it has been told, so a generation can
  never be reused under a command still in flight. An end that finds the event ring full is kept and
  reported at the next `render` that has room, never dropped: a dropped end would leak its slot for good.
- **A released sound waits for room to say so** (`Graph.apply` returning `false`): its frames are
  freed only once the app's thread hears they are let go, so a release that cannot be reported is not
  carried out, and the commands behind it wait with it. The order of commands is never broken. The
  room it waits for is its voices' ends and itself, counted before any voice is ended: ending them
  into a ring that then has none left for the release would leave the release unreported and its
  voices ended. The event ring holds more than the voices, so that room always comes.
- **Two threads, two rings, no lock** (`Mixer.zig`): every call queues a fixed-size command on a
  single-producer, single-consumer ring, which `render` takes at the start of its next call; the audio
  thread reports back on a second ring, which `pump` collects once a frame. A release store on push and
  an acquire load on pop are the whole of the synchronization. A full command ring is
  `error.CommandQueueFull`, nothing queued — a batch is checked for room whole before any of it is.
  - **One caller thread, asserted** (`Mixer.owner`, the thread `init` ran on): a second producer would
    need a ring that takes several, and nothing calls from two threads yet.
- **The app's thread mirrors the voice pool** (`Mixer.voices`, a `utils.SlotMap`): `play` mints the
  slot and its generation at once, so a handle is returned without waiting for the audio thread, and
  the slot is freed — its generation moved on — only when `pump` collects the voice's end. Live voices
  are capped at `max_voices`, so the map's slots never outnumber the graph's.
  - **`isPlaying` is the mirror's answer**: false at once after a call that stops the voice — `stop`, a
    destroyed sound or bus above it — even while the audio thread fades it out, and false after a
    one-shot ran out only once `pump` has collected that. A caller asks whether its voice is still
    going, not whether the audio thread has a sample of it left.
- **Buses' slots are the app's thread's to reuse at once; sounds' frames are not.** A bus is created
  and destroyed only by commands, in order, so a slot destroyed and made again is two commands the
  audio thread meets in that order. A sound's frames are read by the audio thread while any voice
  plays them, so `destroySound` queues a release, and the frames are freed when the release comes back
  (`Event.sound_released`) — the GPU's rule that a destroy never waits, kept here by the same protocol
  the voices' ends use.
- **`deinit` drains its own queues** once the output has stopped: a destroyed sound is either still in
  the command ring or, released, in the event ring, never both, so the frames of each are found and
  freed with the live ones.
- **Problems on the audio thread are counted, never logged there** (`Graph.waits`): an end or a release
  that had to wait for room in the event ring. `pump` warns of it once, under `mixer` — it means `pump`
  is called less often than the audio thread fills the ring.
- **How much a mixer holds is a program's `Config.audio`** (`config.AudioConfig`): voices, buses and
  the command ring's length, all allocated at `init`: whoever makes the mixer chooses them, or takes
  the defaults. The platform config's own type, not one of the mixer's that the runtime copies it
  into, as the Metal backend takes `config.GpuConfig`: one set of fields and defaults, said once.
- **Hazard: with no device the output stops calling**, so voices hold where they were and `isPlaying`
  stays true; nothing ends until the output calls again.
