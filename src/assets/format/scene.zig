//! A scene: authored entities in the JSON format `engine.scene` defines, copied verbatim as its own
//! artifact.
//!
//! **The metadata is empty, deliberately.** Adding a field later is cheap; removing one breaks every
//! existing registry, since `Registry.parse` rejects unknown fields — so nothing goes in until
//! something reads it.
//!
//! **The build does not check what is inside a scene.** The format is defined by `engine.scene`,
//! which this directory cannot import (it is pure `std`, and that module needs `utils`), and
//! restating the check here would make a second definition of it. A malformed scene fails at
//! `Scene.parse`, where `Diagnostics` names the field and the entity — a better error than a build
//! could give, since only the applet's authored type knows what the fields should be.

pub const MetaData = struct {};
