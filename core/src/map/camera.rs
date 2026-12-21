//! Where the map is looking, and how far a kid may pan and zoom it
//! (requirements §3.1). Screen sizes are in points; map positions in the
//! projection's units ([`crate::map::project`]).

/// Whole world fits at zoom 1; this far in is the limit.
pub const MIN_ZOOM: f64 = 1.0;
pub const MAX_ZOOM: f64 = 80.0;
/// Fitting a region (a quiz's countries) never zooms in further than this,
/// so a single small island still shows some sea around it.
pub const MAX_FIT_ZOOM: f64 = 24.0;
/// At zoom 1 the world fills this share of the view, leaving a margin.
const WORLD_MARGIN: f64 = 0.94;
/// A tap within this many points of a small quiz target picks it.
pub const FINGERTIP: f64 = 22.0;
/// Fitting a region leaves this share of its size as margin on each side…
const FIT_PADDING: f64 = 0.12;
/// …and at least this much, in map units, so a point still gets some.
const MIN_FIT_PADDING: f64 = 0.02;

/// The map view on screen, and the world it shows.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MapViewport {
    pub width: f64,
    pub height: f64,
    /// Covered by the floating top bar: the map centres on what's below.
    pub top_inset: f64,
    pub world: MapRect,
}

/// A rectangle in map units (or screen points, for [`ScreenTarget`]).
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MapRect {
    pub min_x: f64,
    pub min_y: f64,
    pub max_x: f64,
    pub max_y: f64,
}

/// Which map point is at the middle of the visible area, and the zoom.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MapCameraState {
    pub center_x: f64,
    pub center_y: f64,
    pub zoom: f64,
}

/// A quiz target's main landmass, as drawn on screen now.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct ScreenTarget {
    pub index: u32,
    pub bounds: MapRect,
}

impl MapRect {
    fn width(&self) -> f64 {
        self.max_x - self.min_x
    }
    fn height(&self) -> f64 {
        self.max_y - self.min_y
    }
    fn mid_x(&self) -> f64 {
        (self.min_x + self.max_x) / 2.0
    }
    fn mid_y(&self) -> f64 {
        (self.min_y + self.max_y) / 2.0
    }
}

impl MapViewport {
    /// Visible height below the top bar (at least 1 point).
    fn visible_height(&self) -> f64 {
        (self.height - self.top_inset).max(1.0)
    }
    fn visible_mid_y(&self) -> f64 {
        self.top_inset + self.visible_height() / 2.0
    }
    /// Points per map unit at zoom 1.
    fn fit_scale(&self) -> f64 {
        let w = self.world;
        (self.width / w.width()).min(self.visible_height() / w.height()) * WORLD_MARGIN
    }
}

fn clamp_lenient(value: f64, low: f64, high: f64) -> f64 {
    // Not f64::clamp: that panics if a NaN sneaks in, and the map must
    // never crash on a bad gesture value.
    value.max(low).min(high)
}

/// The zoom range, for the app's zoom buttons.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct ZoomLimits {
    pub min: f64,
    pub max: f64,
}

/// The zoom range [`camera_clamped`] keeps to, for the app's zoom buttons.
#[uniffi::export]
pub fn camera_zoom_limits() -> ZoomLimits {
    ZoomLimits {
        min: MIN_ZOOM,
        max: MAX_ZOOM,
    }
}

/// Points per map unit for `camera`.
#[uniffi::export]
pub fn camera_points_per_unit(view: MapViewport, camera: MapCameraState) -> f64 {
    view.fit_scale() * camera.zoom
}

/// Keeps the zoom in range and the world covering the view: a kid can't
/// drag the world off the screen. Along an axis where the world is smaller
/// than the view, it stays centred.
#[uniffi::export]
pub fn camera_clamped(view: MapViewport, camera: MapCameraState) -> MapCameraState {
    let zoom = if camera.zoom.is_finite() {
        clamp_lenient(camera.zoom, MIN_ZOOM, MAX_ZOOM)
    } else {
        MIN_ZOOM
    };
    let world = view.world;
    let k = view.fit_scale() * zoom;
    let half_w = view.width / 2.0 / k;
    let half_h = view.visible_height() / 2.0 / k;
    let axis = |center: f64, min: f64, max: f64, mid: f64, half: f64| {
        // A view with no size gives a NaN half: centre the world then too,
        // rather than letting the centre slip past the clamp.
        if half.is_nan() || max - min <= 2.0 * half || !center.is_finite() {
            mid
        } else {
            clamp_lenient(center, min + half, max - half)
        }
    };
    MapCameraState {
        center_x: axis(
            camera.center_x,
            world.min_x,
            world.max_x,
            world.mid_x(),
            half_w,
        ),
        center_y: axis(
            camera.center_y,
            world.min_y,
            world.max_y,
            world.mid_y(),
            half_h,
        ),
        zoom,
    }
}

/// Zooms by `factor` (a pinch), keeping the map point under the screen
/// point (`anchor_x`, `anchor_y`) where it is, then clamps.
#[uniffi::export]
pub fn camera_zoomed(
    view: MapViewport,
    camera: MapCameraState,
    factor: f64,
    anchor_x: f64,
    anchor_y: f64,
) -> MapCameraState {
    let k = camera_points_per_unit(view, camera);
    let (mid_x, mid_y) = (view.width / 2.0, view.visible_mid_y());
    let map_x = camera.center_x + (anchor_x - mid_x) / k;
    let map_y = camera.center_y + (anchor_y - mid_y) / k;
    let zoom = clamp_lenient(camera.zoom * factor, MIN_ZOOM, MAX_ZOOM);
    let k = view.fit_scale() * zoom;
    camera_clamped(
        view,
        MapCameraState {
            center_x: map_x - (anchor_x - mid_x) / k,
            center_y: map_y - (anchor_y - mid_y) / k,
            zoom,
        },
    )
}

/// Moves the map with a finger dragged by (`dx`, `dy`) points, then clamps.
#[uniffi::export]
pub fn camera_panned(
    view: MapViewport,
    camera: MapCameraState,
    dx: f64,
    dy: f64,
) -> MapCameraState {
    let k = camera_points_per_unit(view, camera);
    camera_clamped(
        view,
        MapCameraState {
            center_x: camera.center_x - dx / k,
            center_y: camera.center_y - dy / k,
            zoom: camera.zoom,
        },
    )
}

/// A camera showing the whole of `rect` (in map units) with a margin, at
/// most [`MAX_FIT_ZOOM`].
#[uniffi::export]
pub fn camera_fitting(view: MapViewport, rect: MapRect) -> MapCameraState {
    let pad_x = (rect.width() * FIT_PADDING).max(MIN_FIT_PADDING);
    let pad_y = (rect.height() * FIT_PADDING).max(MIN_FIT_PADDING);
    let wanted_w = rect.width() + 2.0 * pad_x;
    let wanted_h = rect.height() + 2.0 * pad_y;
    let zoom = (view.width / wanted_w).min(view.visible_height() / wanted_h) / view.fit_scale();
    camera_clamped(
        view,
        MapCameraState {
            center_x: rect.mid_x(),
            center_y: rect.mid_y(),
            zoom: zoom.min(MAX_FIT_ZOOM),
        },
    )
}

/// When the whole world at zoom 1 fills less than this share of the height
/// below the top bar (a portrait iPad: about a third; landscape: two thirds
/// or more), the home view zooms
/// in until the world fills that height instead, and the kid pans sideways.
const HOME_FILL_BELOW: f64 = 0.5;

/// Where the map starts, and where its "back to the world" button goes
/// (requirements §3.1). In landscape that's the whole world (zoom 1). In
/// portrait the whole world would be a thin band with countries too small
/// for a finger, so the world fills the height, centred on the middle of
/// the map; zooming out still shows all of it.
#[uniffi::export]
pub fn camera_home(view: MapViewport) -> MapCameraState {
    let world = view.world;
    let at_one = view.fit_scale() * world.height();
    let filled = at_one / view.visible_height();
    let zoom = if filled.is_finite() && filled > 0.0 && filled < HOME_FILL_BELOW {
        // The world's height exactly fills the visible height.
        view.visible_height() / at_one
    } else {
        MIN_ZOOM
    };
    camera_clamped(
        view,
        MapCameraState {
            center_x: world.mid_x(),
            center_y: world.mid_y(),
            zoom,
        },
    )
}

/// The small quiz target a tap at (`x`, `y`) meant, if any: one whose main
/// landmass is under 2 × [`FINGERTIP`] points across and within a
/// fingertip of the tap, the nearest by centre. Without this, a tap on the
/// ring drawn around a tiny island lands in the sea or the country around
/// it. Big targets are left to ordinary hit testing.
#[uniffi::export]
pub fn nearby_small_target(targets: Vec<ScreenTarget>, x: f64, y: f64) -> Option<u32> {
    targets
        .iter()
        .filter(|t| {
            let b = t.bounds;
            b.width().max(b.height()) < 2.0 * FINGERTIP
                && x >= b.min_x - FINGERTIP
                && x <= b.max_x + FINGERTIP
                && y >= b.min_y - FINGERTIP
                && y <= b.max_y + FINGERTIP
        })
        .map(|t| (t.index, (t.bounds.mid_x() - x).hypot(t.bounds.mid_y() - y)))
        .min_by(|a, b| a.1.total_cmp(&b.1))
        .map(|(index, _)| index)
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    /// A 2:1 world, roughly Equal Earth's shape.
    const WORLD: MapRect = MapRect {
        min_x: -2.0,
        min_y: -1.0,
        max_x: 2.0,
        max_y: 1.0,
    };

    fn ipad() -> MapViewport {
        MapViewport {
            width: 744.0,
            height: 1133.0,
            top_inset: 60.0,
            world: WORLD,
        }
    }

    fn cam(x: f64, y: f64, zoom: f64) -> MapCameraState {
        MapCameraState {
            center_x: x,
            center_y: y,
            zoom,
        }
    }

    fn close(a: f64, b: f64) -> bool {
        (a - b).abs() < 1e-9
    }

    #[test]
    fn at_zoom_one_the_whole_world_fits_the_tighter_side_with_a_margin() {
        let k = camera_points_per_unit(ipad(), cam(0.0, 0.0, 1.0));
        assert!(close(k, 744.0 / 4.0 * 0.94), "portrait: width decides");
        assert!(close(
            camera_points_per_unit(ipad(), cam(0.0, 0.0, 3.0)),
            3.0 * k
        ));
        let wide = MapViewport {
            width: 2000.0,
            height: 600.0,
            top_inset: 100.0,
            world: WORLD,
        };
        let k = camera_points_per_unit(wide, cam(0.0, 0.0, 1.0));
        assert!(
            close(k, 500.0 / 2.0 * 0.94),
            "landscape: height below the bar decides"
        );
    }

    #[test]
    fn zoomed_out_the_world_stays_centred() {
        let c = camera_clamped(ipad(), cam(1.5, -0.7, 1.0));
        assert_eq!((c.center_x, c.center_y), (0.0, 0.0));
    }

    #[test]
    fn zoom_stays_in_range_even_for_nonsense() {
        assert_eq!(camera_clamped(ipad(), cam(0.0, 0.0, 0.2)).zoom, MIN_ZOOM);
        assert_eq!(camera_clamped(ipad(), cam(0.0, 0.0, 500.0)).zoom, MAX_ZOOM);
        for bad in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            let c = camera_clamped(ipad(), cam(bad, bad, bad));
            assert_eq!(c, cam(0.0, 0.0, MIN_ZOOM), "{bad}");
        }
    }

    #[test]
    fn zoomed_in_the_world_edge_stops_at_the_screen_edge() {
        let view = ipad();
        let c = camera_clamped(view, cam(100.0, 100.0, 10.0));
        let k = camera_points_per_unit(view, c);
        assert!(close(c.center_x + view.width / 2.0 / k, WORLD.max_x));
        assert!(close(
            c.center_y + (view.height - view.top_inset) / 2.0 / k,
            WORLD.max_y
        ));
    }

    #[test]
    fn a_pinch_keeps_the_point_under_the_fingers_still() {
        let view = ipad();
        let before = cam(0.3, 0.1, 4.0);
        let (ax, ay) = (200.0, 700.0);
        let after = camera_zoomed(view, before, 2.0, ax, ay);
        assert!(close(after.zoom, 8.0));
        let under = |c: MapCameraState| {
            let k = camera_points_per_unit(view, c);
            (
                c.center_x + (ax - view.width / 2.0) / k,
                c.center_y + (ay - view.visible_mid_y()) / k,
            )
        };
        let (bx, by) = under(before);
        let (cx, cy) = under(after);
        assert!(close(bx, cx) && close(by, cy));
    }

    #[test]
    fn a_pinch_at_the_middle_below_the_top_bar_keeps_the_centre() {
        // The middle of the visible area, not of the screen.
        let view = ipad();
        let before = cam(0.3, 0.1, 4.0);
        let after = camera_zoomed(view, before, 2.0, 372.0, 60.0 + (1133.0 - 60.0) / 2.0);
        assert!(close(after.center_x, 0.3) && close(after.center_y, 0.1));
    }

    #[test]
    fn dragging_moves_the_map_the_same_way_on_both_axes() {
        let view = ipad();
        let before = cam(0.0, 0.2, 6.0);
        let k = camera_points_per_unit(view, before);
        let after = camera_panned(view, before, 30.0, 40.0);
        assert!(close(after.center_x, -30.0 / k));
        assert!(close(after.center_y, 0.2 - 40.0 / k));
    }

    #[test]
    fn fitting_a_dot_stops_at_the_fit_limit() {
        let dot = MapRect {
            min_x: 0.0,
            min_y: 0.0,
            max_x: 0.0,
            max_y: 0.0,
        };
        assert_eq!(camera_fitting(ipad(), dot).zoom, MAX_FIT_ZOOM);
    }

    fn target(index: u32, x: f64, y: f64, size: f64) -> ScreenTarget {
        ScreenTarget {
            index,
            bounds: MapRect {
                min_x: x,
                min_y: y,
                max_x: x + size,
                max_y: y + size,
            },
        }
    }

    #[test]
    fn big_targets_are_left_to_ordinary_hit_testing() {
        let big = target(1, 0.0, 0.0, 44.0);
        assert_eq!(nearby_small_target(vec![big], 20.0, 20.0), None);
        let just_small = target(2, 0.0, 0.0, 43.9);
        assert_eq!(nearby_small_target(vec![just_small], 20.0, 20.0), Some(2));
    }

    #[test]
    fn the_nearest_small_target_wins() {
        let a = target(1, 0.0, 0.0, 4.0);
        let b = target(2, 20.0, 0.0, 4.0);
        assert_eq!(nearby_small_target(vec![a, b], 15.0, 2.0), Some(2));
        assert_eq!(nearby_small_target(vec![a, b], 9.0, 2.0), Some(1));
        let (c, d) = (target(3, 0.0, 0.0, 4.0), target(4, 0.0, 20.0, 4.0));
        assert_eq!(nearby_small_target(vec![c, d], 2.0, 15.0), Some(4));
        assert_eq!(nearby_small_target(vec![c, d], 2.0, 9.0), Some(3));
        assert_eq!(nearby_small_target(vec![], 9.0, 2.0), None);
        assert_eq!(nearby_small_target(vec![a], f64::NAN, 2.0), None);
    }

    #[test]
    fn fitting_a_tall_region_fits_its_height_with_a_margin() {
        let wide = MapViewport {
            width: 2000.0,
            height: 600.0,
            top_inset: 0.0,
            world: WORLD,
        };
        let chile = MapRect {
            min_x: 0.0,
            min_y: -0.5,
            max_x: 0.02,
            max_y: 0.1,
        };
        let c = camera_fitting(wide, chile);
        assert!(close(c.center_x, 0.01) && close(c.center_y, -0.2));
        let k = camera_points_per_unit(wide, c);
        assert!(
            close(0.6 * 1.24 * k, 600.0),
            "12% above and below, filling the height"
        );
    }

    #[test]
    fn fitting_a_wide_region_fits_its_width_with_a_margin() {
        let view = ipad();
        let russia = MapRect {
            min_x: 0.0,
            min_y: -0.8,
            max_x: 1.0,
            max_y: -0.7,
        };
        let c = camera_fitting(view, russia);
        assert!(c.zoom < MAX_FIT_ZOOM);
        let k = camera_points_per_unit(view, c);
        assert!(
            close(1.0 * 1.24 * k, view.width),
            "12% each side, filling the width"
        );
    }

    #[test]
    fn the_fingertip_reaches_every_side_of_a_tiny_island() {
        let t = target(7, 100.0, 100.0, 4.0);
        for (x, y) in [(78.0, 102.0), (126.0, 102.0), (102.0, 78.0), (102.0, 126.0)] {
            assert_eq!(nearby_small_target(vec![t], x, y), Some(7), "({x}, {y})");
        }
        for (x, y) in [(77.9, 102.0), (126.1, 102.0), (102.0, 77.9), (102.0, 126.1)] {
            assert_eq!(nearby_small_target(vec![t], x, y), None, "({x}, {y})");
        }
    }

    #[test]
    fn fitting_the_whole_world_zooms_out_no_further_than_one() {
        let c = camera_fitting(ipad(), WORLD);
        assert_eq!(c, cam(0.0, 0.0, MIN_ZOOM));
    }

    #[test]
    fn wild_gestures_still_give_a_camera_in_range() {
        let view = ipad();
        let start = cam(0.3, 0.1, 4.0);
        let nonsense = [
            f64::NAN,
            f64::INFINITY,
            f64::NEG_INFINITY,
            0.0,
            -3.0,
            1e300,
            1e-300,
        ];
        let ok = |c: MapCameraState| {
            assert!(c.center_x.is_finite() && c.center_y.is_finite(), "{c:?}");
            assert!((MIN_ZOOM..=MAX_ZOOM).contains(&c.zoom), "{c:?}");
            assert_eq!(camera_clamped(view, c), c, "{c:?}");
        };
        for bad in nonsense {
            ok(camera_zoomed(view, start, bad, 200.0, 700.0));
            ok(camera_zoomed(view, start, 2.0, bad, bad));
            ok(camera_panned(view, start, bad, bad));
        }
    }

    #[test]
    fn a_view_with_no_size_yet_gives_a_finite_camera() {
        // SwiftUI can ask before the first layout, or with the top bar
        // taller than the view.
        for (width, height, top_inset) in [
            (0.0, 0.0, 0.0),
            (500.0, 0.0, 0.0),
            (500.0, 30.0, 60.0),
            (500.0, 500.0, 900.0),
        ] {
            let view = MapViewport {
                width,
                height,
                top_inset,
                world: WORLD,
            };
            let start = cam(0.5, 0.2, 5.0);
            let rect = MapRect {
                min_x: 0.0,
                min_y: 0.0,
                max_x: 0.5,
                max_y: 0.5,
            };
            for c in [
                camera_clamped(view, start),
                camera_zoomed(view, start, 2.0, 100.0, 100.0),
                camera_panned(view, start, 10.0, 10.0),
                camera_fitting(view, rect),
            ] {
                assert!(
                    c.center_x.is_finite() && c.center_y.is_finite(),
                    "{view:?} {c:?}"
                );
                assert!((MIN_ZOOM..=MAX_ZOOM).contains(&c.zoom), "{view:?} {c:?}");
            }
        }
    }

    /// A view with no width (before layout) gives a NaN half-width; the
    /// centre must still land in the world.
    #[test]
    fn a_zero_width_view_still_keeps_the_centre_in_the_world() {
        let view = MapViewport {
            width: 0.0,
            height: 500.0,
            top_inset: 0.0,
            world: WORLD,
        };
        let c = camera_clamped(view, cam(9.0, 0.0, 5.0));
        assert!((WORLD.min_x..=WORLD.max_x).contains(&c.center_x), "{c:?}");
    }

    #[test]
    fn in_portrait_home_fills_the_height_below_the_bar() {
        let view = ipad();
        let home = camera_home(view);
        assert!(home.zoom > MIN_ZOOM, "{home:?}");
        let k = camera_points_per_unit(view, home);
        assert!(close(WORLD.height() * k, view.height - view.top_inset));
        assert!(close(home.center_x, 0.0) && close(home.center_y, 0.0));
        assert_eq!(camera_clamped(view, home), home);
        // Zooming out from home still reaches the whole world.
        assert_eq!(camera_zoomed(view, home, 0.01, 372.0, 600.0).zoom, MIN_ZOOM);
    }

    #[test]
    fn in_landscape_home_is_the_whole_world() {
        for (width, height) in [(1133.0, 744.0), (1366.0, 1024.0), (2000.0, 600.0)] {
            let view = MapViewport {
                width,
                height,
                top_inset: 60.0,
                world: WORLD,
            };
            assert_eq!(
                camera_home(view),
                cam(0.0, 0.0, MIN_ZOOM),
                "{width}x{height}"
            );
        }
    }

    #[test]
    fn home_for_a_view_with_no_size_yet_is_the_whole_world() {
        for (width, height, top_inset) in [
            (0.0, 0.0, 0.0),
            (500.0, 0.0, 0.0),
            (0.0, 500.0, 0.0),
            (500.0, 30.0, 60.0),
        ] {
            let view = MapViewport {
                width,
                height,
                top_inset,
                world: WORLD,
            };
            let home = camera_home(view);
            assert!(
                home.center_x.is_finite() && home.center_y.is_finite(),
                "{view:?} {home:?}"
            );
            assert!(
                (MIN_ZOOM..=MAX_ZOOM).contains(&home.zoom),
                "{view:?} {home:?}"
            );
        }
    }

    fn arb_view() -> impl Strategy<Value = MapViewport> {
        (200.0..2000.0f64, 200.0..2000.0f64, 0.0..150.0f64).prop_map(|(w, h, top)| MapViewport {
            width: w,
            height: h,
            top_inset: top,
            world: WORLD,
        })
    }

    fn arb_cam() -> impl Strategy<Value = MapCameraState> {
        (-5.0..5.0f64, -5.0..5.0f64, 0.1..200.0f64).prop_map(|(x, y, z)| cam(x, y, z))
    }

    proptest! {
        #[test]
        fn a_clamped_camera_always_shows_only_world_or_centres_it(view in arb_view(), c in arb_cam()) {
            let c = camera_clamped(view, c);
            prop_assert!((MIN_ZOOM..=MAX_ZOOM).contains(&c.zoom));
            let k = camera_points_per_unit(view, c);
            let half_w = view.width / 2.0 / k;
            let half_h = view.visible_height() / 2.0 / k;
            if WORLD.width() > 2.0 * half_w {
                prop_assert!(c.center_x - half_w >= WORLD.min_x - 1e-9);
                prop_assert!(c.center_x + half_w <= WORLD.max_x + 1e-9);
            } else {
                prop_assert_eq!(c.center_x, 0.0);
            }
            if WORLD.height() > 2.0 * half_h {
                prop_assert!(c.center_y - half_h >= WORLD.min_y - 1e-9);
                prop_assert!(c.center_y + half_h <= WORLD.max_y + 1e-9);
            } else {
                prop_assert_eq!(c.center_y, 0.0);
            }
            prop_assert_eq!(camera_clamped(view, c), c, "clamping twice changes nothing");
        }

        #[test]
        fn home_is_clamped_and_the_world_fills_at_least_half_the_height(view in arb_view()) {
            let home = camera_home(view);
            prop_assert_eq!(camera_clamped(view, home), home);
            let k = camera_points_per_unit(view, home);
            prop_assert!(WORLD.height() * k >= view.visible_height() * HOME_FILL_BELOW - 1e-9);
        }

        #[test]
        fn every_move_lands_on_a_clamped_camera(
            view in arb_view(), c in arb_cam(), factor in 0.01..50.0f64,
            ax in 0.0..2000.0f64, ay in 0.0..2000.0f64, dx in -3000.0..3000.0f64, dy in -3000.0..3000.0f64,
        ) {
            let c = camera_clamped(view, c);
            let zoomed = camera_zoomed(view, c, factor, ax, ay);
            prop_assert_eq!(camera_clamped(view, zoomed), zoomed);
            let panned = camera_panned(view, c, dx, dy);
            prop_assert_eq!(camera_clamped(view, panned), panned);
            prop_assert_eq!(panned.zoom, c.zoom);
        }

        #[test]
        fn a_fitted_region_is_on_screen(
            view in arb_view(), x in -1.9..1.8f64, y in -0.9..0.8f64, w in 0.0..0.1f64, h in 0.0..0.1f64,
        ) {
            let rect = MapRect { min_x: x, min_y: y, max_x: x + w, max_y: y + h };
            let c = camera_fitting(view, rect);
            let k = camera_points_per_unit(view, c);
            let half_w = view.width / 2.0 / k;
            let half_h = view.visible_height() / 2.0 / k;
            prop_assert!(rect.min_x >= c.center_x - half_w - 1e-9 && rect.max_x <= c.center_x + half_w + 1e-9);
            prop_assert!(rect.min_y >= c.center_y - half_h - 1e-9 && rect.max_y <= c.center_y + half_h + 1e-9);
        }
    }
}
