/// Who moves a body.
pub const Kind = enum {
    /// Never moves: the level.
    static,
    /// Moved only as the app says, never by contacts: its mass is infinite by kind, so it pushes
    /// dynamic bodies and is never pushed. Two ways to move one:
    /// - **set its `velocity`**, and the step moves it — a moving platform, a door. The solver knows
    ///   where it is going, so what it carries or shoves moves with it. Its `angular_velocity` turns it
    ///   the same way — a saw;
    /// - **move it yourself** — `moveAndSlide` for a character, or `setTransform` to teleport.
    ///   `moveAndSlide` leaves `velocity` at zero, since the motion has already happened.
    /// A player is usually this, because physically correct motion feels wrong to play; the game owns
    /// its movement and asks the simulation what is in the way.
    kinematic,
    /// Moved by the step: gravity, velocity, and contacts pushing it out — what is pushed, falls and
    /// tumbles. Crates, debris.
    dynamic,
};
