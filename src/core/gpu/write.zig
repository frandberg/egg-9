/// What a staged write is tracked by until it ends or is cancelled: a generational handle into the
/// backend's write store (`utils.SlotMap(.gpu_write, …)`), so a write ended twice is
/// `error.StaleHandle` rather than another write's bytes.
pub const Handle = @import("utils").SlotHandle(.gpu_write);
