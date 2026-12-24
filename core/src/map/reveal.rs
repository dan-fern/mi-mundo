//! Showing a wrong answer on the quiz map (requirements §3.2): where to look
//! so the kid sees both the country asked about and the one they picked,
//! which may be on the other side of the world.

use super::camera::{
    MIN_FEATURED_SIDE, MapCameraState, MapRect, MapViewport, camera_clamped, camera_fitting,
    camera_points_per_unit,
};

use super::projection::world_width_at;
use super::spin::{
    LonSpan, SpinRing, SpunCamera, land_and_spans, meridian_towards, meridian_wrapped,
    shortest_stretch, spin_copies, twice_area,
};
use super::world::World;

/// A country is clearly on screen when at least this share of the box around
/// its main landmass is, with nothing on top.
const CLEARLY_SHOWN: f64 = 2.0 / 3.0;

#[uniffi::export]
impl World {
    /// Where to look to show both countries of a wrong answer. None: the
    /// `picked` one is already clearly on screen from `from`, so the map
    /// stays still.
    ///
    /// `covered` are the screen rectangles with something on top (the
    /// question card, the zoom buttons). Both countries go in the biggest
    /// open area beside or above them, never closer in than `from`. The world
    /// turns only if its edge runs between the two. So that they fit next to
    /// a card, the world may be smaller and further to one side than a kid
    /// can move it ([`camera_clamped`]).
    pub fn view_of_mistake(
        &self,
        view: MapViewport,
        from: SpunCamera,
        covered: Vec<MapRect>,
        asked: u32,
        picked: u32,
    ) -> Option<SpunCamera> {
        let asked = MainLand::of(self, asked)?;
        let picked = MainLand::of(self, picked)?;
        if clearly_shown(view, from.camera, &covered, picked.bounds(from.meridian)) {
            return None;
        }
        let meridian = meridian_for(&[asked.span, picked.span], from.meridian);
        let both = union(asked.bounds(meridian), picked.bounds(meridian));
        let closest = camera_points_per_unit(view, from.camera);
        let (_, camera) = open_areas(view, &covered)
            .into_iter()
            .map(|area| fitted(view, area, both, closest))
            .max_by(|a, b| a.0.total_cmp(&b.0))?;
        Some(SpunCamera { camera, meridian })
    }
}

/// A country's largest landmass: France without French Guiana.
struct MainLand {
    ring: SpinRing,
    /// How far it reaches, not counting a sliver past the ±180° line.
    span: LonSpan,
}

impl MainLand {
    fn of(world: &World, country: u32) -> Option<Self> {
        let (rings, spans) = land_and_spans(world.countries.get(country as usize)?);
        rings
            .into_iter()
            .zip(spans)
            .max_by(|a, b| twice_area(&a.0.points).total_cmp(&twice_area(&b.0.points)))
            .map(|(ring, span)| MainLand { ring, span })
    }

    /// The box around it on the map centred on `meridian`. Where the map's
    /// edge cuts it, the side showing most of it.
    fn bounds(&self, meridian: f64) -> MapRect {
        let turns = spin_copies(vec![self.ring.span], meridian)
            .first()
            .map_or(0.0, |copy| copy.turns);
        let mut b = MapRect {
            min_x: f64::INFINITY,
            min_y: f64::INFINITY,
            max_x: f64::NEG_INFINITY,
            max_y: f64::NEG_INFINITY,
        };
        for (p, w) in self.ring.points.chunks_exact(2).zip(&self.ring.widths) {
            let y = p[1] as f64;
            let edge = world_width_at(y) / 2.0;
            let x = ((p[0] + turns * w) as f64).max(-edge).min(edge);
            b = union(
                b,
                MapRect {
                    min_x: x,
                    min_y: y,
                    max_x: x,
                    max_y: y,
                },
            );
        }
        b
    }
}

/// `from`, unless the edge of a map centred there runs through the shortest
/// stretch of the globe holding `spans`: then the middle of that stretch,
/// turning the short way round.
fn meridian_for(spans: &[LonSpan], from: f64) -> f64 {
    match shortest_stretch(spans) {
        Some(held) => {
            let long = held.east - held.west;
            let west = meridian_wrapped(held.west - from);
            if west + long <= 180.0 {
                from
            } else {
                meridian_towards(from, held.west + long / 2.0)
            }
        }
        // All the way round (Antarctica): no turn helps.
        None => from,
    }
}

/// Whether [`CLEARLY_SHOWN`] of `land` (map units) is on screen in the open.
/// A tiny country counts by the ring drawn around it.
fn clearly_shown(
    view: MapViewport,
    camera: MapCameraState,
    covered: &[MapRect],
    land: MapRect,
) -> bool {
    let k = camera_points_per_unit(view, camera);
    let screen = view.open_screen();
    let side = |low: f64, high: f64, center: f64, mid: f64| {
        let middle = mid + ((low + high) / 2.0 - center) * k;
        let half = ((high - low) * k).max(MIN_FEATURED_SIDE) / 2.0;
        (middle - half, middle + half)
    };
    let (min_x, max_x) = side(land.min_x, land.max_x, camera.center_x, screen.mid_x());
    let (min_y, max_y) = side(land.min_y, land.max_y, camera.center_y, screen.mid_y());
    let shown = MapRect {
        min_x,
        min_y,
        max_x,
        max_y,
    };
    let on_screen = overlap(shown, screen);
    let hidden: f64 = covered
        .iter()
        .map(|c| area(overlap(on_screen, overlap(*c, screen))))
        .sum();
    area(on_screen) - hidden >= CLEARLY_SHOWN * area(shown)
}

/// The largest rectangles of the screen below the top bar with nothing on
/// top; all of it if there are none. Smallest first.
fn open_areas(view: MapViewport, covered: &[MapRect]) -> Vec<MapRect> {
    let screen = view.open_screen();
    let edges = |low: f64, high: f64, all: Vec<f64>| {
        let inside = all.into_iter().filter(move |v| *v > low && *v < high);
        [low, high].into_iter().chain(inside).collect::<Vec<_>>()
    };
    let xs = edges(
        screen.min_x,
        screen.max_x,
        covered.iter().flat_map(|c| [c.min_x, c.max_x]).collect(),
    );
    let ys = edges(
        screen.min_y,
        screen.max_y,
        covered.iter().flat_map(|c| [c.min_y, c.max_y]).collect(),
    );
    let mut open = Vec::new();
    for &min_x in &xs {
        for &max_x in xs.iter().filter(|x| **x > min_x) {
            for &min_y in &ys {
                for &max_y in ys.iter().filter(|y| **y > min_y) {
                    let rect = MapRect {
                        min_x,
                        min_y,
                        max_x,
                        max_y,
                    };
                    if covered.iter().all(|c| area(overlap(rect, *c)) == 0.0) {
                        open.push(rect);
                    }
                }
            }
        }
    }
    if open.is_empty() {
        open.push(screen);
    }
    open.sort_by(|a, b| area(*a).total_cmp(&area(*b)));
    open
}

/// The camera showing `rect` (map units) in `open`, a part of the screen, as
/// if that were the whole view, and its points per map unit: at most
/// `closest`.
fn fitted(view: MapViewport, open: MapRect, rect: MapRect, closest: f64) -> (f64, MapCameraState) {
    let part = MapViewport {
        width: open.width(),
        height: open.height(),
        top_inset: 0.0,
        world: view.world,
    };
    let mut camera = camera_fitting(part, rect);
    let scale = camera_points_per_unit(part, camera).min(closest);
    camera.zoom *= scale / camera_points_per_unit(part, camera);
    camera.center_x = rect.mid_x();
    camera.center_y = rect.mid_y();
    let camera = camera_clamped(part, camera);
    let scale = camera_points_per_unit(part, camera);
    let screen = view.open_screen();
    let whole = MapCameraState {
        zoom: 1.0,
        ..camera
    };
    (
        scale,
        MapCameraState {
            center_x: camera.center_x - (open.mid_x() - screen.mid_x()) / scale,
            center_y: camera.center_y - (open.mid_y() - screen.mid_y()) / scale,
            zoom: scale / camera_points_per_unit(view, whole),
        },
    )
}

fn union(a: MapRect, b: MapRect) -> MapRect {
    MapRect {
        min_x: a.min_x.min(b.min_x),
        min_y: a.min_y.min(b.min_y),
        max_x: a.max_x.max(b.max_x),
        max_y: a.max_y.max(b.max_y),
    }
}

/// What's in both; no area if they don't meet.
fn overlap(a: MapRect, b: MapRect) -> MapRect {
    let (min_x, min_y) = (a.min_x.max(b.min_x), a.min_y.max(b.min_y));
    MapRect {
        min_x,
        min_y,
        max_x: a.max_x.min(b.max_x).max(min_x),
        max_y: a.max_y.min(b.max_y).max(min_y),
    }
}

fn area(rect: MapRect) -> f64 {
    rect.width() * rect.height()
}

#[cfg(test)]
mod tests {
    use super::super::camera::{MAX_ZOOM, camera_home, camera_panned, camera_zoomed};
    use super::super::projection::{equal_earth, project};
    use super::super::world::{CountryData, encode};
    use super::*;
    use proptest::prelude::*;

    /// A square country `side` degrees across, centred on `lon`, `lat`.
    fn square(lon: f64, lat: f64, side: f64) -> CountryData {
        let half = side / 2.0;
        let ring: Vec<f32> = [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)]
            .iter()
            .flat_map(|(x, y)| {
                let p = project(lon + x * half, lat + y * half);
                [p.x, p.y]
            })
            .collect();
        CountryData {
            id: "AAA".into(),
            iso2: "AA".into(),
            name: "A".into(),
            continent: "A".into(),
            color_group: 1,
            label: (0.0, 0.0),
            coarse: vec![ring.clone()],
            fine: vec![ring],
        }
    }

    fn world(countries: &[(f64, f64, f64)]) -> std::sync::Arc<World> {
        let countries: Vec<_> = countries.iter().map(|&(a, b, c)| square(a, b, c)).collect();
        World::new(encode(&countries)).unwrap()
    }

    fn rect(min_x: f64, min_y: f64, max_x: f64, max_y: f64) -> MapRect {
        MapRect {
            min_x,
            min_y,
            max_x,
            max_y,
        }
    }

    /// An iPad mini with the top bar.
    fn ipad(landscape: bool) -> MapViewport {
        let (x, y) = (equal_earth(180.0, 0.0).0, equal_earth(0.0, 90.0).1.abs());
        let (width, height) = if landscape {
            (1133.0, 744.0)
        } else {
            (744.0, 1133.0)
        };
        MapViewport {
            width,
            height,
            top_inset: 104.0,
            world: rect(-x, -y, x, y),
        }
    }

    /// The zoom buttons, and an answered question's card beside them or on
    /// the other side.
    fn covered(view: MapViewport, leading: bool, tall: f64) -> Vec<MapRect> {
        let bottom = view.height - 40.0;
        let left = if leading { 100.0 } else { view.width - 440.0 };
        vec![
            rect(left, bottom - tall, left + 420.0, bottom),
            rect(0.0, view.height - 312.0, 96.0, view.height),
        ]
    }

    fn looking(view: MapViewport, lon: f64, lat: f64, zoom: f64, meridian: f64) -> SpunCamera {
        let p = project(lon, lat);
        SpunCamera {
            camera: camera_clamped(
                view,
                MapCameraState {
                    center_x: p.x as f64,
                    center_y: p.y as f64,
                    zoom,
                },
            ),
            meridian,
        }
    }

    fn shown(
        w: &World,
        view: MapViewport,
        at: SpunCamera,
        covered: &[MapRect],
        country: u32,
    ) -> bool {
        let land = MainLand::of(w, country).unwrap().bounds(at.meridian);
        clearly_shown(view, at.camera, covered, land)
    }

    fn near(a: f64, b: f64) -> bool {
        (a - b).abs() < 1e-6
    }

    #[test]
    fn the_map_stays_still_when_the_picked_country_is_clearly_on_screen() {
        let w = world(&[(0.0, 0.0, 6.0), (12.0, 0.0, 6.0), (100.0, 0.0, 6.0)]);
        let view = ipad(true);
        let from = looking(view, 6.0, 0.0, 6.0, 0.0);
        assert_eq!(w.view_of_mistake(view, from, vec![], 0, 1), None);
        // The same place with something on top of it, or off the screen.
        let on_top = rect(500.0, 200.0, 1133.0, 700.0);
        assert!(w.view_of_mistake(view, from, vec![on_top], 0, 1).is_some());
        assert!(w.view_of_mistake(view, from, vec![], 0, 2).is_some());
    }

    #[test]
    fn nonsense_countries_leave_the_map_alone() {
        let w = world(&[(0.0, 0.0, 6.0)]);
        let view = ipad(true);
        let from = looking(view, 90.0, 0.0, 6.0, 0.0);
        assert_eq!(w.view_of_mistake(view, from, vec![], 0, 9), None);
        assert_eq!(w.view_of_mistake(view, from, vec![], 9, 0), None);
    }

    #[test]
    fn two_thirds_in_the_open_is_clear_enough() {
        // 1,000 × 1,000 points below a 100-point bar, 100 points per unit.
        let view = MapViewport {
            width: 1000.0,
            height: 1100.0,
            top_inset: 100.0,
            world: rect(-5.0, -5.0, 5.0, 5.0),
        };
        let camera = MapCameraState {
            center_x: 0.0,
            center_y: 0.0,
            zoom: 1.0 / 0.94,
        };
        let clear = |land, covered: &[MapRect]| clearly_shown(view, camera, covered, land);
        // 300 points across: 200 to 500 from the left, 300 to 600 down.
        let land = rect(-3.0, -3.0, 0.0, 0.0);
        assert!(clear(land, &[]));
        let below = |y| rect(0.0, y, 1000.0, 1100.0);
        assert!(clear(land, &[below(501.0)]));
        assert!(!clear(land, &[below(499.0)]));
        let beside = |x| rect(x, 0.0, 1000.0, 1100.0);
        assert!(clear(land, &[beside(401.0)]));
        assert!(!clear(land, &[beside(399.0)]));
        // Two things on top add up; what's elsewhere doesn't count.
        assert!(!clear(
            land,
            &[beside(440.0), rect(0.0, 0.0, 250.0, 1100.0)]
        ));
        assert!(clear(land, &[rect(600.0, 0.0, 1000.0, 1100.0)]));
        // Off the screen, or under the top bar, by more than a third.
        assert!(clear(rect(-5.9, 0.0, -2.9, 3.0), &[]));
        assert!(!clear(rect(-6.1, 0.0, -3.1, 3.0), &[]));
        assert!(!clear(rect(0.0, -6.1, 3.0, -3.1), &[]));
        assert!(!clear(rect(8.0, 0.0, 9.0, 1.0), &[]));
        // A speck counts by its 36-point ring.
        let speck = rect(0.0, 0.0, 0.001, 0.001);
        assert!(clear(speck, &[beside(507.0)]));
        assert!(!clear(speck, &[beside(505.0)]));
    }

    #[test]
    fn open_areas_are_what_the_card_and_buttons_leave() {
        let view = ipad(true);
        assert_eq!(open_areas(view, &[]), vec![rect(0.0, 104.0, 1133.0, 744.0)]);
        let card = rect(700.0, 204.0, 1133.0, 744.0);
        let areas = open_areas(view, &[card]);
        // Beside it, above it, and the corner that's in both.
        assert_eq!(
            areas,
            vec![
                rect(700.0, 104.0, 1133.0, 204.0),
                rect(0.0, 104.0, 700.0, 204.0),
                rect(0.0, 104.0, 1133.0, 204.0),
                rect(0.0, 204.0, 700.0, 744.0),
                rect(0.0, 104.0, 700.0, 744.0),
            ]
        );
        // Everything covered: the whole screen, rather than nowhere.
        let all = rect(-5.0, 0.0, 2000.0, 2000.0);
        assert_eq!(open_areas(view, &[all]), open_areas(view, &[]));
    }

    #[test]
    fn a_neighbour_under_the_card_slides_out_without_zooming() {
        let w = world(&[(0.0, 0.0, 6.0), (16.0, 0.0, 6.0)]);
        let view = ipad(true);
        let from = looking(view, 0.0, 0.0, 5.0, 0.0);
        let card = covered(view, false, 520.0);
        let to = w
            .view_of_mistake(view, from, card.clone(), 0, 1)
            .expect("it was under the card");
        assert!(near(to.camera.zoom, 5.0), "{to:?}");
        assert_eq!(to.meridian, 0.0);
        // Both side by side in the middle of what's between the zoom
        // buttons and the card.
        let k = camera_points_per_unit(view, to.camera);
        let middle = (project(0.0, 0.0).x + project(16.0, 0.0).x) as f64 / 2.0;
        let x = view.width / 2.0 + (middle - to.camera.center_x) * k;
        assert!((x - (96.0 + 693.0) / 2.0).abs() < 1.0, "{x}");
        assert!(to.camera.center_y.abs() < 1e-6);
    }

    #[test]
    fn a_far_pick_zooms_out_only_as_much_as_it_must() {
        let w = world(&[(-20.0, 0.0, 6.0), (40.0, 0.0, 6.0)]);
        let view = ipad(true);
        let from = looking(view, -20.0, 0.0, 10.0, 0.0);
        let to = w.view_of_mistake(view, from, vec![], 0, 1).unwrap();
        // 66 degrees and the usual margin across the whole screen.
        let across = (project(43.0, 0.0).x - project(-23.0, 0.0).x) as f64 * 1.24;
        let k = camera_points_per_unit(view, to.camera);
        assert!((across * k / 1133.0 - 1.0).abs() < 1e-3, "{to:?}");
    }

    #[test]
    fn the_world_turns_only_when_its_edge_is_between_them() {
        let w = world(&[
            (170.0, 0.0, 4.0),
            (-160.0, 0.0, 4.0),
            (120.0, 0.0, 4.0),
            (-30.0, 0.0, 4.0),
        ]);
        let view = ipad(true);
        let turned = |meridian: f64, lon: f64, asked, picked| {
            let from = looking(view, lon, 0.0, 12.0, meridian);
            w.view_of_mistake(view, from, vec![], asked, picked)
                .unwrap()
                .meridian
        };
        // 170°E and 160°W: the middle of the short way, over the line, and
        // the short way round to it from either side.
        assert!((turned(0.0, 120.0, 0, 1) + 175.0).abs() < 1e-3);
        assert!((turned(20.0, 0.0, 0, 1) - 185.0).abs() < 1e-3);
        assert!((turned(-10.0, 0.0, 0, 1) + 175.0).abs() < 1e-3);
        // Already on a map with both on: no turn, whatever its middle is.
        assert_eq!(turned(150.0, -80.0, 0, 1), 150.0);
        assert_eq!(turned(100.0, 0.0, 0, 1), 100.0);
        assert_eq!(turned(0.0, 0.0, 2, 3), 0.0);
        assert_eq!(turned(61.0, 0.0, 2, 3), 61.0);
        // 150° apart, on a map whose edge is at 50°E between them.
        assert!((turned(-130.0, 0.0, 2, 3) - 45.0).abs() < 1e-3);
    }

    #[test]
    fn the_edge_may_touch_a_country_but_not_cut_it() {
        let spans = [
            LonSpan {
                west: 100.0,
                east: 110.0,
            },
            LonSpan {
                west: 170.0,
                east: 180.0,
            },
        ];
        assert_eq!(meridian_for(&spans, 0.0), 0.0);
        assert_eq!(meridian_for(&spans, -1.0), 140.0);
        assert_eq!(meridian_for(&spans, 280.0), 280.0);
        assert_eq!(meridian_for(&spans, 281.0), 140.0);
        // Antarctica, all the way round.
        let round = [LonSpan {
            west: -180.0,
            east: 540.0,
        }];
        assert_eq!(meridian_for(&round, 33.0), 33.0);
    }

    #[test]
    fn only_the_largest_landmass_counts_and_never_past_the_edge() {
        let mut home = square(0.0, 0.0, 10.0);
        home.fine.push(square(-60.0, 0.0, 8.0).fine.remove(0));
        home.fine.insert(0, square(90.0, 0.0, 5.0).fine.remove(0));
        let w = World::new(encode(&[home])).unwrap();
        let land = MainLand::of(&w, 0).unwrap();
        let b = land.bounds(0.0);
        assert!((b.min_x - project(-5.0, 5.0).x as f64).abs() < 0.01);
        assert!((b.max_x - project(5.0, 5.0).x as f64).abs() < 0.01);
        assert!((b.max_y - project(0.0, -5.0).y as f64).abs() < 1e-5);
        assert!((b.min_y - project(0.0, 5.0).y as f64).abs() < 1e-5);
        // Cut by the edge at 178°: the western half is the bigger one.
        let cut = land.bounds(-178.0);
        assert!(
            (cut.max_x - world_width_at(0.0) / 2.0).abs() < 0.02,
            "{cut:?}"
        );
        assert!(cut.min_x > 0.0);
        let cut = land.bounds(178.0);
        assert!(
            (cut.min_x + world_width_at(0.0) / 2.0).abs() < 0.02,
            "{cut:?}"
        );
    }

    /// The first touch after the map has gone beside the card doesn't make
    /// it jump, and it can't go further out.
    #[test]
    fn a_gesture_carries_on_from_beside_the_card() {
        let w = world(&[(-80.0, 40.0, 6.0), (90.0, 0.0, 6.0)]);
        for landscape in [true, false] {
            let view = ipad(landscape);
            let from = looking(view, -80.0, 40.0, 12.0, 0.0);
            let card = covered(view, false, 520.0);
            let to = w.view_of_mistake(view, from, card, 0, 1).unwrap().camera;
            assert_ne!(camera_clamped(view, to), to, "outside the usual limits");
            let still = camera_panned(view, to, 0.0, 0.0);
            assert!(near(still.center_x, to.center_x) && near(still.center_y, to.center_y));
            assert!(near(still.zoom, to.zoom));
            let still = camera_zoomed(view, to, 1.0, 300.0, 300.0);
            assert!(near(still.center_x, to.center_x) && near(still.center_y, to.center_y));
            assert!(near(still.zoom, to.zoom));
            let out = camera_zoomed(view, to, 0.5, 300.0, 300.0);
            assert!(near(out.zoom, to.zoom.min(1.0)));
            // Home again is always possible.
            assert_eq!(camera_clamped(view, camera_home(view)), camera_home(view));
        }
    }

    proptest! {
        /// Wherever the kid was, both countries end up clearly on screen.
        #[test]
        fn both_countries_are_shown(
            asked in (-179.0..179.0f64, -55.0..75.0f64, 0.05..25.0f64),
            picked in (-179.0..179.0f64, -55.0..75.0f64, 0.05..25.0f64),
            meridian in -400.0..400.0f64,
            zoom in 1.0..MAX_ZOOM,
            landscape: bool, leading: bool, tall in 300.0..600.0f64,
        ) {
            let w = world(&[asked, picked]);
            let view = ipad(landscape);
            let covered = covered(view, leading, tall);
            let from = looking(view, asked.0 - meridian, asked.1, zoom, meridian);
            match w.view_of_mistake(view, from, covered.clone(), 0, 1) {
                None => prop_assert!(shown(&w, view, from, &covered, 1)),
                Some(to) => {
                    prop_assert!(!shown(&w, view, from, &covered, 1));
                    prop_assert!(shown(&w, view, to, &covered, 0), "asked {to:?}");
                    prop_assert!(shown(&w, view, to, &covered, 1), "picked {to:?}");
                    prop_assert!(to.camera.zoom <= from.camera.zoom * (1.0 + 1e-9));
                    // Never more than half a turn of the world.
                    prop_assert!((to.meridian - meridian).abs() <= 180.0 + 1e-9);
                }
            }
        }
    }
}
