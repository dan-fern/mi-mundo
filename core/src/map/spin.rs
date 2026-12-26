//! Spinning the world map sideways (requirements §3.1, prototype).
//!
//! The map is Equal Earth centred on 0°. Its x is linear in longitude at any
//! latitude, so centring the map on another **meridian** slides each point
//! sideways by `turns × width`: `width` is how wide the whole world is at
//! the point's y ([`world_width_at`]) and `turns` is a fraction of a full
//! turn ([`spin_copies`]). The app keeps each outline point's width and does
//! only that one multiplication per point when it draws a frame.
//!
//! An outline reaching over the new edge is drawn twice, one whole turn
//! apart, and clipped to the edge of the world. Outlines the source data
//! cuts at ±180° are joined up again first ([`spin_rings`]).
//!
//! Meridians are degrees east and may run past ±180 (190 is 170°W), so a
//! spin never has to jump; every function here takes any of them.

use super::camera::{MapCameraState, MapRect, MapViewport, camera_panned, camera_points_per_unit};
use super::projection::{MapPoint, world_width_at};
use super::world::{CountryData, World};

/// Degrees from ±180° at which an outline point counts as on the line where
/// the source data cuts countries (Fiji has corners 0.0008° off it).
const SEAM_SLACK: f64 = 0.002;
/// Two cut ends this far apart (map units down the ±180° line) can still be
/// the same place: the coarse outlines are simplified on each side alone.
const JOIN_SLACK: f64 = 0.005;
/// A country's landmasses at least this share of its largest one decide
/// whether a quiz is split. Fiji's second island counts; the far Aleutians
/// don't make every quiz with the USA one that crosses the Pacific.
const COUNTED_LAND: f64 = 0.05;
/// A country with less than this share of its land past the ±180° line isn't
/// split by it: Russia's tip (0.7%) doesn't turn a quiz about Eastern
/// Europe, Fiji's far islands (3.6%) do turn one about Melanesia.
const SPLIT_LAND: f64 = 0.02;
/// A quiz is only moved when its countries fit in this many degrees (owner
/// decision, Dec 2026). Oceania needs 92, with East Asia 131. Countries only
/// on opposite sides of the Pacific, with none in Oceania, need at least 142
/// (Guatemala and Japan): they're whole on the usual map, so it stays.
const MAX_QUIZ_SPAN: f64 = 140.0;

/// A meridian as −180 ≤ m < 180, give or take rounding; one already in that
/// range comes back exactly. Nonsense (NaN, infinity) is 0.
#[uniffi::export]
pub fn meridian_wrapped(meridian: f64) -> f64 {
    if !meridian.is_finite() {
        return 0.0;
    }
    meridian - 360.0 * (meridian / 360.0 + 0.5).floor()
}

/// `to`, plus whole turns so that it's the short way round from `from`:
/// what an animated spin should end on.
#[uniffi::export]
pub fn meridian_towards(from: f64, to: f64) -> f64 {
    let (from, to) = (
        if from.is_finite() { from } else { 0.0 },
        meridian_wrapped(to),
    );
    to + 360.0 * ((from - to) / 360.0).round()
}

/// The parts of the world with their own button.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum WorldSide {
    Americas,
    EuropeAfrica,
    Asia,
    Pacific,
}

/// The meridian in the middle of the map for each of those buttons.
#[uniffi::export]
pub fn meridian_of_side(side: WorldSide) -> f64 {
    match side {
        WorldSide::Americas => -90.0,
        WorldSide::EuropeAfrica => 20.0,
        WorldSide::Asia => 95.0,
        WorldSide::Pacific => -170.0,
    }
}

/// Which of those parts a turned map faces: the one whose button is the
/// shortest spin away. None on the usual view, which needs no words.
#[uniffi::export]
pub fn side_facing(meridian: f64) -> Option<WorldSide> {
    let m = meridian_wrapped(meridian);
    let away = |side: WorldSide| (meridian_towards(m, meridian_of_side(side)) - m).abs();
    [
        WorldSide::Americas,
        WorldSide::EuropeAfrica,
        WorldSide::Asia,
        WorldSide::Pacific,
    ]
    .into_iter()
    .min_by(|&a, &b| away(a).total_cmp(&away(b)))
    .filter(|_| m != 0.0)
}

/// An outline (or line) that can be drawn around any meridian.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct SpinRing {
    /// Flattened x,y pairs in map coordinates centred on 0°. A joined ring
    /// carries on past the edge of the world.
    pub points: Vec<f32>,
    /// The world's width at each point.
    pub widths: Vec<f32>,
    pub span: LonSpan,
}

/// How far west and east something reaches, in degrees. `east` may be past
/// 180 (Russia: 27 to 190).
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct LonSpan {
    pub west: f64,
    pub east: f64,
}

/// One drawing of `spans[index]`: slide each point by `turns` × its width.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct SpinCopy {
    pub index: u32,
    pub turns: f32,
}

/// Most turns [`spin_copies`] looks past the first. The widest real span,
/// Antarctica's two turns, needs three; a broken one (billions of degrees)
/// mustn't hang the map.
const MOST_TURNS: i64 = 4;

/// Where to draw each outline so the map is centred on `meridian`. Nearly
/// all get one copy; one crossing the map's edge gets two, a turn apart,
/// the more visible first. In `spans` order.
#[uniffi::export]
pub fn spin_copies(spans: Vec<LonSpan>, meridian: f64) -> Vec<SpinCopy> {
    let m = meridian_wrapped(meridian);
    let mut copies = Vec::with_capacity(spans.len() + 8);
    for (index, span) in spans.iter().enumerate() {
        let (west, east) = (span.west - m, span.east - m);
        // Visible share of the copy `k` turns over, in degrees. A line along
        // a meridian has no width, so it counts by being inside at all.
        let seen = |k: f64| (east + 360.0 * k).min(180.0) - (west + 360.0 * k).max(-180.0);
        let first = ((-180.0 - east) / 360.0).ceil();
        let last = ((180.0 - west) / 360.0).floor();
        let more = last - first;
        if !more.is_finite() {
            continue;
        }
        let mut shown: Vec<f64> = (0..=(more.max(-1.0) as i64).min(MOST_TURNS))
            .map(|i| first + i as f64)
            .filter(|&k| seen(k) > 0.0 || span.west == span.east)
            .collect();
        shown.sort_by(|a, b| seen(*b).total_cmp(&seen(*a)));
        // Antarctica goes right round: one copy fills the map on its own,
        // and a second would show where its outline starts and ends.
        if shown.first().is_some_and(|&k| seen(k) >= 360.0) {
            shown.truncate(1);
        }
        copies.extend(shown.iter().map(|k| SpinCopy {
            index: index as u32,
            turns: (k - m / 360.0) as f32,
        }));
    }
    copies
}

/// Where a map point (centred on 0°) is drawn when the map is centred on
/// `meridian`.
#[uniffi::export]
pub fn spin_point(point: MapPoint, meridian: f64) -> MapPoint {
    slide(point, -meridian_wrapped(meridian))
}

/// [`spin_point`] for many points at once (labels, capitals, pins).
#[uniffi::export]
pub fn spin_points(points: Vec<MapPoint>, meridian: f64) -> Vec<MapPoint> {
    points.iter().map(|&p| spin_point(p, meridian)).collect()
}

/// The other way: which map point (centred on 0°) is under a tap on a map
/// centred on `meridian`. None: the tap is off the edge of the world.
#[uniffi::export]
pub fn spin_back(point: MapPoint, meridian: f64) -> Option<MapPoint> {
    let m = meridian_wrapped(meridian);
    let half = world_width_at(point.y as f64) / 2.0;
    if m != 0.0 && !(-half..=half).contains(&(point.x as f64)) {
        return None;
    }
    Some(slide(point, m))
}

/// `point` moved `degrees` east along its latitude, staying on the map.
fn slide(point: MapPoint, degrees: f64) -> MapPoint {
    if degrees == 0.0 {
        return point;
    }
    let width = world_width_at(point.y as f64);
    let turn = point.x as f64 / width + degrees / 360.0;
    MapPoint {
        x: ((turn - turn.round()) * width) as f32,
        y: point.y,
    }
}

/// A camera, and the meridian its map is centred on.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct SpunCamera {
    pub camera: MapCameraState,
    pub meridian: f64,
}

/// Moves the map with a finger dragged by (`dx`, `dy`) points. It pans as
/// far as [`camera_panned`] allows; what's left of a sideways drag spins the
/// world, so the map keeps following the finger. Zoomed out there's nowhere
/// to pan, so all of it spins.
#[uniffi::export]
pub fn spin_panned(
    view: MapViewport,
    camera: MapCameraState,
    meridian: f64,
    dx: f64,
    dy: f64,
) -> SpunCamera {
    let panned = camera_panned(view, camera, dx, dy);
    let wanted = camera.center_x - dx / camera_points_per_unit(view, camera);
    let turn = (wanted - panned.center_x) / world_width_at(panned.center_y);
    let turned = meridian + 360.0 * turn;
    SpunCamera {
        camera: panned,
        meridian: if turned.is_finite() { turned } else { meridian },
    }
}

// ---- joining what the source data cuts at ±180° ----------------------------

/// Closed outlines ready to spin, with the pieces cut at ±180° joined up:
/// Chukotka to the rest of Russia, Fiji's islands to themselves. Antarctica
/// becomes a band two turns long, so any 360° of it can be shown unbroken.
#[uniffi::export]
pub fn spin_rings(rings: Vec<Vec<f32>>) -> Vec<SpinRing> {
    let mut whole = Vec::new();
    let mut chains = Vec::new();
    for ring in &rings {
        let points = to_turns(ring);
        match cut_at_seam(&points) {
            None => whole.push(points),
            Some(cut) => chains.extend(cut),
        }
    }
    whole.extend(join(chains));
    whole
        .into_iter()
        .filter(|ring| ring.len() >= 3)
        .map(|ring| from_turns(&ring))
        .collect()
}

/// Open lines (rivers, the graticule) ready to spin.
#[uniffi::export]
pub fn spin_lines(lines: Vec<Vec<f32>>) -> Vec<SpinRing> {
    lines
        .iter()
        .filter(|line| line.len() >= 4)
        .map(|line| from_turns(&to_turns(line)))
        .collect()
}

/// An outline point by longitude, as a share of a full turn from 0° (±0.5
/// is ±180°).
#[derive(Debug, Clone, Copy, PartialEq)]
struct Turned {
    turn: f64,
    y: f32,
    width: f64,
}

impl Turned {
    fn over(self, turns: f64) -> Self {
        Turned {
            turn: self.turn + turns,
            ..self
        }
    }
    /// −1 on the west side of the cut, 1 on the east side, 0 off it.
    fn side(&self) -> i8 {
        let off = (self.turn.abs() * 360.0 - 180.0).abs();
        if (0.0..=SEAM_SLACK).contains(&off) {
            self.turn.signum() as i8
        } else {
            0
        }
    }
}

fn to_turns(flat: &[f32]) -> Vec<Turned> {
    flat.chunks_exact(2)
        .map(|p| {
            let width = world_width_at(p[1] as f64);
            Turned {
                turn: p[0] as f64 / width,
                y: p[1],
                width,
            }
        })
        .collect()
}

fn from_turns(points: &[Turned]) -> SpinRing {
    let turns = || points.iter().map(|p| p.turn * 360.0);
    SpinRing {
        points: points
            .iter()
            .flat_map(|p| [(p.turn * p.width) as f32, p.y])
            .collect(),
        widths: points.iter().map(|p| p.width as f32).collect(),
        span: LonSpan {
            west: turns().fold(f64::INFINITY, f64::min),
            east: turns().fold(f64::NEG_INFINITY, f64::max),
        },
    }
}

/// The ring without its edges along ±180°, as open chains that each start
/// and end on that line. None if no edge runs along it.
fn cut_at_seam(ring: &[Turned]) -> Option<Vec<Vec<Turned>>> {
    let mut ring = ring.to_vec();
    if ring.first() == ring.last() {
        ring.pop();
    }
    let n = ring.len();
    let on_seam = |i: usize| {
        let (a, b) = (ring[i % n].side(), ring[(i + 1) % n].side());
        a != 0 && a == b
    };
    // Start just after a cut edge, so no chain wraps past the end.
    let start = (0..n).find(|&i| on_seam(i))? + 1;
    let mut chains = Vec::new();
    let mut chain = vec![ring[start % n]];
    for i in start..start + n {
        if on_seam(i) {
            if chain.len() > 1 {
                chains.push(std::mem::take(&mut chain));
            }
            chain.clear();
        }
        chain.push(ring[(i + 1) % n]);
    }
    Some(chains)
}

/// Rings made of cut chains: each one's end is followed by the chain that
/// starts at the same place on the other side of ±180°.
fn join(chains: Vec<Vec<Turned>>) -> Vec<Vec<Turned>> {
    let ends = |c: &[Turned]| (c[0].side(), c[c.len() - 1].side());
    let mut rings = Vec::new();
    // All the way round (Antarctica): the coast one way, the bottom of the
    // map back. Two turns of each make a band.
    let (across, mut loose): (Vec<_>, Vec<_>) =
        chains.into_iter().partition(|c| ends(c).0 != ends(c).1);
    let (east, west): (Vec<_>, Vec<_>) = across.into_iter().partition(|c| ends(c).0 == -1);
    for (there, back) in east.into_iter().zip(west) {
        let turned = |c: &[Turned]| c.iter().map(|p| p.over(1.0)).collect::<Vec<_>>();
        rings.push([there.clone(), turned(&there), turned(&back), back].concat());
    }
    // The rest: put the western pieces on past the eastern edge.
    for chain in &mut loose {
        if chain[0].side() == -1 {
            chain.iter_mut().for_each(|p| *p = p.over(1.0));
        }
    }
    while let Some(mut ring) = loose.pop() {
        loop {
            let end = ring[ring.len() - 1];
            // Its own start, or the start of a piece across the line.
            let gap = |start: &Turned| (start.y - end.y).abs() as f64;
            let next = (0..loose.len())
                .filter(|&i| gap(&loose[i][0]) <= JOIN_SLACK)
                .min_by(|&a, &b| gap(&loose[a][0]).total_cmp(&gap(&loose[b][0])));
            match next {
                Some(i) if gap(&loose[i][0]) < gap(&ring[0]) => ring.extend(loose.swap_remove(i)),
                _ => break,
            }
        }
        rings.push(ring);
    }
    rings
}

// ---- quizzes ----------------------------------------------------------------

/// Where to look for a quiz whose countries the map's edge would split.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct QuizSpin {
    pub meridian: f64,
    /// Around the countries' landmasses, on the map centred there.
    pub rect: MapRect,
}

/// The meridian that shows `spans` together, if the usual map's edge (180°)
/// runs through them; None keeps the usual view. "Together" is the shortest
/// stretch of the globe holding them all, so Samoa and Fiji are split even
/// though neither country alone would be.
pub fn quiz_meridian(spans: &[LonSpan]) -> Option<f64> {
    let held = shortest_stretch(spans)?;
    let split = !(held.west..=180.0 + SEAM_SLACK).contains(&held.east);
    (split && held.east - held.west <= MAX_QUIZ_SPAN)
        .then(|| meridian_wrapped((held.west + held.east) / 2.0))
}

/// The shortest stretch of the globe holding all of `spans`, starting from
/// −180 ≤ west < 180. None: they go all the way round, or there are none.
pub(super) fn shortest_stretch(spans: &[LonSpan]) -> Option<LonSpan> {
    let mut spans: Vec<LonSpan> = spans
        .iter()
        .map(|s| {
            let west = meridian_wrapped(s.west);
            LonSpan {
                west,
                east: west + (s.east - s.west),
            }
        })
        .collect();
    spans.sort_by(|a, b| a.west.total_cmp(&b.west));
    let first = *spans.first()?;
    // The widest gap between them, going round once; the rest holds them.
    let mut reach = first.east;
    let mut gap = 0.0;
    let mut held = None;
    let again = LonSpan {
        west: first.west + 360.0,
        ..first
    };
    for s in spans[1..].iter().chain([&again]) {
        // Of two equal gaps the last wins: it's the usual view's edge.
        if s.west - reach >= gap {
            gap = s.west - reach;
            held = Some(LonSpan {
                west: s.west,
                east: reach + 360.0,
            });
        }
        reach = reach.max(s.east);
    }
    // None: they go all the way round.
    let held = held?;
    let west = meridian_wrapped(held.west);
    Some(LonSpan {
        west,
        east: west + (held.east - held.west),
    })
}

/// A country's landmasses that count ([`COUNTED_LAND`]), and how far each
/// reaches, leaving out a sliver past the ±180° line ([`SPLIT_LAND`]).
pub(super) fn land_and_spans(country: &CountryData) -> (Vec<SpinRing>, Vec<LonSpan>) {
    let rings = spin_rings(country.fine.clone());
    let whole = share_past_the_line(&rings) >= SPLIT_LAND;
    let land = main_land(rings);
    let spans = land
        .iter()
        .map(|ring| LonSpan {
            west: ring.span.west,
            east: if whole {
                ring.span.east
            } else {
                ring.span.east.min(180.0)
            },
        })
        .collect();
    (land, spans)
}

#[uniffi::export]
impl World {
    /// Where to look for a quiz about these countries ([`quiz_meridian`]).
    /// None: the usual view shows them unsplit, so leave the map alone.
    pub fn quiz_spin(&self, countries: Vec<u32>) -> Option<QuizSpin> {
        let mut land = Vec::new();
        let mut spans = Vec::new();
        for country in countries
            .iter()
            .filter_map(|&i| self.countries.get(i as usize))
        {
            let (rings, reach) = land_and_spans(country);
            land.extend(rings);
            spans.extend(reach);
        }
        let meridian = quiz_meridian(&spans)?;
        let mut rect = MapRect {
            min_x: f64::INFINITY,
            min_y: f64::INFINITY,
            max_x: f64::NEG_INFINITY,
            max_y: f64::NEG_INFINITY,
        };
        for copy in spin_copies(land.iter().map(|r| r.span).collect(), meridian) {
            let ring = &land[copy.index as usize];
            for (p, w) in ring.points.chunks_exact(2).zip(&ring.widths) {
                let (x, y) = ((p[0] + copy.turns * w) as f64, p[1] as f64);
                rect.min_x = rect.min_x.min(x);
                rect.max_x = rect.max_x.max(x);
                rect.min_y = rect.min_y.min(y);
                rect.max_y = rect.max_y.max(y);
            }
        }
        Some(QuizSpin { meridian, rect })
    }

    /// [`World::country_at`] on a map centred on `meridian`. A fingertip
    /// near the ±180° line also reaches what's just across it.
    pub fn country_at_spun(&self, x: f32, y: f32, meridian: f64, tolerance: f32) -> Option<u32> {
        let at = spin_back(MapPoint { x, y }, meridian)?;
        let across = at.x - world_width_at(y as f64).copysign(at.x as f64) as f32;
        self.country_at(at.x, at.y, tolerance).or_else(|| {
            (meridian_wrapped(meridian) != 0.0)
                .then(|| self.country_at(across, at.y, tolerance))
                .flatten()
        })
    }
}

/// The landmasses that count ([`COUNTED_LAND`]).
fn main_land(rings: Vec<SpinRing>) -> Vec<SpinRing> {
    let areas: Vec<f64> = rings.iter().map(|r| twice_area(&r.points)).collect();
    let largest = areas.iter().copied().fold(0.0, f64::max);
    rings
        .into_iter()
        .zip(areas)
        .filter(|(_, a)| *a >= largest * COUNTED_LAND)
        .map(|(ring, _)| ring)
        .collect()
}

/// How much of a country at the ±180° line is on its far (American) side.
fn share_past_the_line(rings: &[SpinRing]) -> f64 {
    let (mut past, mut all) = (0.0, 0.0);
    for ring in rings {
        let land = twice_area(&ring.points);
        all += land;
        past += if ring.span.east < 0.0 {
            land
        } else {
            // Slide everything short of the line onto it: only what's past
            // it still has any area.
            let beyond: Vec<f32> = ring
                .points
                .chunks_exact(2)
                .zip(&ring.widths)
                .flat_map(|(p, w)| [(p[0] - w / 2.0).max(0.0), p[1]])
                .collect();
            twice_area(&beyond)
        };
    }
    past / all
}

/// Twice an outline's area: areas are only ever compared with each other.
pub(super) fn twice_area(flat: &[f32]) -> f64 {
    let n = flat.len() / 2;
    let at = |i: usize| (flat[2 * (i % n)] as f64, flat[2 * (i % n) + 1] as f64);
    let sum: f64 = (0..n)
        .map(|i| {
            let ((x0, y0), (x1, y1)) = (at(i), at(i + 1));
            x0 * y1 - x1 * y0
        })
        .sum();
    sum.abs()
}

#[cfg(test)]
mod tests {
    use super::super::projection::{equal_earth, project};
    use super::*;
    use proptest::prelude::*;

    fn at(lon: f64, lat: f64) -> MapPoint {
        project(lon, lat)
    }

    fn near(a: MapPoint, b: MapPoint) -> bool {
        (a.x - b.x).abs() < 1e-5 && a.y == b.y
    }

    fn span(west: f64, east: f64) -> LonSpan {
        LonSpan { west, east }
    }

    /// A closed ring through these lon/lat corners.
    fn ring(corners: &[(f64, f64)]) -> Vec<f32> {
        corners
            .iter()
            .chain(&corners[..1])
            .flat_map(|&(lon, lat)| [at(lon, lat).x, at(lon, lat).y])
            .collect()
    }

    fn copies(west: f64, east: f64, meridian: f64) -> Vec<f64> {
        spin_copies(vec![span(west, east)], meridian)
            .iter()
            .map(|c| c.turns as f64 * 360.0)
            .collect()
    }

    fn assert_degrees(got: &[f64], want: &[f64]) {
        assert_eq!(got.len(), want.len(), "{got:?} vs {want:?}");
        for (g, w) in got.iter().zip(want) {
            assert!((g - w).abs() < 1e-3, "{got:?} vs {want:?}");
        }
    }

    #[test]
    fn a_broken_span_is_given_only_so_many_turns() {
        // A whole turn of land still gets both its copies.
        assert_degrees(&copies(-180.0, 180.0, 90.0), &[-90.0, 270.0]);
        // The widest real span, Antarctica's two turns, gets its one.
        assert_degrees(&copies(-180.0, 540.0, 0.0), &[-360.0]);
        // Billions of turns: it returns, rather than trying each one.
        assert!(copies(-1e12, 1e12, 0.0).len() <= MOST_TURNS as usize + 1);
    }

    fn view() -> MapViewport {
        let (x, y) = (equal_earth(180.0, 0.0).0, -equal_earth(0.0, 90.0).1);
        MapViewport {
            width: 1133.0,
            height: 744.0,
            top_inset: 90.0,
            world: MapRect {
                min_x: -x,
                min_y: -y,
                max_x: x,
                max_y: y,
            },
        }
    }

    fn camera(x: f64, zoom: f64) -> MapCameraState {
        MapCameraState {
            center_x: x,
            center_y: 0.0,
            zoom,
        }
    }

    #[test]
    fn meridians_wrap_and_nonsense_is_the_usual_view() {
        for (m, want) in [
            (0.0, 0.0),
            (190.0, -170.0),
            (180.0, -180.0),
            (-180.0, -180.0),
            (-190.0, 170.0),
            (720.0, 0.0),
            (-1e-20, -1e-20),
            (179.9, 179.9),
            (f64::NAN, 0.0),
            (f64::INFINITY, 0.0),
        ] {
            assert_eq!(meridian_wrapped(m), want, "{m}");
        }
    }

    #[test]
    fn an_animated_spin_goes_the_short_way_round() {
        assert_eq!(meridian_towards(170.0, -170.0), 190.0);
        assert_eq!(meridian_towards(-170.0, 170.0), -190.0);
        assert_eq!(meridian_towards(350.3, 0.0), 360.0);
        assert_eq!(meridian_towards(10.0, 95.0), 95.0);
        assert_eq!(meridian_towards(f64::NAN, 95.0), 95.0);
    }

    #[test]
    fn each_button_centres_its_part_of_the_world() {
        // A place in the middle of each part is near the middle of the map.
        for (side, lon) in [
            (WorldSide::Americas, -80.0),
            (WorldSide::EuropeAfrica, 15.0),
            (WorldSide::Asia, 100.0),
            (WorldSide::Pacific, -165.0),
        ] {
            let shown = spin_point(at(lon, 0.0), meridian_of_side(side));
            assert!(shown.x.abs() < 0.2, "{side:?}: {}", shown.x);
        }
    }

    #[test]
    fn a_turned_map_faces_the_side_nearest_its_middle() {
        use WorldSide::*;
        for (m, side) in [
            (-90.0, Americas),
            (20.0, EuropeAfrica),
            (95.0, Asia),
            (-170.0, Pacific),
            // Either side of each halfway line, and past ±180.
            (-129.0, Americas),
            (-36.0, Americas),
            (-34.0, EuropeAfrica),
            (57.0, EuropeAfrica),
            (58.0, Asia),
            (142.0, Asia),
            (143.0, Pacific),
            (-131.0, Pacific),
            (190.0, Pacific),
            (455.0, Asia),
        ] {
            assert_eq!(side_facing(m), Some(side), "{m}");
        }
        for usual in [0.0, 360.0, -360.0, f64::NAN] {
            assert_eq!(side_facing(usual), None, "{usual}");
        }
    }

    #[test]
    fn spinning_centres_the_meridian() {
        for lat in [-60.0, 0.0, 45.0] {
            assert!(near(spin_point(at(-170.0, lat), 190.0), at(0.0, lat)));
            assert!(near(spin_point(at(170.0, lat), -170.0), at(-20.0, lat)));
            assert!(near(
                spin_back(at(-20.0, lat), -170.0).unwrap(),
                at(170.0, lat)
            ));
        }
        let both = spin_points(vec![at(10.0, 5.0), at(20.0, 5.0)], 10.0);
        assert!(near(both[0], at(0.0, 5.0)) && near(both[1], at(10.0, 5.0)));
    }

    #[test]
    fn a_tap_off_the_edge_of_the_spun_world_is_nowhere() {
        // Inside the box around the world, but in the corner outside it.
        let corner = MapPoint { x: 2.6, y: -1.2 };
        assert_eq!(spin_back(corner, 90.0), None);
        // The usual map treats it as it always has.
        assert_eq!(spin_back(corner, 0.0), Some(corner));
    }

    #[test]
    fn an_outline_is_drawn_once_unless_the_edge_crosses_it() {
        assert_degrees(&copies(10.0, 20.0, 0.0), &[0.0]);
        assert_degrees(&copies(10.0, 20.0, 170.0), &[-170.0]);
        // The edge is at 14°: the larger part (14 to 20) first.
        assert_degrees(&copies(10.0, 20.0, -166.0), &[-194.0, 166.0]);
        // Russia, past 180°, on the usual map: both edges.
        assert_degrees(&copies(27.0, 190.0, 0.0), &[0.0, -360.0]);
        assert_degrees(&copies(27.0, 190.0, 100.0), &[-100.0]);
        // Touching the edge from inside isn't crossing it.
        assert_degrees(&copies(-180.0, -170.0, 0.0), &[0.0]);
        // A line along a meridian has no width but still draws.
        assert_degrees(&copies(30.0, 30.0, 90.0), &[-90.0]);
        for nonsense in [(f64::NAN, 1.0), (1.0, f64::NAN), (f64::NEG_INFINITY, 1.0)] {
            assert!(copies(nonsense.0, nonsense.1, 0.0).is_empty());
        }
    }

    #[test]
    fn copies_say_which_outline_they_are() {
        let got = spin_copies(vec![span(0.0, 5.0), span(90.0, 100.0)], 0.0);
        assert_eq!(got.iter().map(|c| c.index).collect::<Vec<_>>(), [0, 1]);
    }

    #[test]
    fn pieces_cut_at_the_line_join_into_one_ring() {
        // One island cut in two, with a stray point down each cut side.
        let east = ring(&[
            (175.0, 10.0),
            (180.0, 10.0),
            (180.0, 5.0),
            (180.0, 0.0),
            (175.0, 0.0),
        ]);
        let west = ring(&[
            (-180.0, 0.0),
            (-180.0, 7.0),
            (-180.0, 10.0),
            (-170.0, 10.0),
            (-170.0, 0.0),
        ]);
        let other = ring(&[(20.0, 0.0), (25.0, 0.0), (25.0, 5.0)]);
        for rings in [
            vec![east.clone(), other.clone(), west.clone()],
            vec![west, east, other],
        ] {
            let joined = spin_rings(rings);
            assert_eq!(joined.len(), 2);
            let island = &joined[1];
            assert!((island.span.west - 175.0).abs() < 1e-3);
            assert!((island.span.east - 190.0).abs() < 1e-3);
            // The cut's stray points are gone and nothing runs along it.
            assert!(
                island
                    .points
                    .chunks_exact(2)
                    .all(|p| p[1] != at(0.0, 5.0).y && p[1] != at(0.0, 7.0).y)
            );
            // Same land: 15° by 10°, however the corners are joined.
            let whole = twice_area(&ring(&[(0.0, 0.0), (15.0, 0.0), (15.0, 10.0), (0.0, 10.0)]));
            assert!((twice_area(&island.points) - whole).abs() < 1e-4);
        }
    }

    /// The coarse outlines are simplified on each side alone, so the two
    /// halves can end at slightly different places on the line.
    #[test]
    fn halves_that_do_not_quite_meet_join_without_the_points_between() {
        let east = ring(&[(180.0, 0.0), (175.0, 0.0), (175.0, 10.0), (180.0, 9.9)]);
        let west = ring(&[
            (-180.0, 0.0),
            (-180.0, 9.9),
            (-180.0, 10.0),
            (-170.0, 10.0),
            (-170.0, 0.0),
        ]);
        for rings in [vec![east.clone(), west.clone()], vec![west, east]] {
            let joined = spin_rings(rings);
            assert_eq!(joined.len(), 1);
            // Four corners from each half, not the west's (-180, 9.9).
            assert_eq!(joined[0].widths.len(), 8);
        }
    }

    /// An islet's own two ends, 0.1° apart, are nearer than (or as near as)
    /// the island across the line.
    #[test]
    fn a_piece_closes_on_itself_before_a_neighbour() {
        let islet = ring(&[(180.0, 5.0), (179.0, 5.0), (179.0, 5.1), (180.0, 5.1)]);
        for start in [5.25, 5.0] {
            let island = ring(&[
                (-180.0, start),
                (-179.0, start),
                (-179.0, 9.0),
                (-180.0, 9.0),
            ]);
            let got = spin_rings(vec![island, islet.clone()]);
            assert_eq!(got.len(), 2, "{start}");
        }
    }

    #[test]
    fn an_edge_just_short_of_the_line_is_no_cut() {
        let east = ring(&[(175.0, 10.0), (179.9, 10.0), (179.9, 0.0), (175.0, 0.0)]);
        let west = ring(&[(-179.9, 0.0), (-179.9, 10.0), (-170.0, 10.0)]);
        assert_eq!(spin_rings(vec![east, west]).len(), 2);
    }

    #[test]
    fn a_piece_with_no_other_half_stays_a_closed_ring() {
        let lone = ring(&[(175.0, 10.0), (180.0, 10.0), (180.0, 0.0), (175.0, 0.0)]);
        let far = ring(&[
            (-180.0, 40.0),
            (-170.0, 40.0),
            (-170.0, 30.0),
            (-180.0, 30.0),
        ]);
        let rings = spin_rings(vec![lone.clone(), far]);
        assert_eq!(rings.len(), 2);
        assert!(
            rings
                .iter()
                .any(|r| (twice_area(&r.points) - twice_area(&lone)).abs() < 1e-5)
        );
    }

    #[test]
    fn a_ring_that_only_touches_the_line_is_left_alone() {
        let tip = ring(&[(175.0, 10.0), (180.0, 5.0), (175.0, 0.0)]);
        let got = spin_rings(vec![tip.clone()]);
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].points.len(), tip.len());
        // Even when it starts and ends there: it stays on its own side.
        let west = ring(&[(-180.0, 5.0), (-175.0, 0.0), (-175.0, 10.0)]);
        let got = spin_rings(vec![west]);
        assert!((got[0].span.west + 180.0).abs() < 1e-3);
    }

    #[test]
    fn antarctica_becomes_a_band_that_covers_any_view() {
        let band = ring(&[
            (180.0, -80.0),
            (180.0, -90.0),
            (-180.0, -90.0),
            (-180.0, -80.0),
            (0.0, -70.0),
        ]);
        let got = spin_rings(vec![band]);
        assert_eq!(got.len(), 1);
        assert!((got[0].span.west + 180.0).abs() < 1e-3);
        assert!((got[0].span.east - 540.0).abs() < 1e-3);
        // One line there and back: no step is longer than the bottom edge
        // of the map, which goes right round.
        let turn = |i: usize| (got[0].points[2 * i] / got[0].widths[i]) as f64;
        let n = got[0].widths.len();
        assert!((0..n).all(|i| (turn((i + 1) % n) - turn(i)).abs() < 1.001));
        for m in [-180.0, -100.0, 0.0, 77.0, 179.0] {
            assert_eq!(spin_copies(vec![got[0].span], m).len(), 1, "{m}");
        }
    }

    #[test]
    fn lines_keep_their_points() {
        let line = vec![
            at(0.0, 0.0).x,
            at(0.0, 0.0).y,
            at(10.0, 20.0).x,
            at(10.0, 20.0).y,
        ];
        let got = spin_lines(vec![line.clone(), vec![1.0, 1.0]]);
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].points, line);
        assert!((got[0].widths[1] as f64 - world_width_at(line[3] as f64)).abs() < 1e-6);
    }

    #[test]
    fn a_drag_spins_when_the_whole_world_is_showing() {
        let k = camera_points_per_unit(view(), camera(0.0, 1.0));
        let got = spin_panned(view(), camera(0.0, 1.0), 10.0, 50.0, 0.0);
        assert_eq!(got.camera, camera(0.0, 1.0));
        // The equator follows the finger: dragging right shows the west.
        let want = 10.0 - 50.0 / k / world_width_at(0.0) * 360.0;
        assert!((got.meridian - want).abs() < 1e-9);
    }

    #[test]
    fn zoomed_in_a_drag_pans_first_and_spins_past_the_edge() {
        let v = view();
        let small = spin_panned(v, camera(0.0, 6.0), 10.0, -30.0, 5.0);
        assert_eq!(small.meridian, 10.0);
        assert_eq!(small.camera, camera_panned(v, camera(0.0, 6.0), -30.0, 5.0));
        let edge = camera_panned(v, camera(0.0, 6.0), -1e6, 0.0);
        let k = camera_points_per_unit(v, edge);
        let past = spin_panned(v, edge, 10.0, -30.0, 0.0);
        assert_eq!(past.camera, edge);
        let want = 10.0 + 30.0 / k / world_width_at(0.0) * 360.0;
        assert!((past.meridian - want).abs() < 1e-6, "{}", past.meridian);
    }

    #[test]
    fn a_nonsense_drag_leaves_the_meridian() {
        let got = spin_panned(view(), camera(0.0, 1.0), 10.0, f64::NAN, 0.0);
        assert_eq!(got.meridian, 10.0);
    }

    #[test]
    fn a_quiz_moves_only_when_the_edge_splits_it() {
        // Fiji's islands reach over the line; Tonga is on the far side.
        assert_eq!(quiz_meridian(&[span(177.0, 181.0)]), Some(179.0));
        assert_eq!(
            quiz_meridian(&[span(-176.0, -174.0), span(166.0, 178.0)]),
            Some(176.0)
        );
        // On one side, or touching the edge: left alone.
        assert_eq!(
            quiz_meridian(&[span(113.0, 153.0), span(166.0, 178.0)]),
            None
        );
        assert_eq!(quiz_meridian(&[span(170.0, 180.0)]), None);
        assert_eq!(quiz_meridian(&[span(-10.0, 5.0), span(2.0, 30.0)]), None);
        assert_eq!(quiz_meridian(&[]), None);
        // Exactly opposite each other: as wide either way, so left alone.
        assert_eq!(quiz_meridian(&[span(-90.0, -90.0), span(90.0, 90.0)]), None);
        // All the way round.
        assert_eq!(quiz_meridian(&[span(-180.0, 180.0)]), None);
        // Up to 140° together, and no more.
        assert_eq!(
            quiz_meridian(&[span(100.0, 110.0), span(230.0, 240.0)]),
            Some(170.0)
        );
        assert_eq!(
            quiz_meridian(&[span(100.0, 110.0), span(185.0, 190.0), span(236.0, 241.0)]),
            None
        );
    }

    #[test]
    fn a_wide_country_hides_the_gaps_inside_it() {
        // The second starts and ends inside the first.
        assert_eq!(
            quiz_meridian(&[span(100.0, 190.0), span(120.0, 125.0), span(192.0, 200.0)]),
            Some(150.0)
        );
    }

    fn plain(id: &str, fine: Vec<Vec<f32>>) -> crate::map::CountryData {
        crate::map::CountryData {
            id: id.into(),
            iso2: id[..2].into(),
            name: id.into(),
            continent: "Oceania".into(),
            color_group: 1,
            label: (0.0, 0.0),
            coarse: fine.clone(),
            fine,
        }
    }

    #[test]
    fn a_split_quiz_is_framed_around_its_main_land() {
        let world = World::new(crate::map::world::encode(&[
            plain(
                "TWO",
                vec![
                    ring(&[(170.0, 10.0), (180.0, 10.0), (180.0, 0.0), (170.0, 0.0)]),
                    ring(&[(-180.0, 0.0), (-180.0, 10.0), (-170.0, 10.0), (-170.0, 0.0)]),
                    // A speck far away doesn't count.
                    ring(&[(100.0, 10.0), (101.0, 10.0), (101.0, 9.0)]),
                ],
            ),
            plain("ONE", vec![ring(&[(10.0, 0.0), (20.0, 0.0), (20.0, 10.0)])]),
        ]))
        .unwrap();
        let spin = world.quiz_spin(vec![0]).unwrap();
        assert!((meridian_wrapped(spin.meridian - 180.0)).abs() < 1e-3);
        let (w, n) = (at(-10.0, 0.0).x as f64, at(0.0, 10.0).y as f64);
        assert!((spin.rect.min_x - w).abs() < 1e-4 && (spin.rect.max_x + w).abs() < 1e-4);
        assert!((spin.rect.min_y - n).abs() < 1e-6 && spin.rect.max_y.abs() < 1e-6);
        assert_eq!(world.quiz_spin(vec![1, 99]), None);
    }

    #[test]
    fn a_sliver_past_the_line_does_not_split_a_country() {
        // A 10° tall country 50° wide, ending this far past the line.
        let reaching = |past: f64| {
            let world = World::new(crate::map::world::encode(&[plain(
                "TIP",
                vec![
                    ring(&[
                        (130.0 + past, 10.0),
                        (180.0, 10.0),
                        (180.0, 0.0),
                        (130.0 + past, 0.0),
                    ]),
                    ring(&[
                        (-180.0, 0.0),
                        (-180.0, 10.0),
                        (past - 180.0, 10.0),
                        (past - 180.0, 0.0),
                    ]),
                ],
            )]))
            .unwrap();
            world.quiz_spin(vec![0])
        };
        assert_eq!(reaching(0.9), None, "1.8% of its land");
        assert!(reaching(1.1).is_some(), "2.2% of its land");
    }

    #[test]
    fn land_wholly_across_the_line_counts_as_past_it() {
        let rings = spin_rings(vec![
            ring(&[(170.0, 10.0), (179.0, 10.0), (179.0, 0.0), (170.0, 0.0)]),
            ring(&[(-179.0, 0.0), (-179.0, 10.0), (-178.0, 10.0), (-178.0, 0.0)]),
        ]);
        assert!((share_past_the_line(&rings) - 0.1).abs() < 1e-3);
        // Up to 0° is still the near side.
        let near = ring(&[(-10.0, 0.0), (-10.0, 10.0), (0.0, 10.0), (0.0, 0.0)]);
        assert_eq!(share_past_the_line(&spin_rings(vec![near])), 0.0);
    }

    #[test]
    fn a_fingertip_reaches_across_the_line_only_on_a_spun_map() {
        let world = World::new(crate::map::world::encode(&[plain(
            "ISL",
            vec![ring(&[(179.0, 1.0), (179.9, 1.0), (179.9, 0.0)])],
        )]))
        .unwrap();
        let sea = at(-179.8, 0.5);
        assert_eq!(world.country_at_spun(sea.x, sea.y, 0.0, 0.05), None);
        for m in [90.0, 180.0, -120.0] {
            let shown = spin_point(sea, m);
            assert_eq!(
                world.country_at_spun(shown.x, shown.y, m, 0.05),
                Some(0),
                "{m}"
            );
            assert_eq!(world.country_at_spun(shown.x, shown.y, m, 0.0), None, "{m}");
        }
    }

    proptest! {
        #[test]
        fn width_undoes_the_projection(lat in -90.0f64..90.0) {
            let (half, y) = equal_earth(180.0, lat);
            prop_assert!((world_width_at(y) - 2.0 * half).abs() < 1e-9);
        }

        #[test]
        fn no_spin_changes_nothing(lon in -180.0f64..180.0, lat in -90.0f64..90.0) {
            let p = at(lon, lat);
            for m in [0.0, 360.0, -720.0] {
                prop_assert_eq!(spin_point(p, m), p);
                prop_assert_eq!(spin_back(p, m), Some(p));
            }
        }

        #[test]
        fn there_and_back_is_the_same_point(
            lon in -179.9f64..179.9, lat in -89.0f64..89.0, m in -720.0f64..720.0,
        ) {
            let p = at(lon, lat);
            let shown = spin_point(p, m);
            // Off the map only by rounding, exactly at its edge.
            prop_assume!((shown.x as f64).abs() < world_width_at(shown.y as f64) / 2.0 - 1e-6);
            prop_assert!(near(spin_back(shown, m).unwrap(), p));
        }

        #[test]
        fn a_whole_turn_comes_back_to_the_start(
            lon in -179.0f64..179.0, lat in -89.0f64..89.0, m in -180.0f64..180.0,
        ) {
            let (a, b) = (spin_point(at(lon, lat), m), spin_point(at(lon, lat), m + 360.0));
            prop_assume!((a.x as f64).abs() < world_width_at(a.y as f64) / 2.0 - 1e-5);
            prop_assert!(near(a, b));
        }

        #[test]
        fn spun_points_stay_on_the_map(
            lon in -180.0f64..180.0, lat in -90.0f64..90.0, m in -720.0f64..720.0,
        ) {
            let p = spin_point(at(lon, lat), m);
            prop_assert!((p.x as f64).abs() <= world_width_at(p.y as f64) / 2.0 + 1e-6);
        }

        /// Copies of an outline put its middle where spin_point does.
        #[test]
        fn outlines_and_points_spin_alike(
            lon in -170.0f64..170.0, lat in -80.0f64..80.0, m in -720.0f64..720.0,
        ) {
            let p = at(lon, lat);
            let got = spin_copies(vec![span(lon - 5.0, lon + 5.0)], m);
            let width = world_width_at(p.y as f64) as f32;
            let x = p.x + got[0].turns * width;
            prop_assert!(got.len() <= 2);
            prop_assert!((x - spin_point(p, m).x).abs() < 1e-4);
        }

        #[test]
        fn dragging_there_and_back_ends_where_it_began(
            dx in -4000.0f64..4000.0, zoom in 1.0f64..10.0, m in -180.0f64..180.0,
        ) {
            // The app measures a drag from where it began, so coming back
            // to the start is a drag of 0 whatever happened between.
            let from = camera_panned(view(), camera(0.0, zoom), 0.0, 0.0);
            let there = spin_panned(view(), from, m, dx, 0.0);
            prop_assert_eq!(spin_panned(view(), from, m, 0.0, 0.0).meridian, m);
            prop_assert!(there.meridian.is_finite());
            // Dragging right never turns the map east, or left west.
            prop_assert!((there.meridian - m) * dx <= 1e-9);
        }

        #[test]
        fn the_short_way_round_is_at_most_half_a_turn(from in -900.0f64..900.0, to in -900.0f64..900.0) {
            let end = meridian_towards(from, to);
            prop_assert!((end - from).abs() <= 180.0 + 1e-9);
            let off = (end - to) / 360.0;
            prop_assert!((off - off.round()).abs() < 1e-9);
        }
    }
}
