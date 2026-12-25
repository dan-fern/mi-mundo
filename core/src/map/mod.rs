//! World map: Equal Earth projection, the bundled country outlines and hit
//! testing. Requirements §3.1.

pub mod camera;
pub mod features;
pub mod geometry;
pub mod projection;
pub mod reveal;
pub mod spin;
pub mod world;

pub use camera::{
    ListedCountry, MapCameraState, MapRect, MapViewport, ScreenTarget, ZoomLimits, camera_clamped,
    camera_fitting, camera_home, camera_panned, camera_points_per_unit, camera_zoom_limits,
    camera_zoomed, listed_countries, nearby_small_target,
};
pub use features::{FeatureKind, PhysicalFeature, load_features};
pub use projection::{MapPoint, equal_earth, project, world_outline, world_width_at};
pub use reveal::NameSize;
pub use spin::{
    LonSpan, QuizSpin, SpinCopy, SpinRing, SpunCamera, WorldSide, meridian_of_side,
    meridian_towards, meridian_wrapped, quiz_meridian, side_facing, spin_back, spin_copies,
    spin_lines, spin_panned, spin_point, spin_points, spin_rings,
};
pub use world::{CountryData, CountryMeta, CountryShape, Detail, MapError, World};
