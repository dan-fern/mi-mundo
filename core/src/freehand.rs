//! Grading a freehand flag drawing (requirements §3.3, step 3): the kid
//! draws the whole flag on a blank canvas. The app shrinks the real flag
//! and the drawing to the same small grid of pixels; this module names each
//! pixel's paint-box colour and compares the two.
//!
//! Lenient on purpose (owner: "especially lenient on emblems and difficult
//! things to draw"):
//! - **Emblems and small details are never graded.** When the flag has an
//!   outline (FlagLayouts.json), every pixel where the real flag differs
//!   from its plain outline is detail, and is skipped along with its
//!   neighbours. Colours covering under [`MINOR_SHARE_PERCENT`] of the grid
//!   are skipped too (stars, fimbriations), unless they are main colours of
//!   the flag: that much of the picture at full size, so a thin band the
//!   grid blurs still counts. Emblems with no outline to mask them out are
//!   written down in [`UNMARKED_COLOURS`].
//! - **Placement is approximate.** A pixel counts if the drawing's colour
//!   is anywhere in the real flag's 3×3 neighbourhood there, so wobbly
//!   edges are fine.
//! - **Close shades count** (blue/light blue, red/maroon), as in the outline.
//! - Right means [`PASS_PERCENT`] of the graded pixels match, every main
//!   colour shows up in at least half of its own area, and no big patch of
//!   the drawing is a colour the flag doesn't have at all (a white cross on
//!   a flag with no white). Emblem colours count as the flag's, so drawing
//!   the emblem never hurts.
//!
//! - **Many thin stripes need their structure.** The 3×3 slack and the
//!   75% bar are too kind to flags of many thin stripes (Greece, the US,
//!   Uruguay, Malaysia, Liberia): plain blue and white halves match about
//!   three quarters of Greece. So a *stripe flag* (one that changes colour
//!   at least [`MIN_STRIPE_CHANGES`] times along a line across it, and
//!   [`STRIPE_DIRECTION_RATIO`] times as often that way as the other) needs
//!   a drawing that changes colour along the same lines at least half as
//!   many times, rounded up, but never more than
//!   [`MAX_STRIPE_CHANGES_NEEDED`]. The cap is for the many-stripe flags: a
//!   kid's 5 or 6 clear stripes for the US's 13 or Malaysia's 14 is a
//!   sensible drawing and passes, as do 5 for Greece's 9; plain halves,
//!   thirds or four stripes don't. Flags with a Union Jack, a cross, rays
//!   or an emblem change colour both ways and are left alone. The flags the
//!   rule may apply to are written down in [`STRIPE_FLAGS`].
//!
//!   How changes are counted ([`stripe_changes`]): down each column and
//!   along each row, in the number of changes that a share of the lines
//!   reach (a percentile). For the real flag that is the busiest quarter
//!   (75th percentile): the busiest line alone would let one noisy row of
//!   a blurred flag switch the rule on, and the median would miss stripes
//!   that run beside a canton. For the drawing it is the median: the
//!   stripes must show in at least half the lines, so a canton full of
//!   bars or stars can't stand in for them (a faithful drawing has the
//!   stripes below the canton too). Emblem and detail cells are skipped,
//!   one-cell runs are ignored, and close shades are one colour.
//!
//! A drawing that isn't right can still earn part of the points
//! ([`DrawCredit`], owner's rule): a mirror image (France drawn backwards,
//! or upside down) earns ¾, and one with all the flag's colours but in the
//! wrong places earns ½.

use crate::flags::{PALETTE, flag_colours_match};

/// Share of graded pixels that must match.
pub const PASS_PERCENT: u32 = 75;
/// Colours smaller than this share of the flag are details, not graded.
pub const MINOR_SHARE_PERCENT: u32 = 6;
/// A main colour must match in at least this share of its own area.
pub const COLOUR_PRESENT_PERCENT: u32 = 50;
/// A flag is a stripe flag when its colour changes at least this many times
/// along a line across it (5 changes are 6 stripes), and at least
/// [`STRIPE_DIRECTION_RATIO`] times as often one way as the other. Measured
/// on the bundled flags: 5 keeps out the five-band flags (Costa Rica,
/// Thailand), which the colours and the slack already grade well.
pub const MIN_STRIPE_CHANGES: u32 = 5;
/// The stripes run one way: the flag changes colour at least this many
/// times as often down its columns as along its rows, or the reverse. A
/// Union Jack, a cross, rays or a chequerboard change both ways and aren't
/// stripes.
pub const STRIPE_DIRECTION_RATIO: u32 = 2;
/// A drawing of a stripe flag never needs more than this many changes (5
/// stripes), however many the flag has.
pub const MAX_STRIPE_CHANGES_NEEDED: u32 = 4;
/// A flag's stripes show in the busiest quarter of its lines (a canton
/// covers part of it), so its changes are counted at the 75th percentile.
const FLAG_STRIPE_PERCENTILE: usize = 75;
/// A drawing's stripes must show in at least half of its lines, so a
/// canton decorated with bars or stars can't stand in for stripes.
const DRAWING_STRIPE_PERCENTILE: usize = 50;
/// "No colour" in a classified grid (transparent, nothing drawn).
pub const BLANK: u8 = 255;

/// Typical shades of each paint-box colour (same order as [`PALETTE`]),
/// used to name a pixel's colour. Matches tools/check-flag-layouts.py.
const SHADES: [&[(u8, u8, u8)]; 9] = [
    &[
        (206, 17, 38),
        (237, 41, 57),
        (218, 41, 28),
        (200, 16, 46),
        (239, 51, 64),
    ],
    &[(138, 21, 56), (158, 49, 54), (141, 27, 61)],
    &[
        (224, 82, 6),
        (255, 130, 0),
        (255, 153, 51),
        (242, 168, 0),
        (247, 127, 0),
    ],
    &[
        (252, 209, 22),
        (255, 206, 0),
        (254, 223, 0),
        (255, 221, 0),
        (255, 196, 0),
    ],
    &[
        (0, 140, 69),
        (0, 122, 61),
        (0, 155, 58),
        (0, 106, 78),
        (20, 181, 58),
        (0, 150, 57),
        (1, 65, 28),
    ],
    &[
        (180, 215, 244),
        (24, 195, 223),
        (116, 172, 223),
        (106, 206, 255),
        (65, 137, 221),
        (0, 153, 204),
        (0, 173, 216),
    ],
    &[
        (45, 42, 74),
        (0, 56, 147),
        (0, 40, 104),
        (0, 87, 183),
        (0, 35, 149),
        (0, 47, 108),
        (0, 82, 147),
    ],
    &[(255, 255, 255), (245, 245, 245)],
    &[(0, 0, 0), (35, 31, 32)],
];

/// Colours in particular flag pictures that the nearest shade would call
/// something a person wouldn't, with the paint-box colour they are. Only a
/// pixel that is all but exactly one of these counts, so the blur between
/// two colours is named as it always was. Matches
/// tools/check-flag-layouts.py.
const FLAG_COLOURS: [((u8, u8, u8), &str); 12] = [
    ((189, 61, 68), "red"),       // United States
    ((222, 57, 8), "red"),        // Uganda
    ((165, 25, 49), "red"),       // Thailand
    ((255, 178, 13), "yellow"),   // Nauru
    ((254, 199, 74), "yellow"),   // Kiribati
    ((211, 174, 59), "yellow"),   // Montenegro
    ((207, 162, 55), "yellow"),   // Montenegro's eagle, shaded
    ((208, 166, 80), "yellow"),   // Kosovo
    ((62, 94, 185), "blue"),      // Eswatini
    ((58, 117, 196), "blue"),     // Gabon
    ((0, 115, 206), "blue"),      // Estonia
    ((0, 119, 139), "lightblue"), // Bahamas
];

/// How far (squared RGB distance) a pixel may be from a [`FLAG_COLOURS`]
/// entry and still be it: a rounding step or so in each channel.
const FLAG_COLOUR_TOLERANCE: i32 = 100;

/// The nearest paint-box colour (index into [`PALETTE`]) of an RGB colour.
pub fn nearest_paint(r: u8, g: u8, b: u8) -> u8 {
    let dist = |(sr, sg, sb): (u8, u8, u8)| {
        let d = |a: u8, b: u8| (i32::from(a) - i32::from(b)).pow(2);
        d(r, sr) + d(g, sg) + d(b, sb)
    };
    if let Some(&(_, name)) = FLAG_COLOURS
        .iter()
        .find(|(colour, _)| dist(*colour) <= FLAG_COLOUR_TOLERANCE)
    {
        return PALETTE.iter().position(|c| *c == name).unwrap() as u8;
    }
    let mut best = (0u8, i32::MAX);
    for (i, shades) in SHADES.iter().enumerate() {
        for shade in *shades {
            let d = dist(*shade);
            if d < best.1 {
                best = (i as u8, d);
            }
        }
    }
    best.0
}

/// Names each pixel of an RGBA buffer (4 bytes a pixel) by paint-box
/// colour index; mostly transparent pixels are [`BLANK`].
#[uniffi::export]
pub fn classify_pixels(rgba: Vec<u8>) -> Vec<u8> {
    // Flag pictures are mostly runs of one colour, and naming a colour is
    // slow next to comparing it (full-size pictures have 76,800 pixels), so
    // each run of one colour is named once.
    let pixels: Vec<&[u8]> = rgba.chunks_exact(4).collect();
    pixels
        .chunk_by(|a, b| a == b)
        .flat_map(|run| {
            let p = run[0];
            let name = if p[3] < 128 {
                BLANK
            } else {
                nearest_paint(p[0], p[1], p[2])
            };
            std::iter::repeat_n(name, run.len())
        })
        .collect()
}

/// How much of a right answer a drawing earns.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum DrawCredit {
    /// Right: full points.
    Full,
    /// Right if flipped left-to-right or upside down: ¾ of the points.
    Mirrored,
    /// Every main colour of the flag, in big enough patches, and no colour
    /// the flag doesn't have, but not in the right places: ½ of the points.
    Colours,
    /// Nothing.
    None,
}

/// The share of the points a [`DrawCredit`] earns, in percent.
#[uniffi::export]
pub fn draw_credit_percent(credit: DrawCredit) -> u32 {
    match credit {
        DrawCredit::Full => 100,
        DrawCredit::Mirrored => 75,
        DrawCredit::Colours => 50,
        DrawCredit::None => 0,
    }
}

/// A main colour counts as "there" for [`DrawCredit::Colours`] when the
/// drawing has at least this share of the flag's area of it. High enough
/// that a dab or two of each colour on a blank canvas isn't "all the
/// colours" (blank counts as white).
pub const COLOURS_CREDIT_SHARE_PERCENT: u32 = 60;

/// How a freehand drawing did.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FreehandGrade {
    /// Share of graded pixels that matched, 0–100.
    pub score_percent: u32,
    /// Main colours of the flag the drawing is missing (paint-box names).
    pub missing_colours: Vec<String>,
    /// Colours drawn over a big patch that the flag doesn't have at all.
    pub extra_colours: Vec<String>,
    /// Pixels that were graded and didn't match (for showing where).
    pub wrong_cells: Vec<bool>,
    /// Right: the same as `credit == DrawCredit::Full`.
    pub correct: bool,
    /// How much of a right answer it earns.
    pub credit: DrawCredit,
}

fn matches(a: u8, b: u8) -> bool {
    if a == BLANK || b == BLANK {
        return false;
    }
    a == b
        || flag_colours_match(
            PALETTE[a as usize].to_string(),
            PALETTE[b as usize].to_string(),
        )
}

/// A value that isn't a paint-box colour counts as blank.
fn clean_cells(cells: Vec<u8>) -> Vec<u8> {
    cells
        .into_iter()
        .map(|c| {
            if (c as usize) < PALETTE.len() {
                c
            } else {
                BLANK
            }
        })
        .collect()
}

/// Grades a drawing against the real flag, both classified
/// ([`classify_pixels`]) on the same `width`×`height` grid. A blank pixel
/// in the drawing counts as white (the canvas is white).
///
/// `outline` is the flag's plain outline (regions in their colours, no
/// emblem) on the same grid, or empty if the flag has none: pixels where
/// the real flag differs from it are emblem or detail and aren't graded.
#[uniffi::export]
pub fn grade_freehand(
    flag: String,
    reference: Vec<u8>,
    main_colours: Vec<String>,
    drawing: Vec<u8>,
    outline: Vec<u8>,
    width: u32,
    height: u32,
) -> FreehandGrade {
    let (w, h) = (width as usize, height as usize);
    // Called from the app: never panic. Sizes that don't fit the buffers
    // fail without allocating for them, and a value that isn't a paint-box
    // colour counts as blank.
    if w.checked_mul(h) != Some(reference.len()) {
        return failed(0);
    }
    let (reference, drawing, outline) = (
        clean_cells(reference),
        clean_cells(drawing),
        clean_cells(outline),
    );
    let marking = Marking::new(&flag, &main_colours);
    let mut grade = grade_as_drawn(&marking, &reference, &drawing, &outline, w, h);
    // A drawing or outline of the wrong size earns nothing more.
    let bad_outline = !outline.is_empty() && outline.len() != w * h;
    if grade.correct || drawing.len() != w * h || bad_outline {
        return grade;
    }
    let flipped = |flip: fn(usize, usize, usize, usize) -> usize| -> Vec<u8> {
        (0..w * h)
            .map(|i| drawing[flip(i % w, i / w, w, h)])
            .collect()
    };
    let left_right = flipped(|x, y, w, _| y * w + (w - 1 - x));
    let upside_down = flipped(|x, y, w, h| (h - 1 - y) * w + x);
    grade.credit = if grade_as_drawn(&marking, &reference, &left_right, &outline, w, h).correct
        || grade_as_drawn(&marking, &reference, &upside_down, &outline, w, h).correct
    {
        DrawCredit::Mirrored
    } else if has_the_colours(
        &marking,
        &reference,
        &drawing,
        &emblem_mask(&reference, &outline, w, h),
        &grade,
    ) {
        DrawCredit::Colours
    } else {
        DrawCredit::None
    };
    grade
}

/// Every main colour of the flag ([`flag_main_colours`]) is drawn
/// over at least [`COLOURS_CREDIT_SHARE_PERCENT`] of its own area,
/// anywhere, and nothing big is drawn in a colour the flag doesn't have.
/// The emblem doesn't count (owner, Nov 2026): a colour is measured only
/// outside it, so one that's only in the emblem needn't be drawn.
fn has_the_colours(
    marking: &Marking,
    reference: &[u8],
    drawing: &[u8],
    emblem: &[bool],
    grade: &FreehandGrade,
) -> bool {
    if !grade.extra_colours.is_empty() || drawing.iter().all(|&c| c == BLANK) {
        return false;
    }
    let white = PALETTE.iter().position(|c| *c == "white").unwrap() as u8;
    let outside: Vec<u8> = reference
        .iter()
        .zip(emblem)
        .map(|(&c, &e)| if e { BLANK } else { c })
        .collect();
    let area = colour_areas(&outside);
    let mut drawn = [0usize; 9];
    for &d in drawing {
        let d = if d == BLANK { white } else { d };
        if (d as usize) < drawn.len() {
            drawn[d as usize] += 1;
        }
    }
    let main: Vec<u8> = marking
        .main
        .iter()
        .copied()
        .filter(|c| outside.contains(c))
        .collect();
    // A flag with no main colour (bad input) has no colours to get right.
    !main.is_empty()
        && main.iter().all(|&c| {
            let have: usize = (0..9u8)
                .filter(|&d| matches(c, d))
                .map(|d| drawn[d as usize])
                .sum();
            have * 100 >= area[c as usize] * COLOURS_CREDIT_SHARE_PERCENT as usize
        })
}

/// Cell `i` of a `w`×`h` grid and the up to 8 around it, clipped at the edges.
fn neighbours(i: usize, w: usize, h: usize) -> impl Iterator<Item = usize> {
    let (x, y) = (i % w, i / w);
    let xs = x.saturating_sub(1)..=(x + 1).min(w - 1);
    (y.saturating_sub(1)..=(y + 1).min(h - 1))
        .flat_map(move |ny| xs.clone().map(move |nx| ny * w + nx))
}

/// The emblem: where the real flag isn't its plain outline, and around it.
/// All false without an outline. Sizes must already match.
fn emblem_mask(reference: &[u8], outline: &[u8], w: usize, h: usize) -> Vec<bool> {
    let mut emblem = vec![false; reference.len()];
    if !outline.is_empty() {
        for i in 0..reference.len() {
            if !matches(reference[i], outline[i]) {
                for j in neighbours(i, w, h) {
                    emblem[j] = true;
                }
            }
        }
    }
    emblem
}

/// How many cells of the grid are each paint-box colour.
fn colour_areas(cells: &[u8]) -> [usize; 9] {
    let mut area = [0usize; 9];
    for &c in cells {
        if (c as usize) < area.len() {
            area[c as usize] += 1;
        }
    }
    area
}

/// The flags the thin-stripe rule may apply to: Greece, Liberia, Malaysia,
/// Uganda, Uruguay, the US and Zimbabwe. Written down, not worked out from
/// the picture alone: redrawn pictures put waves, rays and ensigns over the
/// count too (Kiribati, Eswatini, Fiji, …), and there a kid's sensible
/// drawing with fewer bands should still pass.
const STRIPE_FLAGS: [&str; 7] = ["gr", "lr", "my", "ug", "us", "uy", "zw"];

/// An emblem's colours on a flag with no outline to mark the emblem out:
/// hinted, but they needn't be drawn.
const UNMARKED_COLOURS: [(&str, &str); 5] = [
    ("bn", "red"),    // Brunei's crest
    ("kh", "white"),  // Cambodia's temple
    ("ki", "yellow"), // Kiribati's sun
    ("sz", "white"),  // Eswatini's shield
    ("sz", "black"),  // Eswatini's shield
];

/// What the grader knows about a flag besides its grid.
struct Marking {
    /// Its main colours ([`flag_main_colours`]): marked however little of
    /// the grid they keep, and the ones half points ask for.
    main: Vec<u8>,
    /// Never marked ([`UNMARKED_COLOURS`]).
    unmarked: Vec<u8>,
    /// Whether the thin-stripe rule may apply.
    stripes: bool,
}

impl Marking {
    /// `flag` is its two-letter code, lower case.
    fn new(flag: &str, main_colours: &[String]) -> Self {
        let unmarked: Vec<u8> = (0..9u8)
            .filter(|&c| UNMARKED_COLOURS.contains(&(flag, PALETTE[c as usize])))
            .collect();
        Marking {
            main: (0..9u8)
                .filter(|&c| main_colours.iter().any(|m| m == PALETTE[c as usize]))
                .filter(|c| !unmarked.contains(c))
                .collect(),
            unmarked,
            stripes: STRIPE_FLAGS.contains(&flag),
        }
    }
}

/// The main colours of a picture (palette indices, in palette order): each
/// covers at least [`MINOR_SHARE_PERCENT`] of it.
fn main_colours(reference: &[u8]) -> Vec<u8> {
    let area = colour_areas(reference);
    (0..9u8)
        .filter(|&c| {
            let a = area[c as usize];
            a > 0 && a * 100 >= reference.len() * MINOR_SHARE_PERCENT as usize
        })
        .collect()
}

/// The colour hint on the drawing pad: the flag's main colours (paint-box
/// names, in paint-box order), the ones the grader marks. `picture` is the
/// real flag at its full size, classified ([`classify_pixels`]): shrunk to
/// the grading grid, thin bands blur into colours the flag doesn't have
/// and drop under the share they really cover. Small details aren't
/// marked, so they aren't given away either.
#[uniffi::export]
pub fn flag_main_colours(picture: Vec<u8>) -> Vec<String> {
    main_colours(&picture)
        .into_iter()
        .map(|c| PALETTE[c as usize].to_string())
        .collect()
}

/// Cells that aren't graded: the emblem, and details. A detail is a colour
/// under [`MINOR_SHARE_PERCENT`] of the grid that isn't a main colour of
/// the flag either (a thin band blurred by shrinking still is one).
fn ungraded(marking: &Marking, reference: &[u8], emblem: &[bool]) -> Vec<bool> {
    let on_grid = main_colours(reference);
    reference
        .iter()
        .zip(emblem)
        .map(|(c, &e)| {
            let counts = on_grid.contains(c) || marking.main.contains(c);
            e || marking.unmarked.contains(c) || !counts
        })
        .collect()
}

/// Which way the lines run when counting colour changes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Lines {
    /// Down each column: the changes of horizontal stripes.
    Columns,
    /// Along each row: the changes of vertical stripes.
    Rows,
}

/// How many times the colour changes along a line across the grid, as the
/// number that at least a quarter of the lines reach (the 75th percentile:
/// see the module docs for why). Cells in `skip` are left out (the line
/// closes up over them), one-cell runs are ignored (a blurred edge, a stray
/// dot), and close shades are the same colour. 0 for an empty grid.
fn stripe_changes(cells: &[u8], skip: &[bool], w: usize, h: usize, direction: Lines) -> usize {
    stripe_changes_at(cells, skip, w, h, direction, FLAG_STRIPE_PERCENTILE)
}

/// [`stripe_changes`] at another percentile: the number of changes that
/// at least `100 - percentile` percent of the lines reach.
fn stripe_changes_at(
    cells: &[u8],
    skip: &[bool],
    w: usize,
    h: usize,
    direction: Lines,
    percentile: usize,
) -> usize {
    let (lines, len) = match direction {
        Lines::Columns => (w, h),
        Lines::Rows => (h, w),
    };
    let mut counts: Vec<usize> = (0..lines)
        .map(|line| {
            // Runs of one colour as (colour, length).
            let mut runs: Vec<(u8, usize)> = Vec::new();
            for k in 0..len {
                let i = match direction {
                    Lines::Columns => k * w + line,
                    Lines::Rows => line * w + k,
                };
                if skip[i] {
                    continue;
                }
                match runs.last_mut() {
                    Some((c, n)) if matches(*c, cells[i]) => *n += 1,
                    _ => runs.push((cells[i], 1)),
                }
            }
            let mut changes = 0;
            let mut last: Option<u8> = None;
            for (c, _) in runs.into_iter().filter(|&(_, n)| n >= 2) {
                if last.is_some_and(|l| !matches(l, c)) {
                    changes += 1;
                }
                last = Some(c);
            }
            changes
        })
        .collect();
    counts.sort_unstable();
    counts.get(lines * percentile / 100).copied().unwrap_or(0)
}

/// The direction a stripe flag must be drawn in stripes along, and how
/// many changes the drawing needs that way: half the flag's, rounded up, at
/// most [`MAX_STRIPE_CHANGES_NEEDED`]. `None` for a flag that isn't one.
fn stripe_demand(reference: &[u8], skip: &[bool], w: usize, h: usize) -> Option<(Lines, usize)> {
    let down = stripe_changes(reference, skip, w, h, Lines::Columns);
    let along = stripe_changes(reference, skip, w, h, Lines::Rows);
    let (lines, changes, other) = if down >= along {
        (Lines::Columns, down, along)
    } else {
        (Lines::Rows, along, down)
    };
    let stripes = changes >= MIN_STRIPE_CHANGES as usize
        && changes >= other * STRIPE_DIRECTION_RATIO as usize;
    stripes.then(|| {
        let needed = changes.div_ceil(2).min(MAX_STRIPE_CHANGES_NEEDED as usize);
        (lines, needed)
    })
}

/// How a real flag's colour changes along its lines (see
/// [`stripe_changes`]), and what the stripe rule asks of a drawing of it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct StripeChanges {
    /// Changes down a column (horizontal stripes).
    pub down_columns: u32,
    /// Changes along a row (vertical stripes).
    pub along_rows: u32,
    /// The changes a drawing needs along the stripes: 0 if the flag isn't
    /// a stripe flag and the rule is off for it.
    pub drawing_needs: u32,
}

/// A real flag's colour changes, for finding which flags the stripe rule
/// is on for. `reference` is the real flag, classified, and `outline` its
/// plain outline or empty, as for [`grade_freehand`]. Zeros if the sizes
/// don't fit.
#[uniffi::export]
pub fn flag_stripe_changes(
    flag: String,
    reference: Vec<u8>,
    main_colours: Vec<String>,
    outline: Vec<u8>,
    width: u32,
    height: u32,
) -> StripeChanges {
    let none = StripeChanges {
        down_columns: 0,
        along_rows: 0,
        drawing_needs: 0,
    };
    let (w, h) = (width as usize, height as usize);
    let (reference, outline) = (clean_cells(reference), clean_cells(outline));
    if w.checked_mul(h) != Some(reference.len()) || w == 0 {
        return none;
    }
    if !outline.is_empty() && outline.len() != reference.len() {
        return none;
    }
    let marking = Marking::new(&flag, &main_colours);
    let skip = ungraded(
        &marking,
        &reference,
        &emblem_mask(&reference, &outline, w, h),
    );
    let count = |d| stripe_changes(&reference, &skip, w, h, d) as u32;
    StripeChanges {
        down_columns: count(Lines::Columns),
        along_rows: count(Lines::Rows),
        drawing_needs: stripe_demand(&reference, &skip, w, h)
            .filter(|_| marking.stripes)
            .map_or(0, |(_, n)| n as u32),
    }
}

/// The fewest colour changes of a stripe flag ([`MIN_STRIPE_CHANGES`]).
#[uniffi::export]
pub fn stripe_flag_min_changes() -> u32 {
    MIN_STRIPE_CHANGES
}

/// Not right, with `n` unmarked cells.
fn failed(n: usize) -> FreehandGrade {
    FreehandGrade {
        score_percent: 0,
        missing_colours: Vec::new(),
        extra_colours: Vec::new(),
        wrong_cells: vec![false; n],
        correct: false,
        credit: DrawCredit::None,
    }
}

/// Grades the drawing as it is (no flipping).
fn grade_as_drawn(
    marking: &Marking,
    reference: &[u8],
    drawing: &[u8],
    outline: &[u8],
    w: usize,
    h: usize,
) -> FreehandGrade {
    let n = w * h;
    let fail = failed;
    if n == 0
        || reference.len() != n
        || drawing.len() != n
        || (!outline.is_empty() && outline.len() != n)
    {
        return fail(0);
    }
    // Nothing drawn at all is never right.
    if drawing.iter().all(|&c| c == BLANK) {
        return fail(n);
    }
    let white = PALETTE.iter().position(|c| *c == "white").unwrap() as u8;
    let drawn = |i: usize| {
        if drawing[i] == BLANK {
            white
        } else {
            drawing[i]
        }
    };
    // The emblem area is detail: anything drawn there is fine.
    let emblem = emblem_mask(reference, outline, w, h);
    let skip = ungraded(marking, reference, &emblem);

    let mut graded = 0usize;
    let mut matched = 0usize;
    let mut per_colour = [(0usize, 0usize); 9]; // (graded, matched)
    let mut wrong_cells = vec![false; n];
    for i in 0..n {
        if skip[i] {
            continue;
        }
        graded += 1;
        let c = reference[i] as usize;
        per_colour[c].0 += 1;
        if neighbours(i, w, h).any(|j| matches(reference[j], drawn(i))) {
            matched += 1;
            per_colour[c].1 += 1;
        } else {
            wrong_cells[i] = true;
        }
    }
    if graded == 0 {
        return fail(n);
    }
    let score_percent = (matched * 100 / graded) as u32;
    let missing_colours: Vec<String> = per_colour
        .iter()
        .enumerate()
        // A colour that isn't a main one (blur) counts in the score only.
        .filter(|(i, _)| marking.main.contains(&(*i as u8)))
        .filter(|(_, (g, m))| *g > 0 && m * 100 < g * COLOUR_PRESENT_PERCENT as usize)
        .map(|(i, _)| PALETTE[i].to_string())
        .collect();
    // Big patches, outside the emblem, of a colour the flag has nowhere.
    let mut drawn_area = [0usize; 9];
    for i in (0..n).filter(|&i| !emblem[i]) {
        drawn_area[drawn(i) as usize] += 1;
    }
    let extra_colours: Vec<String> = (0..9u8)
        .filter(|&c| drawn_area[c as usize] * 100 >= n * MINOR_SHARE_PERCENT as usize)
        .filter(|&c| !reference.iter().any(|&r| matches(r, c)))
        .map(|c| PALETTE[c as usize].to_string())
        .collect();
    let seen: Vec<u8> = (0..n).map(drawn).collect();
    let demand = stripe_demand(reference, &skip, w, h).filter(|_| marking.stripes);
    let stripes_drawn = demand.is_none_or(|(lines, needed)| {
        stripe_changes_at(&seen, &skip, w, h, lines, DRAWING_STRIPE_PERCENTILE) >= needed
    });
    let correct = score_percent >= PASS_PERCENT
        && missing_colours.is_empty()
        && extra_colours.is_empty()
        && stripes_drawn;
    FreehandGrade {
        correct,
        credit: if correct {
            DrawCredit::Full
        } else {
            DrawCredit::None
        },
        score_percent,
        missing_colours,
        extra_colours,
        wrong_cells,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    const W: usize = 48;
    const H: usize = 36;

    /// Untouched canvas, in `grid`.
    const BLANK_NAME: &str = "blank";

    fn idx(name: &str) -> u8 {
        if name == BLANK_NAME {
            return BLANK;
        }
        PALETTE.iter().position(|c| *c == name).unwrap() as u8
    }

    /// A grid painted by a function of (x, y) in 0..1.
    fn grid(f: impl Fn(f32, f32) -> &'static str) -> Vec<u8> {
        (0..W * H)
            .map(|i| idx(f((i % W) as f32 / W as f32, (i / W) as f32 / H as f32)))
            .collect()
    }

    fn france(x: f32, _: f32) -> &'static str {
        if x < 1.0 / 3.0 {
            "blue"
        } else if x < 2.0 / 3.0 {
            "white"
        } else {
            "red"
        }
    }

    fn grade(reference: &[u8], drawing: &[u8], outline: &[u8]) -> FreehandGrade {
        grade_freehand(
            "gr".into(),
            reference.to_vec(),
            flag_main_colours(reference.to_vec()),
            drawing.to_vec(),
            outline.to_vec(),
            W as u32,
            H as u32,
        )
    }

    #[test]
    fn a_perfect_copy_is_right() {
        let f = grid(france);
        let g = grade(&f, &f, &[]);
        assert!(g.correct);
        assert_eq!(g.score_percent, 100);
    }

    #[test]
    fn wobbly_edges_are_fine() {
        let f = grid(france);
        // Stripes a few percent off where they should be.
        let d = grid(|x, y| france(x + 0.04 * (y * 9.0).sin(), y));
        assert!(grade(&f, &d, &[]).correct);
    }

    #[test]
    fn white_left_blank_counts_as_white() {
        let f = grid(france);
        let d: Vec<u8> = f
            .iter()
            .map(|&c| if c == idx("white") { BLANK } else { c })
            .collect();
        assert!(grade(&f, &d, &[]).correct);
    }

    #[test]
    fn the_stripes_the_wrong_way_round_are_wrong() {
        let f = grid(france);
        let d = grid(|x, y| france(1.0 - x, y));
        let g = grade(&f, &d, &[]);
        assert!(!g.correct);
        assert!(g.score_percent < 50);
    }

    #[test]
    fn a_missing_stripe_is_named() {
        let f = grid(france);
        let d = grid(|x, y| if x < 1.0 / 3.0 { "red" } else { france(x, y) });
        let g = grade(&f, &d, &[]);
        assert!(!g.correct);
        assert_eq!(g.missing_colours, vec!["blue".to_string()]);
    }

    #[test]
    fn a_big_patch_of_a_colour_the_flag_lacks_is_wrong() {
        // Denmark (red, white cross) drawn for a plain red flag.
        let red = grid(|_, _| "red");
        let denmark = grid(|x, y| {
            if (x - 0.36).abs() < 0.06 || (y - 0.5).abs() < 0.08 {
                "white"
            } else {
                "red"
            }
        });
        let g = grade(&red, &denmark, &[]);
        assert!(!g.correct);
        assert_eq!(g.extra_colours, vec!["white".to_string()]);
    }

    #[test]
    fn drawing_the_emblem_in_its_own_colours_never_hurts() {
        let plain = |_: f32, _: f32| "red";
        let with_star = grid(|x, y| {
            if (x - 0.5).abs() < 0.1 && (y - 0.5).abs() < 0.12 {
                "yellow"
            } else {
                plain(x, y)
            }
        });
        let outline = grid(plain);
        // A star drawn bigger than the real one.
        let big_star = grid(|x, y| {
            if (x - 0.5).abs() < 0.2 && (y - 0.5).abs() < 0.22 {
                "yellow"
            } else {
                plain(x, y)
            }
        });
        assert!(grade(&with_star, &big_star, &outline).correct);
    }

    /// Nine alternating blue/white stripes, blue first (Greece's, without
    /// the canton).
    fn stripes9(_: f32, y: f32) -> &'static str {
        if (y * 9.0) as usize % 2 == 0 {
            "blue"
        } else {
            "white"
        }
    }

    #[test]
    fn thin_stripes_drawn_as_two_big_ones_are_wrong() {
        let f = grid(stripes9);
        let d = grid(|_, y| if y < 0.5 { "blue" } else { "white" });
        let g = grade(&f, &d, &[]);
        assert!(!g.correct, "{g:?}");
    }

    #[test]
    fn thin_stripes_copied_or_a_bit_off_are_right() {
        let f = grid(stripes9);
        assert!(grade(&f, &f, &[]).correct);
        let d = grid(|x, y| stripes9(x, y + 0.02 * (x * 9.0).sin()));
        assert!(grade(&f, &d, &[]).correct);
    }

    #[test]
    fn five_stripes_drawn_as_two_is_wrong() {
        // Thailand/Costa Rica style: red, white, blue(wide), white, red.
        let f = grid(|_, y| match (y * 6.0) as usize {
            0 | 5 => "red",
            1 | 4 => "white",
            _ => "blue",
        });
        let d = grid(|_, y| if y < 0.5 { "red" } else { "blue" });
        assert!(!grade(&f, &d, &[]).correct);
    }

    type Painter = Box<dyn Fn(f32, f32) -> &'static str>;

    /// `n` equal stripes down the flag, `first` then `second`, with an
    /// optional `(width, height, colour)` canton (stars and suns are
    /// stood in for by a white cross).
    fn striped(
        n: usize,
        (first, second): (&'static str, &'static str),
        canton: Option<(f32, f32, &'static str)>,
    ) -> Painter {
        Box::new(move |x, y| match canton {
            Some((cw, ch, colour)) if x < cw && y < ch => {
                if (x / cw - 0.5).abs() < 0.08 || (y / ch - 0.5).abs() < 0.08 {
                    "white"
                } else {
                    colour
                }
            }
            _ if ((y * n as f32) as usize).is_multiple_of(2) => first,
            _ => second,
        })
    }

    /// A thin-stripe flag, its stripe count, and the crudest drawing of it
    /// a kid might hand in: two plain halves, with the canton blocked in.
    struct ThinFlag {
        name: &'static str,
        stripes: usize,
        colours: (&'static str, &'static str),
        canton: Option<(f32, f32, &'static str)>,
        flag: Painter,
        halves: Painter,
    }

    impl ThinFlag {
        /// The same flag as a kid might draw it with `n` stripes.
        fn with_stripes(&self, n: usize) -> Painter {
            striped(n, self.colours, self.canton)
        }
    }

    /// Greece, the US, Uruguay, Malaysia, Liberia.
    fn thin_stripe_flags() -> Vec<ThinFlag> {
        let halves =
            |top: &'static str, bottom: &'static str, canton: Option<(f32, f32)>| -> Painter {
                Box::new(move |x, y| match canton {
                    Some((cw, ch)) if x < cw && y < ch => "blue",
                    _ if y < 0.5 => top,
                    _ => bottom,
                })
            };
        let flag = |name, stripes, colours, canton, halves| ThinFlag {
            name,
            stripes,
            colours,
            canton,
            flag: striped(stripes, colours, canton),
            halves,
        };
        vec![
            flag(
                "Greece",
                9,
                ("blue", "white"),
                Some((0.37, 5.0 / 9.0, "blue")),
                halves("blue", "white", Some((0.37, 0.55))),
            ),
            flag(
                "USA",
                13,
                ("red", "white"),
                Some((0.4, 7.0 / 13.0, "blue")),
                halves("red", "white", Some((0.4, 0.54))),
            ),
            flag(
                "Uruguay",
                9,
                ("white", "blue"),
                None,
                halves("white", "blue", None),
            ),
            flag(
                "Malaysia",
                14,
                ("red", "white"),
                Some((0.5, 8.0 / 14.0, "blue")),
                halves("red", "white", Some((0.5, 0.57))),
            ),
            flag(
                "Liberia",
                11,
                ("red", "white"),
                Some((0.25, 6.0 / 11.0, "blue")),
                halves("red", "white", Some((0.25, 0.55))),
            ),
        ]
    }

    #[test]
    fn plain_halves_are_not_a_thin_stripe_flag() {
        for t in thin_stripe_flags() {
            let g = grade(&grid(&t.flag), &grid(&t.halves), &[]);
            assert!(!g.correct, "{} halves: {g:?}", t.name);
            assert_ne!(g.credit, DrawCredit::Full, "{}", t.name);
        }
    }

    #[test]
    fn a_faithful_or_simplified_thin_stripe_flag_is_right() {
        for t in thin_stripe_flags() {
            let f = grid(&t.flag);
            assert!(grade(&f, &f, &[]).correct, "{} copied", t.name);
            let wobbly = grid(|x, y| (t.flag)(x, y + 0.015 * (x * 11.0).sin()));
            assert!(grade(&f, &wobbly, &[]).correct, "{} wobbly", t.name);
            // A kid's 5 or 6 clear stripes: enough, however many the flag
            // has (the US has 13, Malaysia 14).
            let kid_stripes: &[usize] = if t.stripes >= 11 { &[5, 6] } else { &[5] };
            for &k in kid_stripes {
                let g = grade(&f, &grid(t.with_stripes(k)), &[]);
                assert!(
                    g.correct,
                    "{} with {k} stripes: {}",
                    t.name, g.score_percent
                );
            }
            // Four stripes have too few changes, and two blocks fewer.
            let four = grade(&f, &grid(t.with_stripes(4)), &[]);
            assert!(!four.correct, "{} with 4 stripes", t.name);
        }
    }

    /// Stripe boundaries moved a row up or down, or left alone (a kid's
    /// uneven stripes; never two neighbours towards each other, which would
    /// squeeze a stripe to one row), by rebuilding the flag at the jittered
    /// stripe's middle.
    fn jittered(t: &ThinFlag, jitter: [i32; 3]) -> Vec<u8> {
        let n = t.stripes;
        let boundary = |i: usize| (i * H).div_ceil(n) as i32 + jitter[i % 3];
        (0..W * H)
            .map(|i| {
                let (x, y) = (i % W, (i / W) as i32);
                let stripe = (1..n).take_while(|&b| boundary(b) <= y).count();
                let (fx, fy) = (x as f32 / W as f32, y as f32 / H as f32);
                // Only the stripes move: the canton stays where it was.
                let in_canton = t.canton.is_some_and(|(cw, ch, _)| fx < cw && fy < ch);
                let stripes = (t.flag)(1.0, (stripe as f32 + 0.5) / n as f32);
                idx(if in_canton { (t.flag)(fx, fy) } else { stripes })
            })
            .collect()
    }

    #[test]
    fn stripes_a_row_out_either_way_are_still_right() {
        for t in thin_stripe_flags() {
            let f = grid(&t.flag);
            for jitter in [[-1, 0, 0], [0, 0, 1], [1, 1, 1], [-1, -1, -1]] {
                let d = jittered(&t, jitter);
                let g = grade(&f, &d, &[]);
                assert!(g.correct, "{} {jitter:?}: {g:?}", t.name);
            }
        }
    }

    #[test]
    fn stripe_changes_are_counted_per_line_ignoring_blips_and_skips() {
        let (blue, white, red) = (idx("blue"), idx("white"), idx("red"));
        let none = vec![false; W * H];
        // Nine horizontal stripes: 8 changes down every column, 0 along rows.
        let nine = grid(stripes9);
        assert_eq!(stripe_changes(&nine, &none, W, H, Lines::Columns), 8);
        assert_eq!(stripe_changes(&nine, &none, W, H, Lines::Rows), 0);
        // And the other way round.
        let upright = cells(|x, _| if (x * 9 / W) % 2 == 0 { blue } else { white });
        assert_eq!(stripe_changes(&upright, &none, W, H, Lines::Rows), 8);
        assert_eq!(stripe_changes(&upright, &none, W, H, Lines::Columns), 0);
        // A one-cell blip of red inside a stripe is no stripe.
        let mut blip = nine.clone();
        for x in 0..W {
            blip[2 * W + x] = red;
        }
        assert_eq!(stripe_changes(&blip, &none, W, H, Lines::Columns), 8);
        // A two-cell band of red is a stripe, and adds two changes.
        for x in 0..W {
            blip[3 * W + x] = red;
        }
        assert_eq!(stripe_changes(&blip, &none, W, H, Lines::Columns), 9);
        // Skipped cells close up: a white band cut into the first blue
        // stripe, but skipped, leaves that stripe whole.
        let mut cut = nine.clone();
        let mut skip = none.clone();
        for x in 0..W {
            for y in [1, 2] {
                cut[y * W + x] = white;
                skip[y * W + x] = true;
            }
        }
        assert_eq!(stripe_changes(&cut, &skip, W, H, Lines::Columns), 8);
        // Unskipped, the lone blue cell left of that stripe is a blip and
        // the white band joins the white stripe below it: one change fewer.
        assert_eq!(stripe_changes(&cut, &none, W, H, Lines::Columns), 7);
        // Close shades are one colour.
        let shades = cells(|_, y| {
            if (y / 4) % 2 == 0 {
                blue
            } else {
                idx("lightblue")
            }
        });
        assert_eq!(stripe_changes(&shades, &none, W, H, Lines::Columns), 0);
        // The busiest quarter of the lines is what counts: stripes across
        // exactly a quarter of the columns count, across fewer don't.
        let part = |from: usize| {
            cells(|x, y| {
                if x >= from && (y / 4) % 2 == 0 {
                    blue
                } else {
                    white
                }
            })
        };
        assert_eq!(
            stripe_changes(&part(W * 3 / 4), &none, W, H, Lines::Columns),
            8
        );
        assert_eq!(
            stripe_changes(&part(W * 3 / 4 + 1), &none, W, H, Lines::Columns),
            0
        );
        // A canton covering exactly half the columns still finds them.
        assert_eq!(stripe_changes(&part(W / 2), &none, W, H, Lines::Columns), 8);
        // The same along rows: vertical stripes in the bottom quarter of
        // the rows count, in fewer rows don't.
        let rows = |from: usize| {
            cells(|x, y| {
                if y >= from && (x / 4) % 2 == 0 {
                    blue
                } else {
                    white
                }
            })
        };
        assert_eq!(
            stripe_changes(&rows(H * 3 / 4), &none, W, H, Lines::Rows),
            11
        );
        assert_eq!(
            stripe_changes(&rows(H * 3 / 4 + 1), &none, W, H, Lines::Rows),
            0
        );
        // Nothing to count.
        assert_eq!(stripe_changes(&[], &[], 0, 0, Lines::Columns), 0);
    }

    fn none_skipped() -> Vec<bool> {
        vec![false; W * H]
    }

    /// `n` equal stripes down the flag, alternating red and white.
    fn red_white(n: usize) -> Vec<u8> {
        grid(move |_, y| ["red", "white"][(y * n as f32) as usize % 2])
    }

    /// The rule's demand on a drawing of `flag`: the lines and the changes.
    fn demand(flag: &[u8]) -> Option<(Lines, usize)> {
        stripe_demand(flag, &none_skipped(), W, H)
    }

    fn changes_of(flag: &[u8], outline: &[u8]) -> StripeChanges {
        flag_stripe_changes(
            "gr".into(),
            flag.to_vec(),
            flag_main_colours(flag.to_vec()),
            outline.to_vec(),
            W as u32,
            H as u32,
        )
    }

    /// `changes_of`'s call with any buffers and size, for bad input.
    fn changes_sized(flag: Vec<u8>, outline: Vec<u8>, w: u32, h: u32) -> StripeChanges {
        flag_stripe_changes("gr".into(), flag, vec!["blue".into()], outline, w, h)
    }

    /// The inner grader, for a flag of one main colour (red).
    fn as_drawn(f: &[u8], d: &[u8], o: &[u8]) -> FreehandGrade {
        grade_as_drawn(&Marking::new("gr", &["red".into()]), f, d, o, 2, 2)
    }

    /// `grade_freehand` with any buffers and size, for bad input.
    fn grade_sized(f: Vec<u8>, d: Vec<u8>, o: Vec<u8>, w: u32, h: u32) -> FreehandGrade {
        let main = flag_main_colours(f.clone());
        grade_freehand("gr".into(), f, main, d, o, w, h)
    }

    #[test]
    fn flags_of_five_stripes_or_fewer_are_not_held_to_stripe_structure() {
        // France (2 changes), a 4-stripe flag (3) and a 5-stripe flag (4,
        // Costa Rica, Thailand) are not stripe flags.
        assert_eq!(demand(&grid(france)), None);
        for n in [4, 5] {
            let f = red_white(n);
            assert_eq!(demand(&f), None, "{n} stripes");
            assert_eq!(changes_of(&f, &[]).drawing_needs, 0, "{n} stripes");
        }
        // So two plain halves of the 4-stripe flag are graded on colours
        // alone, and fail there (61% of the cells match within the slack).
        let g = grade(&red_white(4), &red_white(2), &[]);
        assert_eq!((g.score_percent, g.correct), (61, false), "{g:?}");
    }

    #[test]
    fn the_stripes_a_drawing_needs_are_half_the_flags_up_to_five() {
        // (stripes in the flag, changes it has, changes the drawing needs)
        let table = [
            (6, 5, 3),
            (7, 6, 3),
            (8, 7, 4),
            (9, 8, 4),
            (13, 12, 4),
            (14, 13, 4),
        ];
        for (stripes, changes, needed) in table {
            let f = red_white(stripes);
            let got = changes_of(&f, &[]);
            assert_eq!(
                (got.down_columns, got.along_rows, got.drawing_needs),
                (changes, 0, needed as u32),
                "{stripes} stripes"
            );
            assert_eq!(demand(&f), Some((Lines::Columns, needed)), "{stripes}");
        }
        // 9 stripes need 5 drawn; 4 are out.
        let nine = grid(stripes9);
        let blue_white = |n: f32| {
            grid(move |_, y| {
                if (y * n) as usize % 2 == 0 {
                    "blue"
                } else {
                    "white"
                }
            })
        };
        assert!(grade(&nine, &blue_white(5.0), &[]).correct);
        assert!(!grade(&nine, &blue_white(4.0), &[]).correct);
        // Vertical stripes: along rows.
        let upright = cells(|x, _| {
            if (x * 9 / W) % 2 == 0 {
                idx("green")
            } else {
                idx("white")
            }
        });
        assert_eq!(demand(&upright), Some((Lines::Rows, 4)));
    }

    #[test]
    fn stripes_must_run_one_way_at_least_twice_as_often() {
        // Seven horizontal stripes (6 changes down) with green bars over
        // the columns `bars` (each bar adds two changes along a row, one at
        // the right edge). 3 along is half of 6: still stripes; 4 is not.
        let seven = |bars: &[(usize, usize)]| {
            let bars = bars.to_vec();
            cells(move |x, y| {
                if bars.iter().any(|&(a, b)| (a..b).contains(&x)) {
                    idx("green")
                } else if (y * 7 / H) % 2 == 0 {
                    idx("red")
                } else {
                    idx("white")
                }
            })
        };
        let three = seven(&[(8, 12), (44, 48)]);
        assert_eq!(changes_of(&three, &[]).along_rows, 3);
        assert_eq!(demand(&three), Some((Lines::Columns, 3)));
        let four = seven(&[(4, 8), (12, 16)]);
        assert_eq!(changes_of(&four, &[]).along_rows, 4);
        assert_eq!(demand(&four), None);
        // More changes along rows than down columns turns the lines round.
        let tall = cells(|x, _| {
            if (x * 7 / W) % 2 == 0 {
                idx("red")
            } else {
                idx("white")
            }
        });
        assert_eq!(demand(&tall), Some((Lines::Rows, 3)));
    }

    #[test]
    fn vertical_thin_stripes_need_their_structure_too() {
        let nine = cells(|x, _| {
            if (x * 9 / W) % 2 == 0 {
                idx("green")
            } else {
                idx("white")
            }
        });
        let halves = cells(|x, _| {
            if x < W / 2 {
                idx("green")
            } else {
                idx("white")
            }
        });
        assert!(grade(&nine, &nine, &[]).correct);
        assert!(!grade(&nine, &halves, &[]).correct);
    }

    #[test]
    fn a_small_colour_patch_is_left_out_of_grading_and_of_the_stripe_count() {
        // Two halves with a blue patch on 4% of the flag: drawing just the
        // halves is right, and blue is not missing.
        let flag = grid(|x, y| {
            if x < 0.2 && y < 0.2 {
                "blue"
            } else if y < 0.5 {
                "red"
            } else {
                "white"
            }
        });
        let halves = grid(|_, y| if y < 0.5 { "red" } else { "white" });
        let g = grade(&flag, &halves, &[]);
        assert!(g.correct, "{g:?}");
        assert!(g.missing_colours.is_empty());
        // And the patch is no stripes: the flag isn't a stripe flag.
        let marking = Marking::new("gr", &flag_main_colours(flag.clone()));
        let skip = ungraded(&marking, &flag, &vec![false; W * H]);
        assert_eq!(stripe_demand(&flag, &skip, W, H), None);
    }

    #[test]
    fn only_the_direction_of_the_stripes_needs_its_structure() {
        // Stripes across the right half, vertical bars (5 changes along
        // each row) in the left: the bars are not stripes. A drawing with
        // the stripes and a plain left half is right.
        let flag = |x: f32, y: f32| {
            if x >= 0.5 {
                stripes9(x, y)
            } else if ((x * 12.0) as usize).is_multiple_of(2) {
                "blue"
            } else {
                "white"
            }
        };
        let plain_left = |x: f32, y: f32| if x >= 0.5 { stripes9(x, y) } else { "blue" };
        let (f, d) = (grid(flag), grid(plain_left));
        let none = vec![false; W * H];
        assert!(stripe_changes(&f, &none, W, H, Lines::Rows) >= MIN_STRIPE_CHANGES as usize);
        assert!(
            stripe_changes(&f, &none, W, H, Lines::Columns)
                > stripe_changes(&f, &none, W, H, Lines::Rows)
        );
        let g = grade(&f, &d, &[]);
        assert!(g.correct, "{g:?}");
        // The stripes still need theirs.
        let halves = grid(|x, y| if x < 0.5 || y < 0.5 { "blue" } else { "white" });
        assert!(!grade(&f, &halves, &[]).correct);
    }

    #[test]
    fn a_checkered_emblem_is_not_stripes() {
        // Croatia-style: three bands with a red and white chequered shield.
        let bands = |_: f32, y: f32| match (y * 3.0) as usize {
            0 => "red",
            1 => "white",
            _ => "blue",
        };
        let shield = |x: f32, y: f32| (0.4..0.6).contains(&x) && (0.3..0.7).contains(&y);
        let flag = grid(|x, y| {
            if shield(x, y) {
                if ((x * 48.0) as usize / 2 + (y * 36.0) as usize / 2) % 2 == 0 {
                    "red"
                } else {
                    "white"
                }
            } else {
                bands(x, y)
            }
        });
        let outline = grid(bands);
        let (w, h) = (W as u32, H as u32);
        // With its outline the shield is skipped; without one it looks like
        // vertical stripes to the rule.
        let _ = (w, h);
        let with = changes_of(&flag, &outline);
        assert_eq!((with.down_columns, with.drawing_needs), (2, 0));
        let without = changes_of(&flag, &[]);
        assert!(without.along_rows >= with.along_rows, "{without:?}");
        // So drawing the bands alone is right, and so is the shield in a
        // different shape.
        assert!(grade(&flag, &grid(bands), &outline).correct);
    }

    #[test]
    fn what_is_drawn_in_the_emblem_is_not_counted_either() {
        // Nine stripes with a yellow emblem block; the kid scribbles bars
        // across the emblem and draws the stripes everywhere else.
        let emblem = |x: f32, y: f32| (0.4..0.6).contains(&x) && (0.3..0.7).contains(&y);
        let flag = grid(|x, y| {
            if emblem(x, y) {
                "yellow"
            } else {
                stripes9(x, y)
            }
        });
        let outline = grid(stripes9);
        let bars = grid(|x, y| {
            if !emblem(x, y) {
                stripes9(x, y)
            } else if (x * 48.0) as usize % 2 == 0 {
                "black"
            } else {
                "yellow"
            }
        });
        let g = grade(&flag, &bars, &outline);
        assert!(g.correct, "{g:?}");
        // The stripes themselves are still needed: halves with the same
        // scribble are out.
        let halves = grid(|x, y| {
            if emblem(x, y) {
                "yellow"
            } else if y < 0.5 {
                "blue"
            } else {
                "white"
            }
        });
        assert!(!grade(&flag, &halves, &outline).correct);
    }

    #[test]
    fn diagonal_bands_change_both_ways_and_are_not_stripes() {
        let diagonal = |bands: usize| {
            let step = (W + H) / bands;
            cells(move |x, y| {
                if (x + y) / step % 2 == 0 {
                    idx("green")
                } else {
                    idx("white")
                }
            })
        };
        // Three bands (Tanzania, Trinidad): 2 changes either way.
        assert_eq!(demand(&diagonal(3)), None);
        // Fourteen bands cross the grid both ways: lots of changes, no stripes.
        let many = diagonal(14);
        let got = changes_of(&many, &[]);
        assert!(got.down_columns >= MIN_STRIPE_CHANGES, "{got:?}");
        assert!(got.along_rows >= MIN_STRIPE_CHANGES, "{got:?}");
        assert_eq!(got.drawing_needs, 0, "{got:?}");
        // So a faithful drawing passes, as before.
        assert!(grade(&many, &many, &[]).correct);
    }

    #[test]
    fn a_chequerboard_changes_both_ways_equally_and_is_not_stripes() {
        // 4x3-cell squares: 11 changes down every column and along every row.
        let none = none_skipped();
        let board = cells(|x, y| {
            if (x / 4 + y / 3) % 2 == 0 {
                idx("red")
            } else {
                idx("white")
            }
        });
        assert_eq!(stripe_changes(&board, &none, W, H, Lines::Columns), 11);
        assert_eq!(stripe_changes(&board, &none, W, H, Lines::Rows), 11);
        assert_eq!(demand(&board), None);
        assert!(grade(&board, &board, &[]).correct);
    }

    #[test]
    fn a_few_lines_count_as_their_busiest_quarter() {
        // The 75th percentile of fewer than 4 lines is the busiest line.
        let nine = |w: usize| {
            cells_of(w, 18, |_, y| {
                if y / 2 % 2 == 0 {
                    idx("red")
                } else {
                    idx("white")
                }
            })
        };
        for w in 1..=3 {
            let c = nine(w);
            assert_eq!(
                stripe_changes(&c, &vec![false; w * 18], w, 18, Lines::Columns),
                8,
                "{w}"
            );
        }
    }

    fn cells_of(w: usize, h: usize, f: impl Fn(usize, usize) -> u8) -> Vec<u8> {
        (0..w * h).map(|i| f(i % w, i / w)).collect()
    }

    #[test]
    fn the_flag_helper_refuses_input_that_does_not_fit() {
        let f = red_white(9);
        let fits = changes_of(&f, &[]);
        assert_eq!((fits.down_columns, fits.drawing_needs), (8, 4));
        let zero = StripeChanges {
            down_columns: 0,
            along_rows: 0,
            drawing_needs: 0,
        };
        let size = (W as u32, H as u32);
        assert_eq!(changes_sized(f.clone(), vec![], 0, 0), zero);
        assert_eq!(changes_sized(f.clone(), vec![], size.0 + 1, size.1), zero);
        assert_eq!(changes_sized(f.clone(), vec![0; 5], size.0, size.1), zero);
        assert_eq!(changes_sized(vec![], vec![], 3, 0), zero);
        assert_eq!(stripe_flag_min_changes(), MIN_STRIPE_CHANGES);
    }

    fn credit(reference: &[u8], drawing: &[u8]) -> DrawCredit {
        grade(reference, drawing, &[]).credit
    }

    #[test]
    fn a_right_drawing_earns_full_credit() {
        let f = grid(france);
        assert_eq!(credit(&f, &f), DrawCredit::Full);
        assert_eq!(draw_credit_percent(DrawCredit::Full), 100);
    }

    #[test]
    fn france_drawn_backwards_is_a_mirror_image() {
        let f = grid(france);
        let backwards = grid(|x, y| france(1.0 - x, y));
        let g = grade(&f, &backwards, &[]);
        assert!(!g.correct);
        assert_eq!(g.credit, DrawCredit::Mirrored);
        assert_eq!(draw_credit_percent(g.credit), 75);
    }

    #[test]
    fn a_flag_drawn_upside_down_is_a_mirror_image() {
        // Red over white (Indonesia/Monaco style) drawn white over red.
        let f = grid(|_, y| if y < 0.5 { "red" } else { "white" });
        let d = grid(|_, y| if y < 0.5 { "white" } else { "red" });
        assert_eq!(credit(&f, &d), DrawCredit::Mirrored);
    }

    #[test]
    fn all_the_colours_in_the_wrong_places_earn_half() {
        // France's colours as horizontal stripes.
        let f = grid(france);
        let d = grid(|_, y| france(y, 0.0));
        let g = grade(&f, &d, &[]);
        assert!(!g.correct);
        assert_eq!(g.credit, DrawCredit::Colours);
        assert_eq!(draw_credit_percent(g.credit), 50);
    }

    #[test]
    fn a_missing_or_extra_colour_earns_nothing() {
        let f = grid(france);
        // No red.
        let two = grid(|x, _| if x < 0.5 { "blue" } else { "white" });
        assert_eq!(credit(&f, &two), DrawCredit::None);
        // Green, which France doesn't have, over a big patch.
        let green = grid(|x, y| if y < 0.3 { "green" } else { france(y, x) });
        assert_eq!(credit(&f, &green), DrawCredit::None);
        // A dab of each colour isn't "all the colours".
        let dabs = grid(|x, y| match (x < 0.1 && y < 0.1, x > 0.9 && y > 0.9) {
            (true, _) => "blue",
            (_, true) => "red",
            _ => "white",
        });
        assert_eq!(credit(&f, &dabs), DrawCredit::None);
        assert_eq!(credit(&f, &vec![BLANK; W * H]), DrawCredit::None);
        assert_eq!(draw_credit_percent(DrawCredit::None), 0);
    }

    #[test]
    fn two_blobs_on_a_blank_canvas_are_not_all_the_colours() {
        // Review: blank counts as white, so a blue and a red patch at the
        // edges used to earn half for France.
        let f = grid(france);
        let blobs = grid(|x, y| {
            if x < 0.19 && y < 0.25 {
                "blue"
            } else if x > 0.81 && y > 0.75 {
                "red"
            } else {
                BLANK_NAME
            }
        });
        assert_eq!(credit(&f, &blobs), DrawCredit::None);
        // Japan: one small red scribble on blank isn't half either.
        let japan = grid(|x, y| {
            if (x - 0.5).powi(2) + (y - 0.5).powi(2) < 0.09 {
                "red"
            } else {
                "white"
            }
        });
        let scribble = grid(|x, y| {
            if x < 0.15 && y < 0.15 {
                "red"
            } else {
                BLANK_NAME
            }
        });
        assert_eq!(credit(&japan, &scribble), DrawCredit::None);
    }

    #[test]
    fn a_mirror_image_of_a_flag_with_an_emblem_still_counts() {
        // France with an emblem near the top of the hoist (not graded): the
        // plain flag drawn backwards is still a mirror image.
        let emblem = |x: f32, y: f32| x < 0.2 && y < 0.25;
        let real = grid(|x, y| if emblem(x, y) { "yellow" } else { france(x, y) });
        let outline = grid(france);
        let backwards = grid(|x, y| france(1.0 - x, y));
        let g = grade(&real, &backwards, &outline);
        assert_eq!(g.credit, DrawCredit::Mirrored, "{g:?}");
    }

    #[test]
    fn the_colour_hint_names_the_main_colours_only() {
        // France with a small yellow detail: the hint is the three bands.
        let detail = |x: f32, y: f32| x > 0.45 && x < 0.5 && y < 0.1;
        let flag = grid(|x, y| if detail(x, y) { "yellow" } else { france(x, y) });
        assert_eq!(
            flag_main_colours(flag),
            ["red", "blue", "white"].map(String::from)
        );
        assert!(flag_main_colours(Vec::new()).is_empty());
        assert!(flag_main_colours(vec![BLANK; 12]).is_empty());
    }

    #[test]
    fn bad_input_from_the_app_never_panics() {
        let f = grid(france);
        // Values that aren't paint-box colours count as blank.
        let junk = vec![9u8; W * H];
        assert_eq!(credit(&f, &junk), DrawCredit::None);
        assert_eq!(credit(&vec![200u8; W * H], &f), DrawCredit::None);
        // Sizes that don't fit the buffers fail without a huge allocation.
        let g = grade_sized(f.clone(), f.clone(), vec![], u32::MAX, u32::MAX);
        assert!(!g.correct && g.wrong_cells.is_empty());
        let g = grade_sized(f.clone(), vec![0; 3], vec![], W as u32, H as u32);
        assert!(!g.correct && g.wrong_cells.is_empty());
    }

    #[test]
    fn nothing_drawn_is_wrong() {
        let f = grid(france);
        assert!(!grade(&f, &vec![BLANK; W * H], &[]).correct);
    }

    #[test]
    fn close_shades_count() {
        let f = grid(france);
        let d = grid(|x, y| match france(x, y) {
            "blue" => "lightblue",
            "red" => "maroon",
            c => c,
        });
        assert!(grade(&f, &d, &[]).correct);
    }

    #[test]
    fn the_emblem_is_never_graded() {
        // Mexico-like: green, white, red, with a big brown-ish (black here)
        // emblem in the middle that the kid leaves out entirely.
        let mexico = |x: f32, _y: f32| {
            if x < 1.0 / 3.0 {
                "green"
            } else if x < 2.0 / 3.0 {
                "white"
            } else {
                "red"
            }
        };
        let with_emblem = grid(|x, y| {
            if (x - 0.5).abs() < 0.12 && (y - 0.5).abs() < 0.2 {
                "black"
            } else {
                mexico(x, y)
            }
        });
        let outline = grid(mexico);
        let plain_drawing = grid(mexico);
        let g = grade(&with_emblem, &plain_drawing, &outline);
        assert!(g.correct, "{g:?}");
        assert_eq!(g.score_percent, 100);
        // A scribbled emblem doesn't hurt either.
        let scribbled = grid(|x, y| {
            if (x - 0.5).abs() < 0.15 && (y - 0.45).abs() < 0.25 {
                "yellow"
            } else {
                mexico(x, y)
            }
        });
        assert!(grade(&with_emblem, &scribbled, &outline).correct);
    }

    #[test]
    fn small_details_are_skipped_without_an_outline() {
        // Stars covering ~3% of the flag, left out of the drawing.
        let plain = |_: f32, _: f32| "blue";
        let starred = grid(|x, y| {
            if ((x * 10.0) as i32 + (y * 10.0) as i32) % 9 == 0 && x < 0.3 && y < 0.5 {
                "white"
            } else {
                plain(x, y)
            }
        });
        let g = grade(&starred, &grid(plain), &[]);
        assert!(g.correct, "{g:?}");
    }

    #[test]
    fn mismatched_sizes_are_wrong_not_a_crash() {
        let f = grid(france);
        let g = grade_sized(f.clone(), f[..10].to_vec(), Vec::new(), W as u32, H as u32);
        assert!(!g.correct);
        let g = grade_sized(Vec::new(), Vec::new(), Vec::new(), 0, 0);
        assert!(!g.correct);
    }

    #[test]
    fn nearest_paint_names_flag_colours() {
        assert_eq!(PALETTE[nearest_paint(255, 255, 255) as usize], "white");
        assert_eq!(PALETTE[nearest_paint(10, 10, 10) as usize], "black");
        assert_eq!(PALETTE[nearest_paint(0, 87, 183) as usize], "blue");
        assert_eq!(PALETTE[nearest_paint(255, 213, 0) as usize], "yellow");
        assert_eq!(PALETTE[nearest_paint(0, 147, 68) as usize], "green");
        assert_eq!(PALETTE[nearest_paint(255, 136, 62) as usize], "orange");
        assert_eq!(PALETTE[nearest_paint(200, 16, 46) as usize], "red");
    }

    #[test]
    fn classify_pixels_reads_rgba_and_blank() {
        let px = vec![255, 255, 255, 255, 0, 0, 0, 255, 9, 9, 9, 0];
        assert_eq!(classify_pixels(px), vec![idx("white"), idx("black"), BLANK]);
    }

    // ---- Thresholds, exactly at the line -------------------------------

    /// A grid from a function of the cell (x, y).
    fn cells(f: impl Fn(usize, usize) -> u8) -> Vec<u8> {
        (0..W * H).map(|i| f(i % W, i / W)).collect()
    }

    /// Red over the top 27 rows (1296 cells), blue under (432 cells).
    fn red_over_blue() -> Vec<u8> {
        cells(|_, y| if y < 27 { idx("red") } else { idx("blue") })
    }

    /// `red_over_blue` with its first `k` cells (raster order) repainted.
    /// Cells in rows 0..26 have no blue neighbour, so blue there never
    /// matches.
    fn with_first_cells(base: &[u8], k: usize, colour: &str) -> Vec<u8> {
        let mut d = base.to_vec();
        for c in d.iter_mut().take(k) {
            *c = idx(colour);
        }
        d
    }

    #[test]
    fn seventy_five_percent_matched_passes_and_one_cell_less_does_not() {
        // 1728 graded cells: 432 wrong is exactly 75%.
        let r = red_over_blue();
        let at = grade(&r, &with_first_cells(&r, 432, "blue"), &[]);
        assert_eq!(at.score_percent, PASS_PERCENT);
        assert!(at.correct, "{at:?}");
        let below = grade(&r, &with_first_cells(&r, 433, "blue"), &[]);
        assert_eq!(below.score_percent, PASS_PERCENT - 1);
        assert!(below.missing_colours.is_empty() && below.extra_colours.is_empty());
        assert!(!below.correct, "{below:?}");
    }

    #[test]
    fn a_colour_half_there_is_present_and_one_cell_less_is_missing() {
        // Blue's 432 cells: rows 29.. (336 cells) have no red neighbour.
        let r = red_over_blue();
        let repaint = |k: usize| {
            let mut d = r.clone();
            for c in d.iter_mut().skip(29 * W).take(k) {
                *c = idx("red");
            }
            d
        };
        let half = grade(&r, &repaint(216), &[]);
        assert!(half.missing_colours.is_empty(), "{half:?}");
        assert!(half.correct);
        let less = grade(&r, &repaint(217), &[]);
        assert_eq!(less.missing_colours, ["blue"]);
        assert!(!less.correct);
    }

    #[test]
    fn a_colour_on_six_percent_of_the_flag_is_main_and_less_is_detail() {
        // 6% of 1728 cells is 103.68.
        let r = cells(|_, _| idx("red"));
        assert_eq!(
            flag_main_colours(with_first_cells(&r, 104, "blue")),
            ["red", "blue"]
        );
        assert_eq!(
            flag_main_colours(with_first_cells(&r, 103, "blue")),
            ["red"]
        );
        // Detail isn't graded: all red is right with 103 blue cells.
        let all_red = r.clone();
        assert!(grade(&with_first_cells(&r, 103, "blue"), &all_red, &[]).correct);
    }

    #[test]
    fn colours_credit_needs_sixty_percent_of_each_colour() {
        // Red over blue, 864 cells each; drawn as red then blue down the
        // columns (side by side, so not right and not a mirror image).
        let flag = cells(|_, y| if y < H / 2 { idx("red") } else { idx("blue") });
        let drawn = |red_cells: usize| -> Vec<u8> {
            let mut d = vec![idx("blue"); W * H];
            for k in 0..red_cells {
                d[(k % H) * W + k / H] = idx("red");
            }
            d
        };
        // 60% of 864 is 518.4: 519 red cells is enough, 518 isn't.
        assert_eq!(credit(&flag, &drawn(519)), DrawCredit::Colours);
        assert_eq!(credit(&flag, &drawn(518)), DrawCredit::None);
        // And the same for blue at the other end.
        assert_eq!(credit(&flag, &drawn(W * H - 519)), DrawCredit::Colours);
        assert_eq!(credit(&flag, &drawn(W * H - 518)), DrawCredit::None);
    }

    #[test]
    fn a_pixel_is_blank_below_half_opacity() {
        assert_eq!(classify_pixels(vec![206, 17, 38, 127]), [BLANK]);
        assert_eq!(classify_pixels(vec![206, 17, 38, 128]), [idx("red")]);
        assert_eq!(classify_pixels(vec![0, 0, 0, 0]), [BLANK]);
    }

    // ---- The paint box ---------------------------------------------------

    #[test]
    fn every_typical_shade_is_named_as_its_own_colour() {
        assert_eq!(SHADES.len(), PALETTE.len());
        for (i, shades) in SHADES.iter().enumerate() {
            assert!(!shades.is_empty(), "{}", PALETTE[i]);
            for &(r, g, b) in *shades {
                assert_eq!(
                    nearest_paint(r, g, b) as usize,
                    i,
                    "{:?} for {}",
                    (r, g, b),
                    PALETTE[i]
                );
            }
        }
    }

    #[test]
    fn pakistans_dark_green_is_green_and_black_is_not() {
        // The green of Pakistan's picture, and the paint box's black.
        assert_eq!(nearest_paint(1, 65, 28), idx("green"));
        assert_eq!(nearest_paint(0, 0, 0), idx("black"));
        assert_eq!(nearest_paint(35, 31, 32), idx("black"));
        // Darker greens than that one stay black.
        assert_eq!(nearest_paint(0, 30, 10), idx("black"));
        let flag = vec![nearest_paint(1, 65, 28); W * H];
        for (paint, right) in [("green", true), ("black", false), ("blue", false)] {
            let grade = grade(&flag, &vec![idx(paint); W * H], &[]);
            assert_eq!(grade.correct, right, "{paint}");
        }
    }

    #[test]
    fn classify_ignores_a_partial_pixel_and_handles_nothing() {
        assert!(classify_pixels(Vec::new()).is_empty());
        assert_eq!(classify_pixels(vec![0, 0, 0, 255, 9, 9]), [idx("black")]);
    }

    #[test]
    fn more_of_a_right_answer_is_worth_more() {
        let order = [
            DrawCredit::Full,
            DrawCredit::Mirrored,
            DrawCredit::Colours,
            DrawCredit::None,
        ];
        let percents: Vec<u32> = order.iter().map(|c| draw_credit_percent(*c)).collect();
        assert_eq!(percents, [100, 75, 50, 0]);
    }

    // ---- Part credit with close shades, extras and bad input -------------

    #[test]
    fn a_mirror_image_in_a_close_shade_is_still_a_mirror_image() {
        let flag = grid(france);
        let backwards_maroon = grid(|x, y| match france(1.0 - x, y) {
            "red" => "maroon",
            c => c,
        });
        assert_eq!(credit(&flag, &backwards_maroon), DrawCredit::Mirrored);
    }

    #[test]
    fn the_right_colours_in_close_shades_earn_half() {
        let flag = grid(|_, y| if y < 0.5 { "red" } else { "blue" });
        let side_by_side = grid(|x, _| if x < 0.5 { "maroon" } else { "lightblue" });
        assert_eq!(credit(&flag, &side_by_side), DrawCredit::Colours);
    }

    #[test]
    fn a_mirror_image_with_a_big_extra_colour_earns_nothing() {
        let flag = grid(france);
        let backwards_with_green = grid(|x, y| if y < 0.2 { "green" } else { france(1.0 - x, y) });
        let g = grade(&flag, &backwards_with_green, &[]);
        assert_eq!(g.extra_colours, ["green"]);
        assert_eq!(g.credit, DrawCredit::None);
    }

    #[test]
    fn an_outline_of_the_wrong_size_is_never_right() {
        let flag = grid(france);
        let g = grade(&flag, &flag, &[idx("blue"); 10]);
        assert!(!g.correct);
        assert_eq!(g.credit, DrawCredit::None);
    }

    #[test]
    fn a_blank_reference_earns_nothing() {
        let blank = vec![BLANK; W * H];
        for drawing in [blank.clone(), grid(france)] {
            let g = grade(&blank, &drawing, &[]);
            assert!(!g.correct);
            assert_eq!(g.credit, DrawCredit::None);
        }
    }

    #[test]
    fn nothing_in_the_emblem_is_marked_wrong() {
        let emblem = |x: f32, y: f32| (x - 0.5).abs() < 0.12 && (y - 0.5).abs() < 0.2;
        let flag = grid(|x, y| if emblem(x, y) { "yellow" } else { france(x, y) });
        let outline = grid(france);
        // Black scribbled over the emblem and a wrong (red) left band.
        let drawing = grid(|x, y| {
            if emblem(x, y) {
                "black"
            } else if x < 1.0 / 3.0 {
                "red"
            } else {
                france(x, y)
            }
        });
        let g = grade(&flag, &drawing, &outline);
        for i in 0..W * H {
            let (x, y) = ((i % W) as f32 / W as f32, (i / W) as f32 / H as f32);
            if emblem(x, y) {
                assert!(!g.wrong_cells[i], "cell {i} is in the emblem");
            }
        }
        assert!(g.wrong_cells.iter().any(|w| *w), "the left band is wrong");
        // The black scribble is over 6% of the flag but isn't an extra colour.
        assert!(g.extra_colours.is_empty(), "{g:?}");
    }

    #[test]
    fn a_half_wrong_drawing_scores_about_half() {
        let flag = grid(|_, y| if y < 0.5 { "red" } else { "blue" });
        let all_red = grid(|_, _| "red");
        let g = grade(&flag, &all_red, &[]);
        // Blue's cells next to the red band match (the 3×3 tolerance).
        // 864 red cells plus blue's first row of 48: 912 / 1728.
        assert_eq!(g.score_percent, 52);
        assert_eq!(g.missing_colours, ["blue"]);
    }

    /// A colour only in the emblem isn't needed for colours credit (owner,
    /// Nov 2026): the stripes in the wrong order, emblem skipped, still earn ½.
    #[test]
    fn colours_credit_ignores_a_colour_only_in_the_emblem() {
        let disc = |x: f32, y: f32| (x - 0.5).abs() < 0.2 && (y - 0.5).abs() < 0.2;
        let flag = grid(|x, y| if disc(x, y) { "black" } else { france(x, y) });
        assert!(flag_main_colours(flag.clone()).contains(&"black".to_string()));
        let outline = grid(france);
        // White, red, blue: neither the right order nor a mirror image.
        let rotated = grid(|x, y| france((x + 1.0 / 3.0) % 1.0, y));
        let g = grade(&flag, &rotated, &outline);
        assert!(!g.correct);
        assert_eq!(g.credit, DrawCredit::Colours, "{g:?}");
        // Without an outline there's no emblem, so black is a main colour.
        assert_eq!(grade(&flag, &rotated, &[]).credit, DrawCredit::None);
    }

    /// A colour in the emblem and the bands is measured outside the emblem
    /// only, and must still be drawn there.
    #[test]
    fn colours_credit_still_needs_a_band_colour_the_emblem_shares() {
        let disc = |x: f32, y: f32| (x - 0.5).abs() < 0.2 && (y - 0.5).abs() < 0.2;
        let flag = grid(|x, y| if disc(x, y) { "blue" } else { france(x, y) });
        let outline = grid(france);
        // No blue at all: white and red only.
        let no_blue = grid(|x, _| if x < 0.5 { "white" } else { "red" });
        assert_eq!(grade(&flag, &no_blue, &outline).credit, DrawCredit::None);
    }

    /// The 3×3 tolerance reaches every side: one row or column of blue
    /// next to red matches, whichever side the red is on.
    #[test]
    fn the_tolerance_reaches_up_down_left_and_right() {
        let all_red = grid(|_, _| "red");
        let halves: [fn(f32, f32) -> &'static str; 4] = [
            |_, y| if y < 0.5 { "red" } else { "blue" },
            |_, y| if y < 0.5 { "blue" } else { "red" },
            |x, _| if x < 0.5 { "red" } else { "blue" },
            |x, _| if x < 0.5 { "blue" } else { "red" },
        ];
        for (i, half) in halves.into_iter().enumerate() {
            // 864 red cells plus one 48-cell row or 36-cell column of blue.
            let g = grade(&grid(half), &all_red, &[]);
            assert_eq!(g.score_percent, 52, "case {i}");
        }
    }

    // ---- Gaps mutation testing found ----------------------------------------

    #[test]
    fn a_colour_exactly_between_two_paints_goes_to_the_earlier_one() {
        // (229, 84, 45) is as close to a red shade as to an orange one.
        assert_eq!(nearest_paint(229, 84, 45), idx("red"));
    }

    #[test]
    fn a_flag_that_changes_down_its_rows_drawn_backwards_is_a_mirror_image() {
        // Blue hoist, white over red on the fly side (every row differs from
        // the first, unlike vertical stripes).
        let flag = grid(|x, y| {
            if x < 1.0 / 3.0 {
                "blue"
            } else if y < 0.5 {
                "white"
            } else {
                "red"
            }
        });
        assert_eq!(
            credit(&flag, &flipped_left_right(&flag)),
            DrawCredit::Mirrored
        );
    }

    #[test]
    fn a_blank_canvas_counts_as_white_for_colours_credit() {
        // Red over white; drawn as red on the left, the rest left blank.
        let flag = grid(|_, y| if y < 0.5 { "red" } else { "white" });
        let drawing = grid(|x, _| if x < 0.5 { "red" } else { BLANK_NAME });
        assert_eq!(credit(&flag, &drawing), DrawCredit::Colours);
    }

    #[test]
    fn grading_refuses_buffers_of_the_wrong_size_itself() {
        // `grade_freehand` checks sizes first; the inner grader must too.
        let g = as_drawn(&[0, 0, 0], &[0, 0, 0, 0], &[]);
        assert_eq!(g.score_percent, 0);
        assert!(g.wrong_cells.is_empty() && !g.correct);
        let g = as_drawn(&[0; 4], &[0; 3], &[]);
        assert!(g.wrong_cells.is_empty() && !g.correct);
        let g = as_drawn(&[0; 4], &[0; 4], &[0; 2]);
        assert!(g.wrong_cells.is_empty() && !g.correct);
    }

    #[test]
    fn a_colour_on_exactly_six_percent_is_graded_not_detail() {
        // On a 50×50 grid, a 10×15 block is exactly 6%: a main colour, so
        // leaving it out is wrong. Grading and the colour hint agree.
        let (w, h) = (50usize, 50usize);
        let flag: Vec<u8> = (0..w * h)
            .map(|i| {
                if i % w < 10 && i / w < 15 {
                    idx("blue")
                } else {
                    idx("red")
                }
            })
            .collect();
        assert_eq!(flag_main_colours(flag.clone()), ["red", "blue"]);
        let all_red = vec![idx("red"); w * h];
        let main = flag_main_colours(flag.clone());
        let g = grade_freehand("gr".into(), flag, main, all_red, vec![], w as u32, h as u32);
        assert_eq!(g.missing_colours, ["blue"]);
        assert!(!g.correct);
    }

    // ---- Generated striped flags ------------------------------------------

    /// A flag of `colours` in equal bands, across (stripes) or down.
    fn bands(colours: &[u8], across: bool) -> Vec<u8> {
        let n = colours.len();
        cells(|x, y| colours[if across { y * n / H } else { x * n / W }])
    }

    fn flipped_left_right(d: &[u8]) -> Vec<u8> {
        cells(|x, y| d[y * W + (W - 1 - x)])
    }

    /// Fewer cases than the rest: each case grades whole grids, up to three
    /// times. Nightly's PROPTEST_CASES still scales it.
    fn grading_config() -> ProptestConfig {
        ProptestConfig {
            cases: (ProptestConfig::default().cases / 2).max(8),
            ..ProptestConfig::default()
        }
    }

    proptest! {
        #[test]
        fn copying_any_two_colour_split_is_right(a in 0u8..9, b in 0u8..9, cut in 0.3f32..0.7) {
            prop_assume!(!matches(a, b));
            let f: Vec<u8> = (0..W * H).map(|i| if ((i % W) as f32) < cut * W as f32 { a } else { b }).collect();
            prop_assert!(grade(&f, &f, &[]).correct);
        }

        #[test]
        fn grading_never_panics(r in proptest::collection::vec(prop_oneof![0u8..9, Just(BLANK)], W * H),
                                d in proptest::collection::vec(prop_oneof![0u8..9, Just(BLANK)], W * H)) {
            let g = grade(&r, &d, &[]);
            prop_assert!(g.score_percent <= 100);
            prop_assert_eq!(g.wrong_cells.len(), W * H);
        }
    }

    proptest! {
        #![proptest_config(grading_config())]

        #[test]
        fn copying_any_striped_flag_is_right(colours in proptest::collection::vec(0u8..9, 2..=5), across: bool) {
            prop_assume!(colours.windows(2).all(|p| !matches(p[0], p[1])));
            let flag = bands(&colours, across);
            let g = grade(&flag, &flag, &[]);
            prop_assert!(g.correct, "{:?}", g);
            prop_assert_eq!(g.credit, DrawCredit::Full);
        }

        #[test]
        fn a_striped_flag_drawn_backwards_earns_full_or_mirror_credit(
            colours in proptest::collection::vec(0u8..9, 2..=5), across: bool,
        ) {
            prop_assume!(colours.windows(2).all(|p| !matches(p[0], p[1])));
            let flag = bands(&colours, across);
            let c = credit(&flag, &flipped_left_right(&flag));
            prop_assert!(c == DrawCredit::Full || c == DrawCredit::Mirrored, "{:?}", c);
        }

        #[test]
        fn the_right_colours_in_any_order_earn_at_least_half(
            colours in proptest::sample::subsequence((0u8..9).collect::<Vec<_>>(), 2..=4),
            across: bool, turn in 1usize..4,
        ) {
            prop_assume!(colours.iter().enumerate()
                .all(|(i, a)| colours[i + 1..].iter().all(|b| !matches(*a, *b))));
            let mut shuffled = colours.clone();
            let turn = turn % shuffled.len();
            shuffled.rotate_left(turn.max(1));
            let c = credit(&bands(&colours, across), &bands(&shuffled, across));
            prop_assert!(c != DrawCredit::None, "{:?} drawn as {:?}", colours, shuffled);
        }

        #[test]
        fn right_means_full_credit_and_full_credit_means_right(
            colours in proptest::collection::vec(0u8..9, 2..=4), across: bool,
            scribble in proptest::collection::vec((0usize..W * H, 0u8..9), 0..400),
        ) {
            let flag = bands(&colours, across);
            let mut d = flag.clone();
            for (i, c) in scribble {
                d[i] = c;
            }
            let g = grade(&flag, &d, &[]);
            prop_assert_eq!(g.correct, g.credit == DrawCredit::Full);
            // A mirror image is never also the right way round.
            if g.credit == DrawCredit::Mirrored {
                prop_assert!(!g.correct);
            }
        }

        #[test]
        fn missing_colours_are_always_main_colours(
            colours in proptest::collection::vec(0u8..9, 2..=3), across: bool,
            minor in 0u8..9, spots in proptest::collection::vec(0usize..W * H, 1..100),
            d in proptest::collection::vec(prop_oneof![0u8..9, Just(BLANK)], W * H),
        ) {
            // Bands plus a few spots of a colour under 6% of the flag.
            let mut r = bands(&colours, across);
            for i in spots {
                r[i] = minor;
            }
            let main = flag_main_colours(r.clone());
            let g = grade(&r, &d, &[]);
            prop_assert!(g.missing_colours.iter().all(|c| main.contains(c)), "{:?} vs {:?}", g.missing_colours, main);
            if !colours.contains(&minor) {
                prop_assert!(!g.missing_colours.contains(&PALETTE[minor as usize].to_string()));
            }
        }
    }

    proptest! {
        #![proptest_config(grading_config())]

        #[test]
        fn many_stripes_need_more_than_two_blocks(
            a in 0u8..9, b in 0u8..9, n in 5usize..=14, upright: bool,
        ) {
            prop_assume!(!matches(a, b));
            let flag = bands(&[a, b].repeat(n / 2 + 1)[..n], !upright);
            let two = bands(&[a, b], !upright);
            prop_assert!(grade(&flag, &flag, &[]).correct);
            let g = grade(&flag, &two, &[]);
            prop_assert!(!g.correct, "{} stripes as two blocks: {:?}", n, g.score_percent);
        }
    }

    proptest! {
        #[test]
        fn main_colours_are_paint_box_colours_in_order_once(
            r in proptest::collection::vec(prop_oneof![8 => 0u8..9, 1 => Just(BLANK), 1 => 9u8..=254], 0..600),
        ) {
            let main = flag_main_colours(r.clone());
            let positions: Vec<usize> = main.iter()
                .map(|c| PALETTE.iter().position(|p| p == c).expect("a paint-box colour"))
                .collect();
            prop_assert!(positions.windows(2).all(|p| p[0] < p[1]), "{:?}", main);
            for (p, name) in PALETTE.iter().enumerate() {
                let area = r.iter().filter(|&&c| c as usize == p).count();
                let main_sized = area > 0 && area * 100 >= r.len() * MINOR_SHARE_PERCENT as usize;
                prop_assert_eq!(positions.contains(&p), main_sized, "{} in {:?}", name, main);
            }
        }
    }

    // ---- Main colours come from the full picture, not the grid -----------

    /// Red over white, with a yellow band on the first `cells` of the grid.
    fn banded(cells: usize) -> Vec<u8> {
        let base = grid(|_, y| if y < 0.5 { "red" } else { "white" });
        with_first_cells(&base, cells, "yellow")
    }

    fn marked_with(main: &[&str], reference: &[u8], drawing: &[u8]) -> FreehandGrade {
        grade_freehand(
            "gr".into(),
            reference.to_vec(),
            main.iter().map(|&c| c.into()).collect(),
            drawing.to_vec(),
            vec![],
            W as u32,
            H as u32,
        )
    }

    #[test]
    fn a_main_colour_is_marked_however_little_of_the_grid_it_keeps() {
        // Under 6% of the grid: the full picture says it's a main colour.
        let flag = banded(2 * W);
        // Black where the yellow goes (too little black to be "extra").
        let without = with_first_cells(&banded(0), 2 * W, "black");
        let g = marked_with(&["red", "yellow", "white"], &flag, &without);
        assert_eq!(g.missing_colours, ["yellow"]);
        assert!(!g.correct);
        assert!(marked_with(&["red", "white"], &flag, &without).correct);
    }

    #[test]
    fn a_colour_that_is_not_main_counts_in_the_score_only() {
        // Blur between two colours can cover this much: marked where it
        // is, but not a colour the flag has.
        let flag = banded(4 * W);
        let without = banded(0);
        let grade = marked_with(&["red", "white"], &flag, &without);
        assert!(grade.correct && grade.missing_colours.is_empty());
        assert!(grade.score_percent < 100);
        let swapped = grid(|x, _| if x < 0.5 { "red" } else { "white" });
        assert_eq!(
            marked_with(&["red", "white"], &flag, &swapped).credit,
            DrawCredit::Colours
        );
    }

    #[test]
    fn kiribatis_sun_is_hinted_but_need_not_be_drawn() {
        // Big enough to be marked on any other flag, thin or not.
        for cells in [2 * W, 4 * W] {
            let flag = banded(cells);
            let without = with_first_cells(&banded(0), cells, "black");
            let grade = |code: &str| {
                let main = ["red", "yellow", "white"].map(String::from).to_vec();
                let (f, d) = (flag.clone(), without.clone());
                grade_freehand(code.into(), f, main, d, vec![], W as u32, H as u32)
            };
            assert!(grade("ki").missing_colours.is_empty(), "{cells}");
            assert_eq!(grade("gr").missing_colours, ["yellow"], "{cells}");
        }
    }

    #[test]
    fn emblems_with_no_outline_need_not_be_drawn() {
        let emblems = [
            ("bn", "red"),
            ("kh", "white"),
            ("ki", "yellow"),
            ("sz", "white"),
            ("sz", "black"),
        ];
        let plain = grid(|_, _| "green");
        for (code, colour) in emblems {
            let flag = with_first_cells(&plain, 4 * W, colour);
            let main = ["green", colour].map(String::from).to_vec();
            let grade = |code: &str| {
                let (f, d, m) = (flag.clone(), plain.clone(), main.clone());
                grade_freehand(code.into(), f, m, d, vec![], W as u32, H as u32)
            };
            assert!(grade(code).correct, "{code} {colour}");
            assert_eq!(grade("gr").missing_colours, [colour], "{code}");
        }
    }

    #[test]
    fn a_repeated_colour_is_named_like_the_first() {
        let red = [206, 17, 38, 255];
        let white = [255, 255, 255, 255];
        let clear = [255, 255, 255, 0];
        let pixels = [red, red, clear, red, white, white, red].concat();
        let (r, w) = (idx("red"), idx("white"));
        assert_eq!(classify_pixels(pixels), [r, r, BLANK, r, w, w, r]);
    }

    #[test]
    fn a_flags_own_colour_is_named_only_when_all_but_exact() {
        for (colour, name) in FLAG_COLOURS {
            assert_eq!(
                nearest_paint(colour.0, colour.1, colour.2),
                idx(name),
                "{colour:?}"
            );
        }
        // The United States' red, ten and eleven steps of blue away: the
        // nearest shade, maroon, takes over past the tolerance.
        assert_eq!(nearest_paint(189, 61, 78), idx("red"));
        assert_eq!(nearest_paint(189, 61, 79), idx("maroon"));
    }

    #[test]
    fn half_points_need_every_main_colour_even_a_thin_one() {
        let flag = banded(W);
        // Red and white the wrong way up, with and without the yellow.
        let swapped = grid(|x, _| if x < 0.5 { "red" } else { "white" });
        let all = with_first_cells(&swapped, W, "yellow");
        let main = ["red", "yellow", "white"];
        assert_eq!(marked_with(&main, &flag, &all).credit, DrawCredit::Colours);
        assert_eq!(marked_with(&main, &flag, &swapped).credit, DrawCredit::None);
        // A main colour the grid lost altogether can't be asked for.
        let lost = banded(0);
        assert_eq!(
            marked_with(&main, &lost, &swapped).credit,
            DrawCredit::Colours
        );
    }

    #[test]
    fn only_the_written_down_flags_are_stripe_flags() {
        let flag = grid(|_, y| {
            if (y * 12.0) as u32 % 2 == 0 {
                "blue"
            } else {
                "white"
            }
        });
        let halves = grid(|_, y| if y < 0.5 { "blue" } else { "white" });
        let of = |code: &str| {
            let main = flag_main_colours(flag.clone());
            let (w, h) = (W as u32, H as u32);
            let changes =
                flag_stripe_changes(code.into(), flag.clone(), main.clone(), vec![], w, h);
            let grade = grade_freehand(
                code.into(),
                flag.clone(),
                main,
                halves.clone(),
                vec![],
                w,
                h,
            );
            (changes.drawing_needs, grade.correct)
        };
        for code in STRIPE_FLAGS {
            assert_eq!(of(code), (MAX_STRIPE_CHANGES_NEEDED, false), "{code}");
        }
        // Stripes enough in the picture, but not on the list.
        for code in ["fj", "ki", "sz", "xx"] {
            assert_eq!(of(code), (0, true), "{code}");
        }
    }
}
