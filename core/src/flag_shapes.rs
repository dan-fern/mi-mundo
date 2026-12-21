//! The shapes of each flag outline layout (requirements §3.3): where each
//! region is, and which one a tap paints. The app draws these and turns
//! them into the grid that [`crate::grade_freehand`] grades, so drawing,
//! painting and grading share one definition.

/// One piece of a region, in points (origin top left).
#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum FlagShape {
    /// A closed polygon: `xs[i]`, `ys[i]` are its corners in order.
    Polygon { xs: Vec<f64>, ys: Vec<f64> },
    /// An ellipse filling this box (always a circle, so far).
    Ellipse {
        x: f64,
        y: f64,
        width: f64,
        height: f64,
    },
}

/// One region of a layout: the union of its pieces (a cross is two bars).
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct FlagRegion {
    pub parts: Vec<FlagShape>,
}

/// Builds shapes for a flag `w` × `h` points, from fractions of its size.
struct Flag {
    w: f64,
    h: f64,
}

impl Flag {
    fn poly(&self, points: &[(f64, f64)]) -> FlagShape {
        FlagShape::Polygon {
            xs: points.iter().map(|p| p.0 * self.w).collect(),
            ys: points.iter().map(|p| p.1 * self.h).collect(),
        }
    }
    fn rect(&self, x: f64, y: f64, rw: f64, rh: f64) -> FlagShape {
        self.poly(&[(x, y), (x + rw, y), (x + rw, y + rh), (x, y + rh)])
    }
    fn full(&self) -> FlagRegion {
        one(self.rect(0.0, 0.0, 1.0, 1.0))
    }
    fn h_stripes(&self, n: u32, from: f64) -> Vec<FlagRegion> {
        let n = f64::from(n);
        (0..n as u32)
            .map(|i| one(self.rect(from, f64::from(i) / n, 1.0 - from, 1.0 / n)))
            .collect()
    }
    fn v_stripes(&self, n: u32) -> Vec<FlagRegion> {
        let n = f64::from(n);
        (0..n as u32)
            .map(|i| one(self.rect(f64::from(i) / n, 0.0, 1.0 / n, 1.0)))
            .collect()
    }
    /// Bars `arm` of the height thick (so both look as thick); the upright
    /// one centred at `cx` of the width.
    fn cross(&self, cx: f64, arm: f64) -> FlagRegion {
        let t = arm * self.h / self.w;
        FlagRegion {
            parts: vec![
                self.rect(cx - t / 2.0, 0.0, t, 1.0),
                self.rect(0.0, 0.5 - arm / 2.0, 1.0, arm),
            ],
        }
    }
    /// A circle centred at `cx` of the width, half way down, `radius` of
    /// the height.
    fn disc(&self, cx: f64, radius: f64) -> FlagRegion {
        let r = radius * self.h;
        one(FlagShape::Ellipse {
            x: cx * self.w - r,
            y: 0.5 * self.h - r,
            width: 2.0 * r,
            height: 2.0 * r,
        })
    }
    fn quarters(&self) -> Vec<FlagRegion> {
        [(0.0, 0.0), (0.5, 0.0), (0.0, 0.5), (0.5, 0.5)]
            .iter()
            .map(|(x, y)| one(self.rect(*x, *y, 0.5, 0.5)))
            .collect()
    }
}

fn one(shape: FlagShape) -> FlagRegion {
    FlagRegion { parts: vec![shape] }
}

fn two(a: FlagShape, b: FlagShape) -> FlagRegion {
    FlagRegion { parts: vec![a, b] }
}

/// The regions of `layout` on a flag `width` × `height` points, in the
/// order the data's colours follow. They're painted in this order, so later
/// ones (a cross, a disc, a triangle) sit on top of earlier ones. An
/// unknown layout is one plain region.
#[uniffi::export]
pub fn flag_layout_shapes(layout: String, width: f64, height: f64) -> Vec<FlagRegion> {
    let f = Flag {
        w: width,
        h: height,
    };
    let (w, h) = (width, height);
    let with = |mut regions: Vec<FlagRegion>, extra: FlagRegion| {
        regions.push(extra);
        regions
    };
    match layout.as_str() {
        "h2" => f.h_stripes(2, 0.0),
        "h3" => f.h_stripes(3, 0.0),
        "h4" => f.h_stripes(4, 0.0),
        "h5" => f.h_stripes(5, 0.0),
        "v2" => f.v_stripes(2),
        "v3" => f.v_stripes(3),
        "nordic" => vec![f.full(), f.cross(0.36, 0.18)],
        "nordic-bordered" => vec![f.full(), f.cross(0.36, 0.28), f.cross(0.36, 0.13)],
        "cross" => {
            let (t, arm) = (0.2 * h / w, 0.35 * h / w);
            vec![
                f.full(),
                two(
                    f.rect(0.5 - t / 2.0, 0.15, t, 0.7),
                    f.rect(0.5 - arm, 0.4, 2.0 * arm, 0.2),
                ),
            ]
        }
        "cross-quartered" => with(f.quarters(), f.cross(0.5, 0.16)),
        "quarters" => f.quarters(),
        "disc" => vec![f.full(), f.disc(0.5, 0.3)],
        "h3-disc" => with(f.h_stripes(3, 0.0), f.disc(0.5, 0.2)),
        "tri-h2" => with(
            f.h_stripes(2, 0.0),
            one(f.poly(&[(0.0, 0.0), (0.45, 0.5), (0.0, 1.0)])),
        ),
        "tri-h3" => with(
            f.h_stripes(3, 0.0),
            one(f.poly(&[(0.0, 0.0), (0.35, 0.5), (0.0, 1.0)])),
        ),
        "tri-h5" => with(
            f.h_stripes(5, 0.0),
            one(f.poly(&[(0.0, 0.0), (0.45, 0.5), (0.0, 1.0)])),
        ),
        "bar-h2" => {
            let mut r = vec![one(f.rect(0.0, 0.0, 1.0 / 3.0, 1.0))];
            r.extend(f.h_stripes(2, 1.0 / 3.0));
            r
        }
        "bar-h3" => {
            let mut r = vec![one(f.rect(0.0, 0.0, 0.25, 1.0))];
            r.extend(f.h_stripes(3, 0.25));
            r
        }
        "saltire" => {
            // Half the band, as a share of the height.
            let t = 0.08 * 1.4;
            let tx = t * h / w;
            vec![
                two(
                    f.poly(&[(0.0, 0.0), (1.0, 0.0), (0.5, 0.5)]),
                    f.poly(&[(0.0, 1.0), (1.0, 1.0), (0.5, 0.5)]),
                ),
                two(
                    f.poly(&[(0.0, 0.0), (0.5, 0.5), (0.0, 1.0)]),
                    f.poly(&[(1.0, 0.0), (0.5, 0.5), (1.0, 1.0)]),
                ),
                two(
                    f.poly(&[
                        (0.0, 0.0),
                        (tx, 0.0),
                        (1.0, 1.0 - t),
                        (1.0, 1.0),
                        (1.0 - tx, 1.0),
                        (0.0, t),
                    ]),
                    f.poly(&[
                        (1.0, 0.0),
                        (1.0, t),
                        (tx, 1.0),
                        (0.0, 1.0),
                        (0.0, 1.0 - t),
                        (1.0 - tx, 0.0),
                    ]),
                ),
            ]
        }
        "diagonal" => {
            // A band from the bottom of the hoist to the top of the fly.
            let t = 0.16;
            vec![
                one(f.poly(&[(0.0, 0.0), (1.0 - t, 0.0), (0.0, 1.0 - t)])),
                one(f.poly(&[
                    (0.0, 1.0 - t),
                    (1.0 - t, 0.0),
                    (1.0, 0.0),
                    (1.0, t),
                    (t, 1.0),
                    (0.0, 1.0),
                ])),
                one(f.poly(&[(1.0, t), (1.0, 1.0), (t, 1.0)])),
            ]
        }
        "diagonal-down" => {
            // "diagonal" mirrored left to right (Trinidad and Tobago).
            let t = 0.16;
            vec![
                one(f.poly(&[(1.0, 0.0), (t, 0.0), (1.0, 1.0 - t)])),
                one(f.poly(&[
                    (0.0, 0.0),
                    (t, 0.0),
                    (1.0, 1.0 - t),
                    (1.0, 1.0),
                    (1.0 - t, 1.0),
                    (0.0, t),
                ])),
                one(f.poly(&[(0.0, t), (1.0 - t, 1.0), (0.0, 1.0)])),
            ]
        }
        "diagonal-split" => vec![
            one(f.poly(&[(0.0, 0.0), (1.0, 0.0), (0.0, 1.0)])),
            one(f.poly(&[(1.0, 0.0), (1.0, 1.0), (0.0, 1.0)])),
        ],
        "canton" => vec![f.full(), one(f.rect(0.0, 0.0, 0.5, 0.5))],
        "canton-h2" => with(f.h_stripes(2, 0.0), one(f.rect(0.0, 0.0, 0.5 * h / w, 0.5))),
        "diamond" => vec![
            f.full(),
            one(f.poly(&[(0.5, 0.09), (0.93, 0.5), (0.5, 0.91), (0.07, 0.5)])),
            f.disc(0.5, 0.21),
        ],
        _ => vec![f.full()],
    }
}

fn shape_contains(shape: &FlagShape, x: f64, y: f64) -> bool {
    match shape {
        FlagShape::Ellipse {
            x: ex,
            y: ey,
            width,
            height,
        } => {
            let (rx, ry) = (width / 2.0, height / 2.0);
            if rx <= 0.0 || ry <= 0.0 {
                return false;
            }
            let dx = (x - (ex + rx)) / rx;
            let dy = (y - (ey + ry)) / ry;
            dx * dx + dy * dy <= 1.0
        }
        FlagShape::Polygon { xs, ys } => {
            // Ray casting; the polygons here are simple (no self-crossings).
            let n = xs.len().min(ys.len());
            let mut inside = false;
            let mut j = n.wrapping_sub(1);
            for i in 0..n {
                let (xi, yi, xj, yj) = (xs[i], ys[i], xs[j], ys[j]);
                if (yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi {
                    inside = !inside;
                }
                j = i;
            }
            inside
        }
    }
}

/// The topmost region of `layout` under the point (`x`, `y`) on a flag
/// `width` × `height` points: the one a tap paints. `None` off the flag.
#[uniffi::export]
pub fn flag_region_at(layout: String, width: f64, height: f64, x: f64, y: f64) -> Option<u32> {
    flag_layout_shapes(layout, width, height)
        .iter()
        .rposition(|r| r.parts.iter().any(|p| shape_contains(p, x, y)))
        .map(|i| i as u32)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::flags::FLAG_LAYOUTS;
    use proptest::prelude::*;

    const W: f64 = 400.0;
    const H: f64 = 300.0;

    fn at(layout: &str, fx: f64, fy: f64) -> Option<u32> {
        flag_region_at(layout.into(), W, H, fx * W, fy * H)
    }

    /// Each region's visible share of the flag and its centre (fractions,
    /// 2 decimals), sampled on a 120 × 90 grid of a 4:3 flag: a compact
    /// fingerprint of the shapes, so any change to them shows up.
    fn fingerprint(layout: &str) -> String {
        let (cols, rows) = (120u32, 90u32);
        let n = flag_layout_shapes(layout.into(), W, H).len();
        let mut sums = vec![(0u32, 0.0f64, 0.0f64); n];
        for row in 0..rows {
            for col in 0..cols {
                let fx = (f64::from(col) + 0.5) / f64::from(cols);
                let fy = (f64::from(row) + 0.5) / f64::from(rows);
                let i = at(layout, fx, fy).unwrap() as usize;
                sums[i].0 += 1;
                sums[i].1 += fx;
                sums[i].2 += fy;
            }
        }
        sums.iter()
            .map(|(count, x, y)| {
                let c = f64::from((*count).max(1));
                format!(
                    "{:.2}@{:.2},{:.2}",
                    f64::from(*count) / f64::from(cols * rows),
                    x / c,
                    y / c
                )
            })
            .collect::<Vec<_>>()
            .join(" ")
    }

    /// Pinned from the shapes as moved from Swift (which had drawn them
    /// since the outline mode shipped).
    const FINGERPRINTS: [(&str, &str); 26] = [
        ("plain", "1.00@0.50,0.50"),
        ("h2", "0.50@0.50,0.25 0.50@0.50,0.75"),
        ("h3", "0.33@0.50,0.17 0.33@0.50,0.50 0.33@0.50,0.83"),
        (
            "h4",
            "0.24@0.50,0.12 0.26@0.50,0.37 0.24@0.50,0.62 0.26@0.50,0.87",
        ),
        (
            "h5",
            "0.20@0.50,0.10 0.20@0.50,0.30 0.20@0.50,0.50 0.20@0.50,0.70 0.20@0.50,0.90",
        ),
        ("v2", "0.50@0.25,0.50 0.50@0.75,0.50"),
        ("v3", "0.33@0.17,0.50 0.33@0.50,0.50 0.33@0.83,0.50"),
        ("nordic", "0.71@0.52,0.50 0.29@0.45,0.50"),
        (
            "nordic-bordered",
            "0.56@0.54,0.50 0.22@0.46,0.50 0.22@0.44,0.50",
        ),
        ("cross", "0.82@0.50,0.50 0.18@0.50,0.50"),
        (
            "cross-quartered",
            "0.19@0.22,0.21 0.19@0.78,0.21 0.19@0.22,0.79 0.19@0.78,0.79 0.25@0.50,0.50",
        ),
        (
            "quarters",
            "0.25@0.25,0.25 0.25@0.75,0.25 0.25@0.25,0.75 0.25@0.75,0.75",
        ),
        ("disc", "0.79@0.50,0.50 0.21@0.50,0.50"),
        (
            "h3-disc",
            "0.33@0.50,0.16 0.25@0.50,0.50 0.33@0.50,0.84 0.09@0.50,0.50",
        ),
        ("tri-h2", "0.39@0.60,0.23 0.39@0.60,0.77 0.23@0.15,0.50"),
        (
            "tri-h3",
            "0.29@0.56,0.16 0.24@0.64,0.50 0.29@0.56,0.84 0.17@0.12,0.50",
        ),
        (
            "tri-h5",
            "0.18@0.54,0.10 0.15@0.63,0.30 0.12@0.70,0.50 0.15@0.63,0.70 0.18@0.54,0.90 0.23@0.15,0.50",
        ),
        ("bar-h2", "0.33@0.17,0.50 0.33@0.67,0.25 0.33@0.67,0.75"),
        (
            "bar-h3",
            "0.25@0.12,0.50 0.25@0.62,0.17 0.25@0.62,0.50 0.25@0.62,0.83",
        ),
        ("saltire", "0.33@0.50,0.50 0.31@0.50,0.50 0.35@0.50,0.50"),
        ("diagonal", "0.35@0.28,0.28 0.30@0.50,0.50 0.35@0.72,0.72"),
        (
            "diagonal-down",
            "0.35@0.72,0.28 0.30@0.50,0.50 0.35@0.28,0.72",
        ),
        ("diagonal-split", "0.50@0.33,0.33 0.50@0.67,0.67"),
        ("canton", "0.75@0.58,0.58 0.25@0.25,0.25"),
        ("canton-h2", "0.31@0.69,0.25 0.50@0.50,0.75 0.19@0.19,0.25"),
        ("diamond", "0.65@0.50,0.50 0.25@0.50,0.50 0.10@0.50,0.50"),
    ];

    #[test]
    fn every_layouts_shapes_are_pinned() {
        for (layout, expected) in FINGERPRINTS {
            assert_eq!(fingerprint(layout), expected, "{layout}");
        }
        assert_eq!(FINGERPRINTS.map(|(l, _)| l), FLAG_LAYOUTS.map(|(l, _)| l));
    }

    #[test]
    fn every_layout_has_as_many_regions_as_the_grading_expects() {
        for (layout, count) in FLAG_LAYOUTS {
            assert_eq!(
                flag_layout_shapes(layout.into(), W, H).len() as u32,
                count,
                "{layout}"
            );
        }
    }

    #[test]
    fn an_unknown_layout_is_one_plain_region() {
        assert_eq!(
            flag_layout_shapes("nope".into(), W, H),
            flag_layout_shapes("plain".into(), W, H)
        );
        assert_eq!(at("nope", 0.5, 0.5), Some(0));
    }

    #[test]
    fn a_tap_paints_the_topmost_region() {
        // The cross sits on the field; the disc on the middle stripe.
        assert_eq!(at("nordic", 0.36, 0.5), Some(1));
        assert_eq!(at("nordic", 0.9, 0.1), Some(0));
        assert_eq!(at("nordic-bordered", 0.36, 0.5), Some(2));
        assert_eq!(at("nordic-bordered", 0.43, 0.2), Some(1), "the border");
        assert_eq!(at("h3-disc", 0.5, 0.5), Some(3));
        assert_eq!(at("h3-disc", 0.1, 0.5), Some(1));
        assert_eq!(at("tri-h2", 0.05, 0.5), Some(2));
        assert_eq!(at("diamond", 0.5, 0.5), Some(2));
        assert_eq!(at("diamond", 0.5, 0.2), Some(1));
        assert_eq!(at("diamond", 0.05, 0.05), Some(0));
    }

    #[test]
    fn the_saltire_band_runs_corner_to_corner() {
        assert_eq!(at("saltire", 0.5, 0.5), Some(2));
        assert_eq!(at("saltire", 0.25, 0.25), Some(2));
        assert_eq!(at("saltire", 0.5, 0.1), Some(0), "top triangle");
        assert_eq!(at("saltire", 0.1, 0.5), Some(1), "side triangle");
    }

    #[test]
    fn the_two_diagonals_are_mirror_images() {
        for (fx, fy) in [(0.1, 0.1), (0.5, 0.5), (0.9, 0.9), (0.2, 0.7), (0.8, 0.3)] {
            assert_eq!(
                at("diagonal", fx, fy),
                at("diagonal-down", 1.0 - fx, fy),
                "({fx}, {fy})"
            );
        }
    }

    /// Width and height of a polygon's bounding box.
    fn extent(shape: &FlagShape) -> (f64, f64) {
        let FlagShape::Polygon { xs, ys } = shape else {
            panic!("expected a polygon")
        };
        let span = |v: &[f64]| {
            v.iter().cloned().fold(f64::MIN, f64::max) - v.iter().cloned().fold(f64::MAX, f64::min)
        };
        (span(xs), span(ys))
    }

    #[test]
    fn crosses_and_cantons_keep_their_proportions_on_any_flag() {
        // The upright of a cross is as thick as its bar, and the canton of
        // "canton-h2" is square, whatever the flag's shape (not just 4:3).
        for (w, h) in [
            (400.0, 300.0),
            (600.0, 300.0),
            (300.0, 300.0),
            (200.0, 320.0),
        ] {
            for (layout, region) in [
                ("nordic", 1),
                ("nordic-bordered", 1),
                ("nordic-bordered", 2),
                ("cross", 1),
                ("cross-quartered", 4),
            ] {
                let r = &flag_layout_shapes(layout.into(), w, h)[region];
                let (upright, bar) = (extent(&r.parts[0]).0, extent(&r.parts[1]).1);
                assert!((upright - bar).abs() < 1e-9, "{layout} {w}x{h}");
            }
            let canton = flag_layout_shapes("canton-h2".into(), w, h).pop().unwrap();
            let (cw, ch) = extent(&canton.parts[0]);
            assert!(
                (cw - ch).abs() < 1e-9 && (cw - h / 2.0).abs() < 1e-9,
                "canton-h2 {w}x{h}"
            );
        }
    }

    #[test]
    fn a_flag_with_no_size_has_no_region_to_paint() {
        for (layout, _) in FLAG_LAYOUTS {
            for (w, h) in [(0.0, 0.0), (0.0, 100.0), (100.0, 0.0), (f64::NAN, f64::NAN)] {
                assert_eq!(
                    flag_region_at(layout.into(), w, h, 0.0, 0.0),
                    None,
                    "{layout}"
                );
            }
        }
    }

    #[test]
    fn off_the_flag_is_no_region() {
        assert_eq!(at("h3", -0.1, 0.5), None);
        assert_eq!(at("h3", 0.5, 1.1), None);
        // No stripe runs past the edge of the flag.
        for layout in ["v2", "v3", "bar-h2", "bar-h3", "h3"] {
            assert_eq!(at(layout, 1.05, 0.5), None, "{layout}");
        }
    }

    proptest! {
        #[test]
        fn every_point_on_the_flag_is_in_some_region(
            pick in 0..FLAG_LAYOUTS.len(),
            fx in 0.001..0.999f64, fy in 0.001..0.999f64,
            w in 50.0..1000.0f64, aspect in 0.4..1.6f64,
        ) {
            let (layout, count) = FLAG_LAYOUTS[pick];
            let h = w * aspect;
            let region = flag_region_at(layout.into(), w, h, fx * w, fy * h);
            prop_assert!(region.is_some_and(|r| r < count), "{} at ({}, {}): {:?}", layout, fx, fy, region);
        }

        #[test]
        fn shapes_scale_with_the_flag(pick in 0..FLAG_LAYOUTS.len(), fx in 0.01..0.99f64, fy in 0.01..0.99f64, scale in 0.5..4.0f64) {
            let layout = FLAG_LAYOUTS[pick].0;
            let a = flag_region_at(layout.into(), W, H, fx * W, fy * H);
            let b = flag_region_at(layout.into(), W * scale, H * scale, fx * W * scale, fy * H * scale);
            prop_assert_eq!(a, b);
        }
    }
}
