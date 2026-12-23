//! Spinning the real bundled map (map::spin): the countries the source data
//! cuts at ±180° are whole again, and taps find them at any meridian.

use mimundo_core::map::{
    Detail, SpinCopy, World, project, spin_copies, spin_point, spin_rings, world_width_at,
};

fn world() -> std::sync::Arc<World> {
    let path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../apple/MiMundo/Resources/World.bin"
    );
    World::new(std::fs::read(path).expect("World.bin is committed")).expect("World.bin loads")
}

fn index(world: &World, id: &str) -> u32 {
    let countries = world.countries();
    countries.iter().find(|c| c.id == id).expect(id).index
}

fn ids(world: &World, ids: &[&str]) -> Vec<u32> {
    ids.iter().map(|id| index(world, id)).collect()
}

#[test]
fn countries_at_the_line_are_found_at_every_meridian() {
    let w = world();
    let cases = [
        (178.0, -17.8, "FJI"),
        (179.99, 68.0, "RUS"),
        (-179.99, 68.0, "RUS"),
        (-175.0, 66.0, "RUS"),
        (180.0, -85.0, "ATA"),
        (-100.0, 40.0, "USA"),
    ];
    for (lon, lat, id) in cases {
        for m in [0.0, 45.0, 90.0, 180.0, -170.0, -90.0, 360.0] {
            let p = spin_point(project(lon, lat), m);
            // Right at the map's edge, rounding can put the tap off it.
            if (p.x as f64).abs() > world_width_at(p.y as f64) / 2.0 - 1e-6 {
                continue;
            }
            // A fingertip at full zoom: the cut edges are straight, so a
            // hair's breadth beside the line isn't in any stored outline.
            let hit = w.country_at_spun(p.x, p.y, m, 1e-3);
            assert_eq!(hit, Some(index(&w, id)), "{id} at {lon},{lat} spun {m}");
        }
    }
}

/// Nothing is left running down the ±180° line, so no seam is drawn there.
#[test]
fn no_outline_runs_along_the_line() {
    let w = world();
    for detail in [Detail::Coarse, Detail::Fine] {
        for (shape, meta) in w.shapes(detail).into_iter().zip(w.countries()) {
            let before = shape.rings.len();
            let rings = spin_rings(shape.rings);
            if !["RUS", "FJI", "ATA"].contains(&meta.id.as_str()) {
                assert_eq!(rings.len(), before, "{}", meta.id);
            }
            for ring in &rings {
                let n = ring.widths.len();
                let turn = |i: usize| (ring.points[2 * i] / ring.widths[i]) as f64 * 360.0;
                for i in 0..n {
                    let (a, b) = (turn(i), turn((i + 1) % n));
                    let on = |t: f64| (t - 180.0).abs() < 1e-3;
                    let long = (ring.points[2 * i + 1] - ring.points[2 * ((i + 1) % n) + 1]).abs();
                    assert!(!(on(a) && on(b) && long > 1e-3), "{} {detail:?}", meta.id);
                }
            }
        }
    }
}

/// Joining keeps every bit of land: same area, drawn once at any meridian.
#[test]
fn joining_keeps_the_land() {
    let w = world();
    let area = |p: &[f32]| {
        let n = p.len() / 2;
        let at = |i: usize| (p[2 * (i % n)] as f64, p[2 * (i % n) + 1] as f64);
        (0..n)
            .map(|i| at(i).0 * at(i + 1).1 - at(i + 1).0 * at(i).1)
            .sum::<f64>()
            .abs()
            / 2.0
    };
    for detail in [Detail::Coarse, Detail::Fine] {
        let shapes = w.shapes(detail);
        for id in ["RUS", "FJI"] {
            let rings = shapes[index(&w, id) as usize].rings.clone();
            let before: f64 = rings.iter().map(|r| area(r)).sum();
            let after: f64 = spin_rings(rings).iter().map(|r| area(&r.points)).sum();
            assert!((after / before - 1.0).abs() < 2e-3, "{id} {detail:?}");
        }
    }
}

#[test]
fn antarctica_is_drawn_once_at_any_meridian() {
    let w = world();
    let rings = w.shapes(Detail::Fine)[index(&w, "ATA") as usize]
        .rings
        .clone();
    let main = spin_rings(rings)
        .into_iter()
        .max_by_key(|r| r.widths.len())
        .unwrap();
    for m in [-180.0, -90.0, 1.0, 90.0, 179.0] {
        let copies: Vec<SpinCopy> = spin_copies(vec![main.span], m);
        assert_eq!(copies.len(), 1, "{m}");
    }
}

#[test]
fn only_quizzes_across_the_line_move_the_map() {
    let w = world();
    let stay: [&[&str]; 7] = [
        &["FRA", "DEU", "ESP"],
        &["USA", "CAN", "MEX"],
        &["JPN", "CHN", "KOR"],
        &["AUS", "NZL", "PNG"],
        // Only Russia's tip is past the line.
        &["RUS", "UKR", "POL", "CZE"],
        // Europe with Russia is over half the world wide.
        &["RUS", "ISL", "PRT"],
        &["BRA", "AUS", "FRA", "USA", "CHN", "RUS", "FJI"],
    ];
    for quiz in stay {
        assert_eq!(w.quiz_spin(ids(&w, quiz)), None, "{quiz:?}");
    }
    let moved: [(&[&str], f64); 3] = [
        (&["FJI"], 179.0),
        (&["AUS", "NZL", "PNG", "VUT", "SLB", "FJI"], 147.0),
        (&["FJI", "TON", "WSM", "TUV"], -178.0),
    ];
    for (quiz, about) in moved {
        let spin = w
            .quiz_spin(ids(&w, quiz))
            .unwrap_or_else(|| panic!("{quiz:?}"));
        let off = (spin.meridian - about + 540.0).rem_euclid(360.0) - 180.0;
        assert!(off.abs() < 3.0, "{quiz:?}: {}", spin.meridian);
        assert!(
            spin.rect.max_x - spin.rect.min_x < 1.5,
            "{quiz:?}: {:?}",
            spin.rect
        );
    }
    // Only on opposite sides of the Pacific: today these turn it too. Whether
    // they should is an open question for the owner (MAX_QUIZ_SPAN).
    for quiz in [["JPN", "USA"], ["AUS", "CHL"]] {
        assert!(w.quiz_spin(ids(&w, &quiz)).is_some(), "{quiz:?}");
    }
}
