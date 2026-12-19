//! 2D rigs, a system of its own: a skeleton of bones with parts — atlas sprites — on them (`Skeleton`,
//! from a rig asset), animated by clips (`Clip`, from rig clip assets) laid over its rest pose
//! (`Pose`), its constraints applied after (`constraints.zig`). Its results are where each bone is and
//! what each slot shows, which whoever owns a renderer — a world — hands to it; the system names no
//! renderer.

/// The component: the rig an entity is drawn as, and the clip it plays from its spawn.
pub const Rig = @import("Rig.zig");
/// A rig as it runs: bones, slots and parts by index.
pub const Skeleton = @import("Skeleton.zig");
/// A rig clip resolved against a skeleton.
pub const Clip = @import("Clip.zig");
/// A rig's bones and slots at one moment.
pub const Pose = @import("Pose.zig");
/// The system: rigs that run, each playing clips, reached by a handle.
pub const RigSet = @import("RigSet.zig");

// `rigs.zig`, not `rig2d.zig`, beside a `Rig2D.zig` a case-insensitive disk would take it for.

test {
    _ = @import("Rig.zig");
    _ = @import("Skeleton.zig");
    _ = @import("Clip.zig");
    _ = @import("Pose.zig");
    _ = @import("RigSet.zig");
    _ = @import("constraints.zig");
    _ = @import("owned.zig");
}
