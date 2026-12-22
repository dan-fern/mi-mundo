//! World map: Equal Earth projection, the bundled country outlines and hit
//! testing. Requirements §3.1.

pub mod camera;
pub mod features;
pub mod geometry;
pub mod projection;
pub mod world;

pub use camera::{
    ListedCountry, MapCameraState, MapRect, MapViewport, ScreenTarget, ZoomLimits, camera_clamped,
    camera_fitting, camera_home, camera_panned, camera_points_per_unit, camera_zoom_limits,
    camera_zoomed, listed_countries, nearby_small_target,
};
pub use features::{FeatureKind, PhysicalFeature, load_features};
pub use projection::{MapPoint, equal_earth, project, world_outline};
pub use world::{CountryData, CountryMeta, CountryShape, Detail, MapError, World};
