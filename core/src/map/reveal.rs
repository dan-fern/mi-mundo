//! Showing a wrong answer on the quiz map (requirements §3.2): where to look
//! so the kid sees both the country asked about and the one they picked,
//! which may be on the other side of the world.

use super::camera::{
    MIN_FEATURED_SIDE, MapCameraState, MapRect, MapViewport, camera_clamped, camera_fitting,
    camera_points_per_unit,
};

use super::projection::{MapPoint, world_width_at};
use super::spin::{
    LonSpan, SpinRing, SpunCamera, land_and_spans, meridian_towards, meridian_wrapped,
    shortest_stretch, spin_copies, twice_area,
};
use super::world::World;

/// A country is clearly on screen when at least this share of the box around
/// its main landmass is, with nothing on top.
const CLEARLY_SHOWN: f64 = 2.0 / 3.0;

/// So is one too big for that, if its land fills at least this share of the
/// open map (on an iPad mini, a square about 160 points across) and there's
/// room on it for its name: Russia, to a kid looking at Estonia.
const FILLS_THE_MAP: f64 = 0.05;

/// How far apart the places tried for a name are, in points.
const NAME_STEP: f64 = 16.0;

/// Most places tried for a name along one side of the screen: enough for
/// 4,000 points, so it never cuts a real screen short, only a broken sum.
const MOST_NAME_PLACES: i64 = 256;

#[uniffi::export]
impl World {
    /// Where to look to show both countries of a wrong answer. None: the
    /// `picked` one is already clearly on screen from `from`, so the map
    /// stays still. `name` is the room its name needs, in points.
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
        name: NameSize,
    ) -> Option<SpunCamera> {
        let asked = MainLand::of(self, asked)?;
        let picked = MainLand::of(self, picked)?;
        if clearly_shown(view, from.camera, &covered, picked.bounds(from.meridian))
            || fills_the_map(view, from, &covered, &picked, name)
        {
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

    /// Where on the screen a country's name fits on what shows of its main
    /// landmass, with nothing on top: its middle, for one whose usual place
    /// for the name is off screen or covered. None: nowhere.
    pub fn name_spot(
        &self,
        view: MapViewport,
        at: SpunCamera,
        covered: Vec<MapRect>,
        country: u32,
        name: NameSize,
    ) -> Option<MapPoint> {
        name_on_land(view, at, &covered, &MainLand::of(self, country)?, name)
    }
}

/// The room a name takes on the screen, in points.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct NameSize {
    pub width: f64,
    pub height: f64,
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

    /// Its outline on the map centred on `meridian`. Where the map's edge
    /// cuts it, the side showing most of it.
    fn outline(&self, meridian: f64) -> impl Iterator<Item = (f64, f64)> {
        let turns = spin_copies(vec![self.ring.span], meridian)
            .first()
            .map_or(0.0, |copy| copy.turns);
        let points = self.ring.points.chunks_exact(2).zip(&self.ring.widths);
        points.map(move |(p, w)| {
            let y = p[1] as f64;
            let edge = world_width_at(y) / 2.0;
            (((p[0] + turns * w) as f64).max(-edge).min(edge), y)
        })
    }

    /// The box around [`Self::outline`].
    fn bounds(&self, meridian: f64) -> MapRect {
        let nothing = MapRect {
            min_x: f64::INFINITY,
            min_y: f64::INFINITY,
            max_x: f64::NEG_INFINITY,
            max_y: f64::NEG_INFINITY,
        };
        self.outline(meridian).fold(nothing, |b, (x, y)| MapRect {
            min_x: b.min_x.min(x),
            min_y: b.min_y.min(y),
            max_x: b.max_x.max(x),
            max_y: b.max_y.max(y),
        })
    }

    /// Its outline on the screen, in points.
    fn on_screen(&self, view: MapViewport, at: SpunCamera) -> Vec<(f64, f64)> {
        let k = camera_points_per_unit(view, at.camera);
        let screen = view.open_screen();
        self.outline(at.meridian)
            .map(|(x, y)| {
                (
                    screen.mid_x() + (x - at.camera.center_x) * k,
                    screen.mid_y() + (y - at.camera.center_y) * k,
                )
            })
            .collect()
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

/// Whether `land` is so big on screen that it's plain to see, though most of
/// it may be off the edge ([`FILLS_THE_MAP`]).
fn fills_the_map(
    view: MapViewport,
    at: SpunCamera,
    covered: &[MapRect],
    land: &MainLand,
    name: NameSize,
) -> bool {
    let (land_shown, open) = land_in_the_open(view, at, covered, land);
    land_shown >= FILLS_THE_MAP * open && name_on_land(view, at, covered, land, name).is_some()
}

/// How much of `land`, and of the whole screen below the top bar, has
/// nothing on top, in square points.
fn land_in_the_open(
    view: MapViewport,
    at: SpunCamera,
    covered: &[MapRect],
    land: &MainLand,
) -> (f64, f64) {
    let outline = land.on_screen(view, at);
    let screen = view.open_screen();
    let open = |of: &dyn Fn(MapRect) -> f64| {
        let hidden: f64 = covered.iter().map(|c| of(overlap(*c, screen))).sum();
        of(screen) - hidden
    };
    (open(&|r| area_within(&outline, r)), open(&area))
}

/// The area of the part of `outline` inside `rect`: cut off at one side of
/// it after another.
fn area_within(outline: &[(f64, f64)], rect: MapRect) -> f64 {
    let sides: [(f64, f64, f64); 4] = [
        (1.0, 0.0, rect.min_x),
        (-1.0, 0.0, -rect.max_x),
        (0.0, 1.0, rect.min_y),
        (0.0, -1.0, -rect.max_y),
    ];
    let mut shape = outline.to_vec();
    for (a, b, least) in sides {
        let inside = |p: (f64, f64)| a * p.0 + b * p.1 - least;
        let mut cut = Vec::with_capacity(shape.len());
        for (i, &p) in shape.iter().enumerate() {
            let q = shape[(i + 1) % shape.len()];
            let (dp, dq) = (inside(p), inside(q));
            if dp >= 0.0 {
                cut.push(p);
            }
            if (dp >= 0.0) != (dq >= 0.0) {
                let t = dp / (dp - dq);
                cut.push((p.0 + (q.0 - p.0) * t, p.1 + (q.1 - p.1) * t));
            }
        }
        shape = cut;
    }
    let next = shape.iter().cycle().skip(1);
    let twice: f64 = shape
        .iter()
        .zip(next)
        .map(|(p, q)| p.0 * q.1 - q.0 * p.1)
        .sum();
    twice.abs() / 2.0
}

/// The middle of the places on `land` where `name` fits in the open. They're
/// a grid that moves with the map, so the name does too as the kid drags it.
fn name_on_land(
    view: MapViewport,
    at: SpunCamera,
    covered: &[MapRect],
    land: &MainLand,
    name: NameSize,
) -> Option<MapPoint> {
    let outline = land.on_screen(view, at);
    let screen = view.open_screen();
    let k = camera_points_per_unit(view, at.camera);
    let grid = |low: f64, high: f64, origin: f64| {
        let first = ((low - origin) / NAME_STEP).ceil();
        let count = ((high - origin) / NAME_STEP).floor() - first;
        (0..=(count.max(-1.0) as i64).min(MOST_NAME_PLACES))
            .map(move |i| origin + (first + i as f64) * NAME_STEP)
    };
    let (half_w, half_h) = (name.width / 2.0, name.height / 2.0);
    let origin_x = screen.mid_x() - at.camera.center_x * k;
    let origin_y = screen.mid_y() - at.camera.center_y * k;
    let mut spots = Vec::new();
    for y in grid(screen.min_y + half_h, screen.max_y - half_h, origin_y) {
        let coasts = crossings(&outline, y);
        for x in grid(screen.min_x + half_w, screen.max_x - half_w, origin_x) {
            let on_land = coasts.iter().filter(|c| **c < x).count() % 2 == 1;
            let rect = MapRect {
                min_x: x - half_w,
                min_y: y - half_h,
                max_x: x + half_w,
                max_y: y + half_h,
            };
            if on_land && covered.iter().all(|c| area(overlap(rect, *c)) == 0.0) {
                spots.push((x, y));
            }
        }
    }
    let n = spots.len() as f64;
    let mid_x = spots.iter().map(|s| s.0).sum::<f64>() / n;
    let mid_y = spots.iter().map(|s| s.1).sum::<f64>() / n;
    let off = |s: &(f64, f64)| (s.0 - mid_x).hypot(s.1 - mid_y);
    spots
        .into_iter()
        .min_by(|a, b| off(a).total_cmp(&off(b)))
        .map(|(x, y)| MapPoint {
            x: x as f32,
            y: y as f32,
        })
}

/// Where `outline` crosses the level `y`.
fn crossings(outline: &[(f64, f64)], y: f64) -> Vec<f64> {
    let next = outline.iter().cycle().skip(1);
    outline
        .iter()
        .zip(next)
        .filter(|(p, q)| (p.1 < y) != (q.1 < y))
        .map(|(p, q)| p.0 + (q.0 - p.0) * (y - p.1) / (q.1 - p.1))
        .collect()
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

    const NAME: NameSize = NameSize {
        width: 90.0,
        height: 26.0,
    };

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
        assert_eq!(w.view_of_mistake(view, from, vec![], 0, 1, NAME), None);
        // The same place with something on top of it, or off the screen.
        let on_top = rect(500.0, 200.0, 1133.0, 700.0);
        assert!(
            w.view_of_mistake(view, from, vec![on_top], 0, 1, NAME)
                .is_some()
        );
        assert!(w.view_of_mistake(view, from, vec![], 0, 2, NAME).is_some());
    }

    #[test]
    fn nonsense_countries_leave_the_map_alone() {
        let w = world(&[(0.0, 0.0, 6.0)]);
        let view = ipad(true);
        let from = looking(view, 90.0, 0.0, 6.0, 0.0);
        assert_eq!(w.view_of_mistake(view, from, vec![], 0, 9, NAME), None);
        assert_eq!(w.view_of_mistake(view, from, vec![], 9, 0, NAME), None);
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
            .view_of_mistake(view, from, card.clone(), 0, 1, NAME)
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
        let to = w.view_of_mistake(view, from, vec![], 0, 1, NAME).unwrap();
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
            w.view_of_mistake(view, from, vec![], asked, picked, NAME)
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
            let to = w
                .view_of_mistake(view, from, card, 0, 1, NAME)
                .unwrap()
                .camera;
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

    /// 1,000 × 1,000 points below a 100-point bar, 1,000 points per unit,
    /// looking at the middle of the map.
    fn plain() -> (MapViewport, SpunCamera) {
        let view = MapViewport {
            width: 1000.0,
            height: 1100.0,
            top_inset: 100.0,
            world: rect(-0.5, -0.5, 0.5, 0.5),
        };
        let camera = MapCameraState {
            center_x: 0.0,
            center_y: 0.0,
            zoom: 1.0 / 0.94,
        };
        let at = SpunCamera {
            camera,
            meridian: 0.0,
        };
        (view, at)
    }

    /// Land with straight sides, its corners in tenths of a map unit.
    fn land(corners: &[(f32, f32)]) -> MainLand {
        MainLand {
            ring: SpinRing {
                points: corners
                    .iter()
                    .flat_map(|&(x, y)| [x / 10.0, y / 10.0])
                    .collect(),
                widths: vec![5.0; corners.len()],
                span: LonSpan {
                    west: -1.0,
                    east: 1.0,
                },
            },
            span: LonSpan {
                west: -1.0,
                east: 1.0,
            },
        }
    }

    #[test]
    fn only_land_inside_a_rectangle_counts() {
        let square = [(0.0, 0.0), (10.0, 0.0), (10.0, 10.0), (0.0, 10.0)];
        let within = |a, b, c, d| area_within(&square, rect(a, b, c, d));
        assert!(near(within(-5.0, -5.0, 15.0, 15.0), 100.0));
        assert!(near(within(2.0, -5.0, 15.0, 15.0), 80.0));
        assert!(near(within(-5.0, 3.0, 15.0, 15.0), 70.0));
        assert!(near(within(-5.0, -5.0, 4.0, 15.0), 40.0));
        assert!(near(within(-5.0, -5.0, 15.0, 1.0), 10.0));
        assert!(near(within(2.0, 3.0, 4.0, 7.0), 8.0));
        assert!(near(within(20.0, 0.0, 30.0, 10.0), 0.0));
        // A slope cut part of the way along.
        let triangle = [(0.0, 0.0), (10.0, 0.0), (0.0, 10.0)];
        assert!(near(
            area_within(&triangle, rect(4.0, 0.0, 10.0, 10.0)),
            18.0
        ));
    }

    #[test]
    fn a_level_crosses_a_sloping_coast_where_it_should() {
        let shape = [(2.0, 1.0), (12.0, 6.0), (4.0, 10.0)];
        let at = |y, expected: &[f64]| {
            let mut found = crossings(&shape, y);
            found.sort_by(f64::total_cmp);
            assert_eq!(found.len(), expected.len(), "{y}: {found:?}");
            assert!(
                found.iter().zip(expected).all(|(a, b)| near(*a, *b)),
                "{y}: {found:?}"
            );
        };
        at(4.0, &[2.0 + 2.0 / 3.0, 8.0]);
        at(9.0, &[2.0 + 16.0 / 9.0, 6.0]);
        // Through a corner: in and out once, not twice.
        at(6.0, &[2.0 + 10.0 / 9.0, 12.0]);
        at(0.5, &[]);
        at(11.0, &[]);
    }

    #[test]
    fn a_big_country_is_plain_to_see_by_its_land_in_the_open() {
        let (view, at) = plain();
        let wide = land(&[(-2.0, 0.0), (2.0, 0.0), (2.0, 2.0), (-2.0, 2.0)]);
        // 300 to 700 across, 600 to 800 down.
        let open = |covered: &[MapRect]| land_in_the_open(view, at, covered, &wide);
        let is = |a: (f64, f64), b: (f64, f64)| (a.0 - b.0).abs() < 0.1 && (a.1 - b.1).abs() < 0.1;
        assert!(is(open(&[]), (80_000.0, 1_000_000.0)));
        // Half of it covered, by something partly off the screen.
        let right = rect(500.0, 0.0, 1200.0, 1200.0);
        assert!(is(open(&[right]), (40_000.0, 500_000.0)));
        let fills = |covered: &[MapRect], name| fills_the_map(view, at, covered, &wide, name);
        assert!(fills(&[], NAME));
        // With all below `y` covered, 400 (y - 600) of 1,000 (y - 100) is
        // land: a twentieth at y = 671.
        let below = |y| rect(0.0, y, 1000.0, 1100.0);
        assert!(fills(&[below(673.0)], NAME));
        assert!(!fills(&[below(670.0)], NAME));
        // Plenty of land, but no room for the name.
        let long = NameSize {
            width: 1001.0,
            height: 26.0,
        };
        assert!(!fills(&[], long));
    }

    #[test]
    fn a_name_goes_in_the_middle_of_the_land_that_shows() {
        let (view, at) = plain();
        let big = land(&[(-3.0, -2.0), (25.0, -2.0), (25.0, 2.0), (-3.0, 2.0)]);
        // On screen from 200 to 1,000 across, 400 to 800 down.
        let spot = |covered: &[MapRect]| name_on_land(view, at, covered, &big, NAME);
        let close = |p: Option<MapPoint>, x: f32, y: f32| {
            let p = p.expect("room for it");
            assert!((p.x - x).abs() <= 17.0 && (p.y - y).abs() <= 17.0, "{p:?}");
        };
        close(spot(&[]), 580.0, 600.0);
        // Looking 50 points further right and 100 further down.
        let mut lower = at;
        lower.camera.center_x = 0.05;
        lower.camera.center_y = 0.1;
        close(name_on_land(view, lower, &[], &big, NAME), 555.0, 500.0);
        // The card covers the right: the middle of the rest.
        close(spot(&[rect(500.0, 0.0, 1000.0, 1100.0)]), 330.0, 600.0);
        assert_eq!(spot(&[rect(230.0, 0.0, 1000.0, 1100.0)]), None);
        // Two legs with a gap between: on one of them, not in the gap.
        let legs = land(&[
            (-4.0, -2.0),
            (4.0, -2.0),
            (4.0, 4.0),
            (2.0, 4.0),
            (2.0, -1.9),
            (-2.0, -1.9),
            (-2.0, 4.0),
            (-4.0, 4.0),
        ]);
        let p = name_on_land(view, at, &[], &legs, NAME).expect("room on a leg");
        assert!((p.x - 500.0).abs() > 200.0, "{p:?}");
    }

    /// The only room is in one corner of the screen, just big enough for the
    /// name wherever the grid falls: it's found there, wholly on screen.
    #[test]
    fn a_name_fits_right_up_to_the_edges() {
        let (view, at) = plain();
        let all = land(&[(-20.0, -10.0), (20.0, -10.0), (20.0, 10.0), (-20.0, 10.0)]);
        let (w, h) = (NAME.width + NAME_STEP, NAME.height + NAME_STEP);
        for (x, y) in [(0.0, 0.0), (0.013, -0.006), (-0.21, 0.117)] {
            let mut at = at;
            (at.camera.center_x, at.camera.center_y) = (x, y);
            for left in [0.0, 1000.0 - w] {
                for top in [100.0, 1100.0 - h] {
                    let beside = if left == 0.0 {
                        rect(w, 0.0, 1000.0, 1100.0)
                    } else {
                        rect(0.0, 0.0, left, 1100.0)
                    };
                    let along = if top == 100.0 {
                        rect(0.0, 100.0 + h, 1000.0, 1100.0)
                    } else {
                        rect(0.0, 0.0, 1000.0, top)
                    };
                    let p = name_on_land(view, at, &[beside, along], &all, NAME).expect("room");
                    let (px, py) = (p.x as f64 - left, p.y as f64 - top);
                    let (half_w, half_h) = (NAME.width / 2.0 - 0.01, NAME.height / 2.0 - 0.01);
                    assert!(px >= half_w && px <= w - half_w, "{p:?} {left} {top}");
                    assert!(py >= half_h && py <= h - half_h, "{p:?} {left} {top}");
                }
            }
        }
    }

    /// The limit on places tried leaves a big screen whole, and stops a
    /// broken size from hanging the map.
    #[test]
    fn a_name_is_looked_for_in_only_so_many_places() {
        let (mut view, at) = plain();
        let all = land(&[(-20.0, -20.0), (20.0, -20.0), (20.0, 20.0), (-20.0, 20.0)]);
        (view.width, view.height) = (4000.0, 4100.0);
        let p = name_on_land(view, at, &[], &all, NAME).expect("room");
        assert!(
            (p.x - 2000.0).abs() <= 17.0 && (p.y - 2100.0).abs() <= 17.0,
            "{p:?}"
        );
        (view.width, view.height) = (1e12, 1e12);
        assert!(name_on_land(view, at, &[], &all, NAME).is_some());
    }

    /// Dragging the map takes the name along, rather than making it hop.
    #[test]
    fn a_name_moves_with_the_map() {
        let (view, at) = plain();
        let small = land(&[(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)]);
        let spot = |at| name_on_land(view, at, &[], &small, NAME).unwrap();
        let mut moved = at;
        moved.camera.center_x -= 0.007;
        moved.camera.center_y += 0.005;
        let (a, b) = (spot(at), spot(moved));
        assert!((b.x - a.x - 7.0).abs() < 0.01 && (b.y - a.y + 5.0).abs() < 0.01);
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
            match w.view_of_mistake(view, from, covered.clone(), 0, 1, NAME) {
                None => prop_assert!(
                    shown(&w, view, from, &covered, 1)
                        || w.name_spot(view, from, covered.clone(), 1, NAME).is_some()
                ),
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
