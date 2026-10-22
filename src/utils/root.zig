const asserts = @import("asserts.zig");
const distinct_int = @import("distinct_int.zig");
const uuid = @import("uuid.zig");
const bounded = @import("bounded.zig");

pub const DistinctInt = distinct_int.DistinctInt;

/// A version-4 uuid, one distinct type per tag: an asset's, an entity's.
pub const Uuid = uuid.Uuid;
pub const isUuid = uuid.isUuid;

/// Fixed-capacity containers stored inline — what a scene entity uses for strings and short lists.
pub const BoundedArray = bounded.BoundedArray;
pub const BoundedString = bounded.BoundedString;
pub const isBoundedArray = bounded.isBoundedArray;
pub const isBoundedString = bounded.isBoundedString;

pub const assert = asserts.assert;

/// Values behind generational handles that miss once their value is gone: live entities, physics
/// bodies, a backend's staged writes. See `slot_map.zig`.
pub const SlotMap = @import("slot_map.zig").SlotMap;
pub const SlotHandle = @import("slot_map.zig").SlotHandle;

/// The newest lines a program logged, in a locked ring a `logFn` can feed. See `log_buffer.zig`.
pub const LogBuffer = @import("log_buffer.zig").LogBuffer;
/// A dynamic library opened by path, its symbols looked up: the Vulkan loader, or a game built as
/// a library for a host to load. `std.DynLib`, and on Windows, which it does not support, the OS
/// loader.
pub const DynamicLibrary = @import("DynamicLibrary.zig");
/// An allocator over another that remembers what it handed out, so its owner can count what is left
/// and free it all at once — memory lent to code whose life the owner ends.
pub const TrackingAllocator = @import("TrackingAllocator.zig");
/// What a Windows image says about its debug information: the `.pdb` its CodeView record names.
pub const pe = @import("pe.zig");
/// Files written whole: `writeAtomically`.
pub const file = @import("file.zig");
/// A time step as fractional seconds, for per-second rates. See `time.zig`.
pub const time = @import("time.zig");

test {
    _ = @import("uuid.zig");
    _ = @import("bounded.zig");
    _ = @import("log_buffer.zig");
    _ = @import("slot_map.zig");
    _ = @import("time.zig");
    _ = @import("asserts.zig");
    _ = @import("distinct_int.zig");
    _ = @import("DynamicLibrary.zig");
    _ = @import("TrackingAllocator.zig");
    _ = @import("pe.zig");
    _ = @import("file.zig");
}
