//! Showing a wrong answer on the real bundled map (map::reveal): the hard
//! pairs, on an iPad mini both ways up with the card on either side.

use mimundo_core::map::{Detail, MapPoint, meridian_wrapped};
use mimundo_core::map::{
    MapCameraState, MapRect, MapViewport, NameSize, SpunCamera, World, camera_clamped,
    camera_fitting, camera_home, camera_points_per_unit, spin_point, world_outline,
};

/// Room for a name of about ten letters.
const NAME: NameSize = NameSize {
    width: 100.0,
    height: 26.0,
};

fn world() -> std::sync::Arc<World> {
    let path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../apple/MiMundo/Resources/World.bin"
    );
    World::new(std::fs::read(path).expect("World.bin is committed")).expect("World.bin loads")
}

fn ipad(landscape: bool) -> MapViewport {
    let outline = world_outline();
    let most = |i: usize| {
        outline
            .iter()
            .skip(i)
            .step_by(2)
            .fold(0.0f64, |a, &b| a.max(b as f64))
    };
    let (x, y) = (most(0), most(1));
    let (width, height) = if landscape {
        (1133.0, 744.0)
    } else {
        (744.0, 1133.0)
    };
    MapViewport {
        width,
        height,
        top_inset: 104.0,
        world: MapRect {
            min_x: -x,
            min_y: -y,
            max_x: x,
            max_y: y,
        },
    }
}

fn covered(view: MapViewport, leading: bool) -> Vec<MapRect> {
    let left = if leading { 100.0 } else { view.width - 440.0 };
    let buttons = MapRect {
        min_x: 0.0,
        min_y: view.height - 312.0,
        max_x: 96.0,
        max_y: view.height,
    };
    let card = MapRect {
        min_x: left,
        min_y: view.height - 560.0,
        max_x: left + 420.0,
        max_y: view.height - 40.0,
    };
    vec![card, buttons]
}

/// Whether a country's label point is on screen with nothing on top.
fn label_in_the_open(
    w: &World,
    view: MapViewport,
    covered: &[MapRect],
    at: SpunCamera,
    id: &str,
) -> bool {
    let meta = w.countries().into_iter().find(|c| c.id == id).expect(id);
    let label = MapPoint {
        x: meta.label_x,
        y: meta.label_y,
    };
    let p = spin_point(label, at.meridian);
    let k = camera_points_per_unit(view, at.camera);
    let x = view.width / 2.0 + (p.x as f64 - at.camera.center_x) * k;
    let middle = view.top_inset + (view.height - view.top_inset) / 2.0;
    let y = middle + (p.y as f64 - at.camera.center_y) * k;
    let within = |r: &MapRect| x > r.min_x && x < r.max_x && y > r.min_y && y < r.max_y;
    let screen = MapRect {
        min_x: 0.0,
        min_y: view.top_inset,
        max_x: view.width,
        max_y: view.height,
    };
    within(&screen) && !covered.iter().any(within)
}

#[test]
fn hard_pairs_both_end_up_in_the_open() {
    let w = world();
    let index = |id: &str| w.countries().iter().find(|c| c.id == id).expect(id).index;
    let pairs = [
        ("GNB", "URY"), // the far pick of the example in the requirements
        ("GNB", "GIN"), // a neighbour, under the card or off the edge
        ("ESP", "NZL"), // opposite sides of the world
        ("FJI", "WSM"), // across the ±180° line
        ("TON", "NZL"),
        ("JPN", "USA"),
        ("RUS", "CAN"),
        ("NRU", "MLT"), // two specks
        ("TUV", "AUS"),
        ("ISL", "ZAF"), // tall rather than wide
        ("NOR", "CHL"),
        ("FRA", "BRA"), // French Guiana mustn't count as France
        ("ATA", "BRA"), // goes all the way round
    ];
    for landscape in [true, false] {
        let view = ipad(landscape);
        for leading in [true, false] {
            let covered = covered(view, leading);
            for (asked, picked) in pairs {
                let meta = &w.countries()[index(asked) as usize];
                for (zoom, meridian) in [(1.0, 0.0), (6.0, 0.0), (6.0, 170.0), (30.0, -90.0)] {
                    let label = MapPoint {
                        x: meta.label_x,
                        y: meta.label_y,
                    };
                    let p = spin_point(label, meridian);
                    let from = SpunCamera {
                        camera: camera_clamped(
                            view,
                            MapCameraState {
                                center_x: p.x as f64,
                                center_y: p.y as f64,
                                zoom,
                            },
                        ),
                        meridian,
                    };
                    let what = format!("{asked}/{picked} {landscape} {leading} {zoom} {meridian}");
                    let to = w.view_of_mistake(
                        view,
                        from,
                        covered.clone(),
                        index(asked),
                        index(picked),
                        NAME,
                    );
                    let at = to.unwrap_or(from);
                    // Not moving, a big one's name goes on what shows of it.
                    assert!(
                        label_in_the_open(&w, view, &covered, at, picked)
                            || to.is_none()
                                && w.name_spot(view, at, covered.clone(), index(picked), NAME)
                                    .is_some(),
                        "{what}"
                    );
                    if to.is_some() && asked != "ATA" {
                        assert!(label_in_the_open(&w, view, &covered, at, asked), "{what}");
                    }
                }
            }
        }
    }
}

/// About where "Find one for me" lands: the country and its surroundings.
fn found(w: &World, view: MapViewport, id: &str) -> SpunCamera {
    let index = w.countries().iter().position(|c| c.id == id).expect(id);
    let shapes = w.shapes(Detail::Fine);
    // The biggest outline has the most points for these countries.
    let outline = shapes[index].rings.iter().max_by_key(|r| r.len());
    let outline = outline.expect(id);
    let span = |i: usize| {
        let along = outline.iter().skip(i).step_by(2).map(|&v| v as f64);
        along.fold((f64::MAX, f64::MIN), |(a, b), v| (a.min(v), b.max(v)))
    };
    let ((x0, x1), (y0, y1)) = (span(0), span(1));
    let half = ((x1 - x0).max(y1 - y0) * 1.6).max(0.35) / 2.0;
    let (x, y) = ((x0 + x1) / 2.0, (y0 + y1) / 2.0);
    let around = MapRect {
        min_x: x - half,
        min_y: y - half,
        max_x: x + half,
        max_y: y + half,
    };
    SpunCamera {
        camera: camera_fitting(view, around),
        meridian: 0.0,
    }
}

/// A big neighbour is plain to see, though most of it is off the edge.
#[test]
fn a_big_neighbour_in_view_leaves_the_map_still() {
    let w = world();
    let index = |id: &str| w.countries().iter().find(|c| c.id == id).expect(id).index;
    for landscape in [true, false] {
        let view = ipad(landscape);
        for leading in [true, false] {
            let covered = covered(view, leading);
            let moves = |asked: &str, picked: &str| {
                let from = found(&w, view, asked);
                w.view_of_mistake(
                    view,
                    from,
                    covered.clone(),
                    index(asked),
                    index(picked),
                    NAME,
                )
                .is_some()
            };
            for (asked, picked) in [
                ("EST", "RUS"),
                ("BTN", "CHN"),
                ("PRY", "BRA"),
                ("MNG", "RUS"),
                ("NPL", "IND"),
                ("URY", "BRA"),
            ] {
                let what = format!("{asked}/{picked} {landscape} {leading}");
                assert!(!moves(asked, picked), "{what}");
            }
            // Off the edge.
            for (asked, picked) in [("EST", "CHN"), ("BTN", "RUS"), ("LUX", "TUR")] {
                assert!(moves(asked, picked), "{asked}/{picked}");
            }
        }
    }
}

/// Russia's tip past the line doesn't turn the map for a pair in the west.
#[test]
fn the_map_turns_for_fiji_but_not_for_russia() {
    let w = world();
    let index = |id: &str| w.countries().iter().find(|c| c.id == id).expect(id).index;
    let view = ipad(true);
    let turned = |asked: &str, picked: &str| {
        let home = SpunCamera {
            camera: camera_home(view),
            meridian: 0.0,
        };
        let everything = MapRect {
            min_x: 0.0,
            min_y: 200.0,
            max_x: 1133.0,
            max_y: 744.0,
        };
        w.view_of_mistake(
            view,
            home,
            vec![everything],
            index(asked),
            index(picked),
            NAME,
        )
        .expect("under the card")
        .meridian
    };
    assert_eq!(turned("PRT", "RUS"), 0.0);
    assert_eq!(turned("GNB", "URY"), 0.0);
    let over_the_line = meridian_wrapped(turned("FJI", "WSM"));
    assert!(over_the_line.abs() > 175.0, "{over_the_line}");
}
