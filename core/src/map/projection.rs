//! Equal Earth projection (Šavrič, Patterson & Jenny, 2018).
//!
//! An equal-area pseudocylindrical projection: every country keeps its true
//! relative size, which matters when kids compare countries by eye.
//!
//! Map coordinates use **screen orientation**: x grows east, y grows *south*
//! (north is up on screen), in projection units. The whole world spans about
//! x ∈ [-2.7066, 2.7066] and y ∈ [-1.3173, 1.3173].

const A1: f64 = 1.340_264;
const A2: f64 = -0.081_106;
const A3: f64 = 0.000_893;
const A4: f64 = 0.003_796;

/// Projected point in map coordinates (see module docs).
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MapPoint {
    pub x: f32,
    pub y: f32,
}

/// Projects longitude/latitude in degrees to map coordinates.
pub fn equal_earth(lon_deg: f64, lat_deg: f64) -> (f64, f64) {
    let lambda = lon_deg.clamp(-180.0, 180.0).to_radians();
    let phi = lat_deg.clamp(-90.0, 90.0).to_radians();
    let m = 3f64.sqrt() / 2.0;
    // libm, not the platform's maths library, so the generated map files
    // are byte-identical on every machine.
    let theta = libm::asin(m * libm::sin(phi));
    let t2 = theta * theta;
    let t6 = t2 * t2 * t2;
    let x = 2.0 * 3f64.sqrt() * lambda * libm::cos(theta)
        / (3.0 * (9.0 * A4 * t6 * t2 + 7.0 * A3 * t6 + 3.0 * A2 * t2 + A1));
    let y = theta * (A1 + A2 * t2 + t6 * (A3 + A4 * t2));
    (x, -y) // screen orientation: north up means y decreases northward
}

/// How wide the whole world is (360° of longitude) at map height `y`: the
/// projection run backwards for the latitude, then forwards for the width.
/// `y` past a pole counts as the pole.
pub fn world_width_at(y: f64) -> f64 {
    // y(θ) is smooth and always rising, so Newton's method lands in a few
    // steps from θ = 0 (the first one goes to y / A1).
    let y = y.abs().min(-equal_earth(0.0, 90.0).1);
    let mut theta = 0.0;
    for _ in 0..7 {
        let t2 = theta * theta;
        let t6 = t2 * t2 * t2;
        // How far y(θ) still falls short. Keep it this way round: the width
        // is the same for ±θ, so a test couldn't tell a flipped sign in
        // y(θ) − y, and the mutation run would report it.
        let short = y - theta * (A1 + A2 * t2 + t6 * (A3 + A4 * t2));
        theta += short / (A1 + 3.0 * A2 * t2 + t6 * (7.0 * A3 + 9.0 * A4 * t2));
    }
    let t2 = theta * theta;
    let t6 = t2 * t2 * t2;
    4.0 * 3f64.sqrt() * std::f64::consts::PI * libm::cos(theta)
        / (3.0 * (9.0 * A4 * t6 * t2 + 7.0 * A3 * t6 + 3.0 * A2 * t2 + A1))
}

/// Projects longitude/latitude (degrees) for Swift, e.g. to place a marker.
#[uniffi::export]
pub fn project(lon_deg: f64, lat_deg: f64) -> MapPoint {
    let (x, y) = equal_earth(lon_deg, lat_deg);
    MapPoint {
        x: x as f32,
        y: y as f32,
    }
}

/// Outline of the whole projected world (the edge of the "map paper"), as
/// flattened x,y pairs: east edge north→south, then west edge south→north.
#[uniffi::export]
pub fn world_outline() -> Vec<f32> {
    let steps = 90;
    let mut points = Vec::with_capacity((steps + 1) * 4);
    for i in 0..=steps {
        let lat = 90.0 - 180.0 * i as f64 / steps as f64;
        let (x, y) = equal_earth(180.0, lat);
        points.extend([x as f32, y as f32]);
    }
    for i in 0..=steps {
        let lat = -90.0 + 180.0 * i as f64 / steps as f64;
        let (x, y) = equal_earth(-180.0, lat);
        points.extend([x as f32, y as f32]);
    }
    points
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    fn close(a: f64, b: f64) -> bool {
        (a - b).abs() < 1e-4
    }

    #[test]
    fn origin_maps_to_origin() {
        let (x, y) = equal_earth(0.0, 0.0);
        assert!(close(x, 0.0) && close(y, 0.0));
    }

    #[test]
    fn known_extents() {
        // Published extents of Equal Earth on the unit sphere.
        let (x, _) = equal_earth(180.0, 0.0);
        assert!(close(x, 2.706_6), "x = {x}");
        let (_, y) = equal_earth(0.0, 90.0);
        assert!(close(y, -1.317_3), "y = {y}");
    }

    #[test]
    fn mid_latitude_reference_points() {
        // Reference values from the published formula (d3-geo equalEarthRaw),
        // y negated for screen orientation. These exercise A2–A4, which the
        // equator/pole checks don't.
        let (x, y) = equal_earth(180.0, 60.0);
        assert!(close(x, 2.039_060) && close(y, -1.088_301), "{x}, {y}");
        let (x, y) = equal_earth(90.0, 30.0);
        assert!(close(x, 1.265_851) && close(y, -0.592_935), "{x}, {y}");
    }

    #[test]
    fn north_is_up_and_east_is_right() {
        let (_, y_north) = equal_earth(0.0, 45.0);
        let (_, y_south) = equal_earth(0.0, -45.0);
        assert!(y_north < 0.0 && y_south > 0.0);
        let (x_east, _) = equal_earth(90.0, 0.0);
        assert!(x_east > 0.0);
    }

    #[test]
    fn symmetric() {
        let (x1, y1) = equal_earth(40.0, 30.0);
        let (x2, y2) = equal_earth(-40.0, -30.0);
        assert!(close(x1, -x2) && close(y1, -y2));
    }

    #[test]
    fn out_of_range_input_is_clamped() {
        assert_eq!(equal_earth(500.0, 200.0), equal_earth(180.0, 90.0));
    }

    #[test]
    fn outline_is_closed_shape_spanning_the_world() {
        let outline = world_outline();
        let xs: Vec<f32> = outline.iter().step_by(2).copied().collect();
        let max_x = xs.iter().cloned().fold(f32::MIN, f32::max);
        assert!((max_x - 2.7066).abs() < 1e-3);
        assert_eq!(outline.len() % 2, 0);
    }

    #[test]
    fn mirror_in_longitude() {
        for (lon, lat) in [(10.0, 20.0), (120.0, -45.0), (179.0, 80.0)] {
            let (x1, y1) = equal_earth(lon, lat);
            let (x2, y2) = equal_earth(-lon, lat);
            assert!(close(x1, -x2) && close(y1, y2), "{lon},{lat}");
        }
    }

    #[test]
    fn mirror_in_latitude() {
        for (lon, lat) in [(10.0, 20.0), (-120.0, 45.0), (179.0, 80.0)] {
            let (x1, y1) = equal_earth(lon, lat);
            let (x2, y2) = equal_earth(lon, -lat);
            assert!(close(x1, x2) && close(y1, -y2), "{lon},{lat}");
        }
    }

    proptest! {
        #[test]
        fn x_grows_eastward(lat in -89.0f64..89.0, lon in -179.0f64..179.0, step in 0.01f64..1.0) {
            prop_assert!(equal_earth(lon + step, lat).0 > equal_earth(lon, lat).0);
        }

        #[test]
        fn y_grows_southward(lon in -180.0f64..180.0, lat in -89.0f64..89.0, step in 0.01f64..1.0) {
            prop_assert!(equal_earth(lon, lat - step).1 > equal_earth(lon, lat).1);
        }
    }

    #[test]
    fn pole_line_is_about_half_the_equator() {
        // Equal Earth's flat poles are a bit over half the equator's width.
        let ratio = equal_earth(180.0, 90.0).0 / equal_earth(180.0, 0.0).0;
        assert!((0.45..0.65).contains(&ratio), "ratio {ratio}");
    }

    /// Projected area of a lon/lat cell, with curved edges sampled finely.
    fn cell_area(lon0: f64, lat0: f64, size: f64) -> f64 {
        let n = 200;
        let mut pts = Vec::new();
        for i in 0..n {
            pts.push(equal_earth(lon0 + size * i as f64 / n as f64, lat0));
        }
        for i in 0..n {
            pts.push(equal_earth(lon0 + size, lat0 + size * i as f64 / n as f64));
        }
        for i in 0..n {
            pts.push(equal_earth(
                lon0 + size - size * i as f64 / n as f64,
                lat0 + size,
            ));
        }
        for i in 0..n {
            pts.push(equal_earth(lon0, lat0 + size - size * i as f64 / n as f64));
        }
        let mut a = 0.0;
        for i in 0..pts.len() {
            let (x0, y0) = pts[i];
            let (x1, y1) = pts[(i + 1) % pts.len()];
            a += x0 * y1 - x1 * y0;
        }
        (a / 2.0).abs()
    }

    #[test]
    fn equal_area_cells_keep_their_true_size() {
        // On the sphere, a 10°×10° cell's area is proportional to the
        // difference of the sines of its edge latitudes.
        let band = |lat: f64| (lat + 10.0).to_radians().sin() - lat.to_radians().sin();
        let base = cell_area(0.0, 0.0, 10.0) / band(0.0);
        for lat in [30.0, 60.0, -50.0] {
            let ratio = cell_area(40.0, lat, 10.0) / band(lat) / base;
            assert!((ratio - 1.0).abs() < 1e-3, "lat {lat}: {ratio}");
        }
    }

    #[test]
    fn world_width_is_the_projection_across_all_longitudes() {
        // Both hemispheres, every half degree, the equator and poles included.
        for half_degrees in -180..=180 {
            let lat = f64::from(half_degrees) / 2.0;
            let (x, y) = equal_earth(180.0, lat);
            let width = world_width_at(y);
            assert!((width - 2.0 * x).abs() < 1e-9, "lat {lat}: {width}");
        }
    }

    #[test]
    fn world_width_past_a_pole_is_the_poles() {
        let (x, y) = equal_earth(180.0, 90.0);
        for past in [y * 1.001, -y * 1.001, 5.0, -5.0] {
            assert!((world_width_at(past) - 2.0 * x).abs() < 1e-9, "y {past}");
        }
    }

    #[test]
    fn project_is_equal_earth_in_f32() {
        let (x, y) = equal_earth(12.5, -33.0);
        assert_eq!(
            project(12.5, -33.0),
            MapPoint {
                x: x as f32,
                y: y as f32
            }
        );
    }

    #[test]
    fn outline_encloses_the_world_and_nothing_beyond() {
        use crate::map::geometry::point_in_rings;
        let outline = vec![world_outline()];
        let (x, y) = equal_earth(179.0, 0.0);
        assert!(point_in_rings(&outline, 0.0, 0.0));
        assert!(point_in_rings(&outline, x as f32, y as f32));
        assert!(!point_in_rings(&outline, 2.75, 0.0));
        assert!(!point_in_rings(&outline, 0.0, 1.35));
    }

    #[test]
    fn outline_runs_down_the_east_edge_and_back_up_the_west() {
        let outline = world_outline();
        let points: Vec<&[f32]> = outline.chunks_exact(2).collect();
        let (east, west) = points.split_at(points.len() / 2);
        // Two degrees of latitude at a time, from the north pole.
        for (i, p) in east.iter().enumerate() {
            let (x, y) = equal_earth(180.0, 90.0 - 2.0 * i as f64);
            assert_eq!(**p, [x as f32, y as f32], "east point {i}");
        }
        for (i, (e, w)) in east.iter().rev().zip(west).enumerate() {
            assert!(
                (w[0] + e[0]).abs() < 1e-6 && (w[1] - e[1]).abs() < 1e-6,
                "west point {i}: {w:?} does not mirror {e:?}"
            );
        }
    }
}
