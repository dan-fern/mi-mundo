//! What a question offers (requirements §3.2): four buttons, holding the
//! right answer, two from neighbouring countries and one from well outside
//! the area. Names, capitals, languages or flags, by what's asked.

use std::collections::HashSet;

use crate::quiz::SplitMix64;

/// What a question asks about a country.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AskedAbout {
    Name,
    Capital,
    /// A language lots of people speak there: more than one may be right.
    Language,
    /// Pick the flag from four: the answers are country codes.
    Flag,
}

impl AskedAbout {
    /// The word the app stores for this kind of question.
    fn word(self) -> &'static str {
        match self {
            AskedAbout::Name => "name",
            AskedAbout::Capital => "capital",
            AskedAbout::Language => "language",
            AskedAbout::Flag => "flag",
        }
    }
}

/// A country as the answer rules need it.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ChoiceCountry {
    /// The app's index for the country (stable within one map file).
    pub index: u32,
    /// ADM0_A3 code ("FRA"): what a flag question's buttons stand for.
    pub code: String,
    /// ISO 3166-1 alpha-2 code ("FR"), for the look-alike flag groups.
    pub iso2: String,
    pub name: String,
    /// Capitals, the main one first. Empty if it has none.
    pub capitals: Vec<String>,
    /// Only independent countries are offered as wrong answers.
    pub independent: bool,
    /// Whether the app has a flag picture for it.
    pub has_flag: bool,
    /// Where distance is measured from, in map units: the main capital, or
    /// the label point if it has none. (The label point of a big country
    /// like Russia sits far from its neighbours.)
    pub anchor_x: f64,
    pub anchor_y: f64,
    /// Languages on its card, the main one first: each is a right answer.
    pub languages: Vec<String>,
    /// Others heard there: never offered.
    pub languages_heard: Vec<String>,
}

/// Which country an answer on a button belongs to.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ChoiceOwner {
    pub answer: String,
    pub country_index: u32,
}

/// A question's buttons.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct QuestionChoices {
    /// The right answer (for languages, the main one).
    pub correct: String,
    /// Every button that is right. Just `correct`, except for languages.
    pub right: Vec<String>,
    /// The buttons, in display order; `correct` is one of them.
    pub choices: Vec<String>,
    /// For every button, whose answer it is (so the app can show where a
    /// wrongly picked country is, and record what was confused with what).
    /// Empty for languages: many countries share one.
    pub owners: Vec<ChoiceOwner>,
}

/// Buttons shown for each question.
const BUTTONS: usize = 4;

/// How many of the nearest candidates the neighbours are drawn from: enough
/// for variety between sittings, few enough that they stay plausible (asking
/// about Peru offers Bolivia, not Mongolia).
const NEIGHBOUR_POOL: usize = 8;

/// How far a country's area reaches, as a share of the map's width (about
/// 6,000 km on the equator); beyond it is far away.
const FAR_REACH: f64 = 0.15;

/// Where neighbours are themselves far off (Australia, Tonga, Chile), the
/// area reaches this many times as far as the last of [`NEIGHBOUR_POOL`].
const FAR_FACTOR: f64 = 1.5;

/// Groups of flags too alike to tell apart as small buttons (by ISO code):
/// none is offered as a wrong answer for another in its group, and no two
/// wrong buttons share one. Most wrong answers come from the nearest
/// countries, so neighbours matter most.
pub(crate) const FLAG_LOOK_ALIKE_GROUPS: &[&[&str]] = &[
    &["MC", "ID"],             // red over white
    &["TD", "RO", "AD", "MD"], // blue, yellow, red
    &["CO", "EC", "VE"],       // yellow, blue, red
    &["HN", "SV", "NI"],       // blue, white, blue
    &["SK", "SI", "RU"],       // white, blue, red
    &["ML", "SN", "GN"],       // green, yellow, red, either way round
    &["NL", "LU"],             // red, white, blue
    &["IE", "CI"],             // green, white, orange, either way round
    &["AU", "NZ"],             // blue ensign with stars
    &["JO", "PS", "EH"],       // black, white, green, red triangle
    &["EG", "IQ", "YE"],       // red, white, black
];

/// Groups of languages too alike to set against each other: none grouped
/// with a language of the country is offered as wrong, and no two wrong
/// buttons share a group. Kept few on purpose.
const LANGUAGE_LOOK_ALIKE_GROUPS: &[&[&str]] = &[
    &["Persian", "Dari", "Tajik"],
    &["Bosnian", "Croatian", "Serbian", "Montenegrin"],
    &["Hindi", "Urdu"],
    &["Malay", "Indonesian"],
    &["Kirundi", "Kinyarwanda"],
    &["Bulgarian", "Macedonian"],
    &["Dutch", "Afrikaans"],
];

/// Languages a child has likely heard of: wrong answers once the neighbours'
/// run out, before far-away countries' languages.
const WELL_KNOWN_LANGUAGES: &[&str] = &[
    "French",
    "Portuguese",
    "German",
    "Italian",
    "Chinese",
    "Japanese",
    "Arabic",
    "Russian",
    "Hindi",
    "Turkish",
    "Greek",
    "Swahili",
];

/// How near a country is to be a neighbour for languages, as a share of the
/// map's width: about 3,000 km.
const LANGUAGE_NEIGHBOUR_REACH: f64 = 0.075;

/// Whether two languages are one, or too alike to tell apart.
fn same_or_alike(a: &str, b: &str) -> bool {
    a == b
        || LANGUAGE_LOOK_ALIKE_GROUPS
            .iter()
            .any(|group| group.contains(&a) && group.contains(&b))
}

/// FNV-1a, 64-bit: <http://www.isthe.com/chongo/tech/comp/fnv/>.
const FNV_OFFSET_BASIS: u64 = 0xCBF2_9CE4_8422_2325;
const FNV_PRIME: u64 = 0x0000_0100_0000_01B3;

/// Shortest word (in letters) that makes two capitals clash.
const MIN_CLASH_WORD_LETTERS: usize = 4;

/// The codes whose flags must never be offered with `iso2`'s.
fn look_alikes_of(iso2: &str) -> impl Iterator<Item = &'static str> + '_ {
    FLAG_LOOK_ALIKE_GROUPS
        .iter()
        .filter(move |group| group.contains(&iso2))
        .flat_map(|group| group.iter().copied())
        .filter(move |code| *code != iso2)
}

/// The ISO codes whose flags must never be offered with `iso2`'s, sorted.
#[uniffi::export]
pub fn flag_look_alikes(iso2: String) -> Vec<String> {
    let mut alike: Vec<String> = look_alikes_of(&iso2).map(String::from).collect();
    alike.sort();
    alike.dedup();
    alike
}

/// Distinctive words of a name (4+ letters, not "city"), lowercased: two
/// capitals sharing one are too close to call ("Jerusalem", "East
/// Jerusalem"). Letters are counted as a reader sees them (grapheme
/// clusters), as the app always has; the bundled names are NFC.
fn words(name: &str) -> Vec<String> {
    use unicode_segmentation::UnicodeSegmentation;
    name.to_lowercase()
        .split(|c: char| !c.is_alphabetic())
        .filter(|w| w.graphemes(true).count() >= MIN_CLASH_WORD_LETTERS && *w != "city")
        .map(String::from)
        .collect()
}

/// Squared distance between two anchors, wrapping east-west around a map
/// `map_width` wide.
fn distance_squared(a: &ChoiceCountry, b: &ChoiceCountry, map_width: f64) -> f64 {
    let dx = (a.anchor_x - b.anchor_x).abs();
    let dx = dx.min(map_width - dx);
    let dy = a.anchor_y - b.anchor_y;
    dx * dx + dy * dy
}

/// The other independent countries, answered or not, nearest first. Equally
/// near ones keep the map's order (the sort is stable).
fn nearest_first<'a>(
    asked: &ChoiceCountry,
    others: &'a [ChoiceCountry],
    map_width: f64,
) -> Vec<&'a ChoiceCountry> {
    let mut nearest: Vec<(f64, &ChoiceCountry)> = others
        .iter()
        .filter(|c| c.index != asked.index && c.independent)
        .map(|c| (distance_squared(c, asked, map_width), c))
        .collect();
    nearest.sort_by(|a, b| a.0.total_cmp(&b.0));
    nearest.into_iter().map(|(_, c)| c).collect()
}

/// The kinds in `wanted` that can be asked about it, in quiz order: a name
/// always, a capital or language if it has one, a flag if there's a picture.
#[uniffi::export]
pub fn askable_kinds(wanted: Vec<AskedAbout>, country: ChoiceCountry) -> Vec<AskedAbout> {
    [
        (AskedAbout::Name, true),
        (AskedAbout::Capital, !country.capitals.is_empty()),
        (AskedAbout::Language, !country.languages.is_empty()),
        (AskedAbout::Flag, country.has_flag),
    ]
    .into_iter()
    .filter(|(kind, askable)| *askable && wanted.contains(kind))
    .map(|(kind, _)| kind)
    .collect()
}

/// The right answer: the name, the code (flags are drawn from codes), the
/// main capital or the main language. A country with no capital or language
/// gives an empty answer; the app never asks such a question
/// ([`askable_kinds`]), so this only guards bad data.
fn correct_answer(kind: AskedAbout, asked: &ChoiceCountry) -> String {
    match kind {
        AskedAbout::Name => asked.name.clone(),
        AskedAbout::Flag => asked.code.clone(),
        AskedAbout::Capital => asked.capitals.first().cloned().unwrap_or_default(),
        AskedAbout::Language => asked.languages.first().cloned().unwrap_or_default(),
    }
}

/// What a language question picks its other buttons from, most plausible
/// first:
///
/// 1. one of `asked`'s other card languages, if any (by `seed`): the only
///    candidate that is also right;
/// 2. the main languages of countries nearby, nearest first;
/// 3. [`WELL_KNOWN_LANGUAGES`];
/// 4. the main languages of countries farther off, nearest first.
///
/// None of 2 to 4 is, or is too alike to, a language spoken there, and no two
/// of them are alike.
fn language_candidates(
    asked: &ChoiceCountry,
    nearest: &[&ChoiceCountry],
    map_width: f64,
    seed: u64,
) -> Vec<String> {
    let mut found: Vec<&str> = Vec::new();
    let others = asked.languages.get(1..).unwrap_or_default();
    if !others.is_empty() {
        // Not `seed` itself, so this stays apart from the keyed draws.
        found.push(&others[SplitMix64(!seed).below(others.len())]);
    }
    let reach = LANGUAGE_NEIGHBOUR_REACH * map_width;
    let (close, farther): (Vec<_>, Vec<_>) = nearest
        .iter()
        .partition(|c| distance_squared(c, asked, map_width) <= reach * reach);
    let wrong = close
        .iter()
        .filter_map(main_language)
        .chain(WELL_KNOWN_LANGUAGES.iter().copied())
        .chain(farther.iter().filter_map(main_language));
    found.extend(none_alike(wrong, &spoken_in(asked)));
    found.into_iter().map(String::from).collect()
}

fn main_language<'a>(c: &&'a ChoiceCountry) -> Option<&'a str> {
    c.languages.first().map(String::as_str)
}

/// The languages a country's card has or that are heard there.
fn spoken_in(c: &ChoiceCountry) -> Vec<&str> {
    c.languages
        .iter()
        .chain(&c.languages_heard)
        .map(String::as_str)
        .collect()
}

/// `languages` in order, without those alike to one of `taken` or to an
/// earlier one.
fn none_alike<'a>(languages: impl Iterator<Item = &'a str>, taken: &[&str]) -> Vec<&'a str> {
    let mut kept: Vec<&str> = Vec::new();
    for language in languages {
        let clash = taken
            .iter()
            .chain(&kept)
            .any(|t| same_or_alike(t, language));
        if !clash {
            kept.push(language);
        }
    }
    kept
}

/// The languages that can be the pick from far away: the main languages of
/// countries beyond the area, each once. None is spoken in `asked`, or on the
/// card of a country inside the area (Spanish isn't far from Chad, with
/// Equatorial Guinea so near), or alike to one of those.
fn far_languages(
    asked: &ChoiceCountry,
    nearest: &[&ChoiceCountry],
    map_width: f64,
    reach_squared: f64,
) -> Vec<String> {
    let (inside, beyond): (Vec<&ChoiceCountry>, Vec<&ChoiceCountry>) = nearest
        .iter()
        .partition(|c| distance_squared(c, asked, map_width) <= reach_squared);
    let mut at_home: HashSet<&str> = spoken_in(asked).into_iter().collect();
    at_home.extend(
        inside
            .iter()
            .flat_map(|c| c.languages.iter().map(String::as_str)),
    );
    let seen: HashSet<&str> = beyond.iter().filter_map(main_language).collect();
    seen.into_iter()
        .filter(|language| !at_home.iter().any(|h| same_or_alike(h, language)))
        .map(String::from)
        .collect()
}

/// The square of how far `asked`'s area reaches ([`FAR_REACH`],
/// [`FAR_FACTOR`]). `nearest` is every independent country, answered or not,
/// so what counts as far never changes during a sitting.
fn area_reach_squared(asked: &ChoiceCountry, nearest: &[&ChoiceCountry], map_width: f64) -> f64 {
    let last_neighbour = nearest
        .iter()
        .take(NEIGHBOUR_POOL)
        .next_back()
        .map_or(0.0, |c| distance_squared(c, asked, map_width).sqrt());
    let reach = (FAR_REACH * map_width).max(FAR_FACTOR * last_neighbour);
    reach * reach
}

/// An answer that may go on a button beside the right one.
#[derive(Debug, Clone)]
struct Candidate<'a> {
    answer: String,
    /// Whose it is; nobody's for a language, which many share.
    owner: Option<&'a ChoiceCountry>,
}

/// Each name, capital or flag that's safe to offer, nearest first. Languages
/// have their own lists ([`language_candidates`], [`far_languages`]).
fn wrong_answers<'a>(
    kind: AskedAbout,
    asked: &ChoiceCountry,
    nearest: &[&'a ChoiceCountry],
) -> Vec<Candidate<'a>> {
    let own: Vec<String> = asked.capitals.iter().flat_map(|c| words(c)).collect();
    nearest
        .iter()
        .filter_map(|&c| {
            let answer = match kind {
                AskedAbout::Name => c.name.clone(),
                AskedAbout::Flag => {
                    let alike = look_alikes_of(&asked.iso2).any(|code| code == c.iso2);
                    (c.has_flag && !alike).then(|| c.code.clone())?
                }
                AskedAbout::Capital => {
                    let capital = c.capitals.first()?;
                    let clash = asked.capitals.contains(capital)
                        || words(capital).iter().any(|w| own.contains(w));
                    (!clash).then(|| capital.clone())?
                }
                AskedAbout::Language => return None,
            };
            Some(Candidate {
                answer,
                owner: Some(c),
            })
        })
        .collect()
}

/// Without blanks, the right answer and repeats: a shared answer belongs to
/// the nearest country giving it.
fn usable<'a>(candidates: Vec<Candidate<'a>>, correct: &str) -> Vec<Candidate<'a>> {
    let mut seen = HashSet::from([correct.to_string()]);
    candidates
        .into_iter()
        .filter(|c| !c.answer.trim().is_empty() && seen.insert(c.answer.clone()))
        .collect()
}

/// Whether two answers can't both be wrong buttons.
fn too_alike(kind: AskedAbout, a: &Candidate, b: &Candidate) -> bool {
    let flags_alike = || {
        let (a, b) = (a.owner, b.owner);
        a.zip(b)
            .is_some_and(|(a, b)| look_alikes_of(&a.iso2).any(|code| code == b.iso2))
    };
    a.answer == b.answer
        || match kind {
            AskedAbout::Flag => flags_alike(),
            AskedAbout::Language => same_or_alike(&a.answer, &b.answer),
            AskedAbout::Name | AskedAbout::Capital => false,
        }
}

/// Where `answer` comes in one of a question's three draws. Keyed by the
/// answer itself, not by its place in a list: answering other countries
/// shrinks the lists during a sitting, and that mustn't re-roll the buttons.
/// Each draw has its own salt, or the far pick (the lowest of a hundred or so
/// keys) would nearly always be placed first.
fn key(seed: u64, draw: &str, answer: &str) -> u64 {
    SplitMix64(seed ^ fnv1a(&format!("{draw}|{answer}"))).next()
}

/// The answers to put beside the right one: one from `far`, then neighbours
/// from `near` (most plausible first), three in all if there are that many.
/// With nothing far, a third neighbour.
///
/// `pool` holds the neighbours to draw from, counting any already answered
/// (which `near` leaves out). If it filled up from farther away instead, a
/// newcomer could push out a neighbour the kid has already seen on a button.
/// Only when it runs out do farther ones follow, nearest first.
fn draw<'a, 'b>(
    kind: AskedAbout,
    near: &'b [Candidate<'a>],
    far: &'b [Candidate<'a>],
    pool: &HashSet<String>,
    seed: u64,
) -> Vec<&'b Candidate<'a>> {
    let mut picked: Vec<&Candidate> = far
        .iter()
        .min_by_key(|c| key(seed, "far", &c.answer))
        .into_iter()
        .collect();
    let (mut neighbours, farther): (Vec<&Candidate>, Vec<&Candidate>) =
        near.iter().partition(|c| pool.contains(&c.answer));
    neighbours.sort_by_key(|c| key(seed, "near", &c.answer));
    for neighbour in neighbours.into_iter().chain(farther) {
        if picked.len() < BUTTONS - 1 && !picked.iter().any(|p| too_alike(kind, p, neighbour)) {
            picked.push(neighbour);
        }
    }
    picked
}

/// The buttons for one question about `asked`.
///
/// - `others`: every other country on the map (`asked` itself is skipped
///   if it's there too).
/// - `excluding`: indexes of countries not to offer (already answered:
///   their names are on the map, so they could be ruled out). Not for
///   languages: none are shown on the map.
/// - `map_width`: the map's width in the anchors' units. Distance wraps
///   around the ±180° line, so Tonga's neighbours are Samoa and Fiji, not
///   Mexico.
/// - `seed`: which wrong answers and what order ([`question_seed`]).
///
/// Wrong answers are other independent countries': two of the nearest
/// [`NEIGHBOUR_POOL`] (the next nearest once those are answered) and one from
/// beyond the area ([`area_reach_squared`]).
/// For a capital question, none is one of `asked`'s own capitals or shares a
/// word with one (both "Jerusalem" and "East Jerusalem" are arguably right).
/// For a flag question, only countries with a flag, and never a look-alike
/// ([`FLAG_LOOK_ALIKE_GROUPS`]). See [`correct_answer`] for a country with
/// no capital. There are fewer buttons only if too few answers are safe.
///
/// A language question is different: every card language is right, the main
/// one is always offered and at most one other, in a neighbour's place
/// ([`language_candidates`]); the far one is always wrong.
#[uniffi::export]
pub fn question_choices(
    kind: AskedAbout,
    asked: ChoiceCountry,
    others: Vec<ChoiceCountry>,
    excluding: Vec<u32>,
    map_width: f64,
    seed: u64,
) -> QuestionChoices {
    let nearest = nearest_first(&asked, &others, map_width);
    let reach_squared = area_reach_squared(&asked, &nearest, map_width);
    let correct = correct_answer(kind, &asked);
    let nobodys = |answers: Vec<String>| -> Vec<Candidate> {
        answers
            .into_iter()
            .map(|answer| Candidate {
                answer,
                owner: None,
            })
            .collect()
    };
    let pool_of = |candidates: &[Candidate]| -> HashSet<String> {
        candidates
            .iter()
            .take(NEIGHBOUR_POOL)
            .map(|c| c.answer.clone())
            .collect()
    };
    let (near, far, pool) = match kind {
        AskedAbout::Language => {
            let near = nobodys(language_candidates(&asked, &nearest, map_width, seed));
            let far = nobodys(far_languages(&asked, &nearest, map_width, reach_squared));
            let pool = pool_of(&near);
            (near, far, pool)
        }
        _ => {
            let pool = pool_of(&usable(wrong_answers(kind, &asked, &nearest), &correct));
            let left: Vec<&ChoiceCountry> = nearest
                .into_iter()
                .filter(|c| !excluding.contains(&c.index))
                .collect();
            let near = usable(wrong_answers(kind, &asked, &left), &correct);
            let far = near
                .iter()
                .filter(|c| {
                    c.owner
                        .is_some_and(|o| distance_squared(o, &asked, map_width) > reach_squared)
                })
                .cloned()
                .collect();
            (near, far, pool)
        }
    };

    // Each button with whose answer it is.
    let own = (kind != AskedAbout::Language).then_some(asked.index);
    let mut buttons = vec![(correct.clone(), own)];
    buttons.extend(
        draw(kind, &near, &far, &pool, seed)
            .into_iter()
            .map(|c| (c.answer.clone(), c.owner.map(|o| o.index))),
    );
    buttons.sort_by_key(|(answer, _)| key(seed, "place", answer));

    let choices: Vec<String> = buttons.iter().map(|(answer, _)| answer.clone()).collect();
    let right = choices
        .iter()
        .filter(|answer| {
            **answer == correct
                || (kind == AskedAbout::Language && asked.languages.contains(answer))
        })
        .cloned()
        .collect();
    let owners = buttons
        .into_iter()
        .filter_map(|(answer, owner)| {
            owner.map(|country_index| ChoiceOwner {
                answer,
                country_index,
            })
        })
        .collect();
    QuestionChoices {
        correct,
        right,
        choices,
        owners,
    }
}

/// A seed for one question that stays the same within a sitting, so going
/// to another country and coming back shows the same buttons (no re-rolling
/// until only the right answer keeps turning up; one goes only when its own
/// country has been answered), but differs between sittings. FNV-1a over the
/// UTF-8 of "attempt|country|kind", where the app passes `attempt` as
/// `UUID.uuidString` (upper case, hyphenated) and `kind` is "name",
/// "capital", "language" or "flag": stable across launches and devices.
#[uniffi::export]
pub fn question_seed(attempt: String, country: String, kind: AskedAbout) -> u64 {
    fnv1a(&format!("{attempt}|{country}|{}", kind.word()))
}

fn fnv1a(text: &str) -> u64 {
    text.bytes().fold(FNV_OFFSET_BASIS, |hash, byte| {
        (hash ^ u64::from(byte)).wrapping_mul(FNV_PRIME)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;
    use std::collections::{BTreeMap, BTreeSet};

    fn country(index: u32, name: &str, x: f64, y: f64) -> ChoiceCountry {
        ChoiceCountry {
            index,
            code: format!("C{index:02}"),
            iso2: format!("X{index}"),
            name: name.into(),
            capitals: vec![format!("{name} City")],
            independent: true,
            has_flag: true,
            anchor_x: x,
            anchor_y: y,
            languages: vec![format!("{name}ish")],
            languages_heard: vec![],
        }
    }

    /// A row of countries one unit apart along x, index = x.
    fn row(n: u32) -> Vec<ChoiceCountry> {
        (0..n)
            .map(|i| country(i, &format!("Land{i:02}"), f64::from(i), 0.0))
            .collect()
    }

    fn all_wrong_answers(
        kind: AskedAbout,
        asked: &ChoiceCountry,
        others: &[ChoiceCountry],
        width: f64,
    ) -> Vec<String> {
        let mut seen = std::collections::BTreeSet::new();
        for seed in 0..300 {
            let made = question_choices(kind, asked.clone(), others.to_vec(), vec![], width, seed);
            seen.extend(made.choices.into_iter().filter(|c| *c != made.correct));
        }
        seen.into_iter().collect()
    }

    #[test]
    fn wrong_names_are_the_nearest_independent_countries() {
        let others = row(20);
        let asked = others[0].clone();
        let seen = all_wrong_answers(AskedAbout::Name, &asked, &others, 1_000.0);
        // Pool of 8 nearest: Land01..Land08.
        let expected: Vec<String> = (1..=8).map(|i| format!("Land{i:02}")).collect();
        assert_eq!(seen, expected);
    }

    #[test]
    fn distance_wraps_around_the_map_edge() {
        // Width 100: x=98 and x=99 are 2 and 1 away from x=0 across the edge.
        let mut others: Vec<ChoiceCountry> = (10..30)
            .map(|i| country(i, &format!("Mid{i}"), f64::from(i), 0.0))
            .collect();
        others.push(country(98, "West", 98.0, 0.0));
        others.push(country(99, "Wester", 99.0, 0.0));
        let asked = country(0, "Tonga", 0.0, 0.0);
        let seen = all_wrong_answers(AskedAbout::Name, &asked, &others, 100.0);
        assert!(seen.contains(&"West".to_string()) && seen.contains(&"Wester".to_string()));
        assert!(
            !seen.contains(&"Mid17".to_string()),
            "8 nearest: 98, 99, 10..=15"
        );
        assert!(seen.contains(&"Mid15".to_string()));
    }

    #[test]
    fn equally_near_countries_keep_the_maps_order() {
        let asked = country(0, "Here", 0.0, 0.0);
        let others: Vec<ChoiceCountry> = (1..=12)
            .map(|i| country(i, &format!("Twin{i:02}"), 1.0, 0.0))
            .collect();
        let seen = all_wrong_answers(AskedAbout::Name, &asked, &others, 1_000.0);
        let expected: Vec<String> = (1..=8).map(|i| format!("Twin{i:02}")).collect();
        assert_eq!(seen, expected);
    }

    #[test]
    fn distance_counts_both_directions() {
        // North-south matters as much as east-west: (0, 3) is nearer than
        // (4, 0), and (-3, 0) as near as (3, 0).
        let asked = country(0, "Here", 10.0, 10.0);
        let mut others: Vec<ChoiceCountry> = (1..=6)
            .map(|i| country(i, &format!("Near{i}"), 10.0 + f64::from(i) * 0.1, 13.0))
            .collect();
        others.push(country(20, "West", 7.0, 10.0));
        others.push(country(21, "East", 13.0, 10.0));
        others.push(country(22, "FarEast", 14.0, 10.0));
        others.push(country(23, "FarSouth", 10.0, 14.5));
        others.push(country(24, "FarNorth", 10.0, 5.5));
        let seen = all_wrong_answers(AskedAbout::Name, &asked, &others, 1_000.0);
        assert!(seen.contains(&"West".to_string()) && seen.contains(&"East".to_string()));
        for far in ["FarEast", "FarSouth", "FarNorth"] {
            assert!(!seen.contains(&far.to_string()), "{far} is too far");
        }
    }

    #[test]
    fn a_capital_sharing_a_word_with_the_right_one_is_never_wrong() {
        let mut israel = country(0, "Israel", 0.0, 0.0);
        israel.capitals = vec!["Jerusalem".into()];
        let mut palestine = country(1, "Palestine", 0.5, 0.0);
        palestine.capitals = vec!["East Jerusalem".into()];
        let mut jordan = country(2, "Jordan", 1.0, 0.0);
        jordan.capitals = vec!["Amman".into()];
        let mut nowhere = country(4, "Nowhere", 0.2, 0.0);
        nowhere.capitals = vec![]; // nearest, but has no answer to offer
        let others = vec![
            nowhere,
            palestine.clone(),
            jordan,
            country(3, "Lebanon", 1.5, 0.0),
        ];
        let seen = all_wrong_answers(AskedAbout::Capital, &israel, &others, 1_000.0);
        assert_eq!(seen, vec!["Amman".to_string(), "Lebanon City".to_string()]);
        let seen = all_wrong_answers(
            AskedAbout::Capital,
            &palestine,
            &[israel.clone(), others[2].clone()],
            1_000.0,
        );
        assert_eq!(seen, vec!["Amman".to_string()]);
    }

    #[test]
    fn another_of_the_countrys_own_capitals_is_never_wrong() {
        let mut bolivia = country(0, "Bolivia", 0.0, 0.0);
        bolivia.capitals = vec!["Sucre".into(), "La Paz".into()];
        let mut other = country(1, "Elsewhere", 1.0, 0.0);
        other.capitals = vec!["La Paz".into()];
        let made = question_choices(
            AskedAbout::Capital,
            bolivia,
            vec![other],
            vec![],
            1_000.0,
            1,
        );
        assert_eq!(made.correct, "Sucre");
        assert_eq!(made.choices, vec!["Sucre".to_string()]);
    }

    #[test]
    fn words_ignore_short_ones_and_city() {
        assert_eq!(words("Mexico City"), vec!["mexico".to_string()]);
        assert_eq!(words("San José"), vec!["josé".to_string()]);
        assert!(words("La Paz").is_empty());
        // "City" alone doesn't make two capitals clash.
        let mut kuwait = country(0, "Kuwait", 0.0, 0.0);
        kuwait.capitals = vec!["Kuwait City".into()];
        let mut panama = country(1, "Panama", 1.0, 0.0);
        panama.capitals = vec!["Panama City".into()];
        let made = question_choices(
            AskedAbout::Capital,
            kuwait,
            vec![panama],
            vec![],
            1_000.0,
            1,
        );
        assert!(made.choices.contains(&"Panama City".to_string()));
    }

    #[test]
    fn a_country_with_no_capital_has_a_blank_right_answer() {
        let mut nowhere = country(0, "Nowhere", 0.0, 0.0);
        nowhere.capitals = vec![];
        let made = question_choices(AskedAbout::Capital, nowhere, row(5), vec![], 1_000.0, 1);
        assert_eq!(made.correct, "");
        assert_eq!(made.choices.iter().filter(|c| c.is_empty()).count(), 1);
    }

    #[test]
    fn flags_never_offer_a_look_alike_or_a_country_without_a_flag() {
        let mut romania = country(0, "Romania", 0.0, 0.0);
        romania.iso2 = "RO".into();
        let mut others = row(12);
        others.remove(0);
        others[0].iso2 = "MD".into(); // nearest: Moldova, a look-alike
        others[1].iso2 = "TD".into();
        others[2].has_flag = false;
        let seen = all_wrong_answers(AskedAbout::Flag, &romania, &others, 1_000.0);
        for banned in [&others[0].code, &others[1].code, &others[2].code] {
            assert!(!seen.contains(banned), "{banned} offered with Romania");
        }
        assert_eq!(seen.len(), 8);
        let made = question_choices(
            AskedAbout::Flag,
            romania.clone(),
            others,
            vec![],
            1_000.0,
            3,
        );
        assert_eq!(made.correct, romania.code);
    }

    #[test]
    fn look_alike_groups_are_symmetric_and_never_include_the_code_itself() {
        assert_eq!(flag_look_alikes("RO".into()), vec!["AD", "MD", "TD"]);
        assert_eq!(flag_look_alikes("MD".into()), vec!["AD", "RO", "TD"]);
        // Only Jordan's small star tells them apart.
        assert_eq!(flag_look_alikes("JO".into()), vec!["EH", "PS"]);
        assert_eq!(flag_look_alikes("EG".into()), vec!["IQ", "YE"]);
        assert!(flag_look_alikes("FR".into()).is_empty());
        for group in FLAG_LOOK_ALIKE_GROUPS {
            for a in *group {
                let alike = flag_look_alikes(a.to_string());
                assert!(!alike.contains(&a.to_string()));
                for b in *group {
                    if a != b {
                        assert!(alike.contains(&b.to_string()));
                        assert!(flag_look_alikes(b.to_string()).contains(&a.to_string()));
                    }
                }
            }
        }
    }

    #[test]
    fn when_two_countries_share_an_answer_the_nearer_one_owns_it() {
        let asked = country(0, "Here", 0.0, 0.0);
        let mut far = country(5, "Twin", 5.0, 0.0);
        far.capitals = vec!["Same".into()];
        let mut near = country(1, "Twin", 1.0, 0.0);
        near.capitals = vec!["Same".into()];
        let made = question_choices(AskedAbout::Name, asked, vec![far, near], vec![], 1_000.0, 1);
        let twin = made.owners.iter().find(|o| o.answer == "Twin").unwrap();
        assert_eq!(twin.country_index, 1);
    }

    #[test]
    fn the_seed_is_pinned_to_what_the_app_used_before() {
        // FNV-1a of "A|FRA|name": the value the Swift version computed, so
        // a sitting started before this moved keeps its buttons. The Swift
        // test `testAQuestionSeedIsPinned` checks the app's side.
        assert_eq!(
            question_seed("A".into(), "FRA".into(), AskedAbout::Name),
            0x682D_6E41_016C_52CE
        );
        assert_eq!(
            question_seed("A".into(), "FRA".into(), AskedAbout::Name),
            fnv(b"A|FRA|name")
        );
        assert_eq!(
            question_seed("".into(), "".into(), AskedAbout::Flag),
            fnv(b"||flag")
        );
        assert_eq!(
            question_seed("".into(), "".into(), AskedAbout::Language),
            fnv(b"||language")
        );
        assert_eq!(fnv(b""), 0xCBF2_9CE4_8422_2325);
        assert_eq!(
            fnv(b"a"),
            0xAF63_DC4C_8601_EC8C,
            "published FNV-1a test vector"
        );
        assert_ne!(
            question_seed("A".into(), "FRA".into(), AskedAbout::Name),
            question_seed("A".into(), "FRA".into(), AskedAbout::Capital)
        );
    }

    fn fnv(bytes: &[u8]) -> u64 {
        bytes.iter().fold(0xCBF2_9CE4_8422_2325, |h, b| {
            (h ^ u64::from(*b)).wrapping_mul(0x100_0000_01B3)
        })
    }

    /// Name, capital and flag buttons for one seed, with neighbours and far
    /// countries: a change here re-rolls every iPad's buttons.
    #[test]
    fn name_capital_and_flag_draws_are_pinned() {
        let mut others = row(20);
        for (c, letter) in others.iter_mut().zip('a'..) {
            c.capitals = vec![format!("Port{letter}")];
        }
        let draw = |kind| {
            question_choices(kind, others[0].clone(), others.clone(), vec![2], 100.0, 42).choices
        };
        assert_eq!(draw(AskedAbout::Name), PINNED_NAMES);
        assert_eq!(draw(AskedAbout::Capital), PINNED_CAPITALS);
        assert_eq!(draw(AskedAbout::Flag), PINNED_FLAGS);
    }

    const PINNED_NAMES: [&str; 4] = ["Land04", "Land00", "Land08", "Land18"];
    const PINNED_CAPITALS: [&str; 4] = ["Portf", "Porte", "Ports", "Porta"];
    const PINNED_FLAGS: [&str; 4] = ["C03", "C00", "C18", "C04"];

    /// A country `x` along the row speaking `languages`, the main one first.
    fn speaking(index: u32, x: f64, languages: &[&str]) -> ChoiceCountry {
        ChoiceCountry {
            languages: strings(languages),
            ..country(index, &format!("Land{index:02}"), x, 0.0)
        }
    }

    fn strings(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    /// [`language_candidates`] as `question_choices` calls it.
    fn candidates(
        asked: &ChoiceCountry,
        others: &[ChoiceCountry],
        width: f64,
        seed: u64,
    ) -> Vec<String> {
        let nearest = nearest_first(asked, others, width);
        language_candidates(asked, &nearest, width, seed)
    }

    fn ask(asked: &ChoiceCountry, others: &[ChoiceCountry], seed: u64) -> QuestionChoices {
        question_choices(
            AskedAbout::Language,
            asked.clone(),
            others.to_vec(),
            vec![],
            1_000.0,
            seed,
        )
    }

    #[test]
    fn wrong_languages_are_neighbours_then_well_known_then_farther_ones() {
        // Width 1000: neighbours are within 75.
        let asked = speaking(0, 0.0, &["Here"]);
        let mut dependent = speaking(7, 1.0, &["Territorial"]);
        dependent.independent = false;
        let others = [
            speaking(1, 200.0, &["Farther"]),
            speaking(2, 75.0, &["Edge", "Second"]),
            speaking(3, 76.0, &["Beyond"]),
            speaking(4, 10.0, &["Next"]),
            speaking(5, 5.0, &[]),
            speaking(6, 300.0, &["French"]), // already among the well known
            dependent,
            asked.clone(),
        ];
        let mut expected = strings(&["Next", "Edge"]);
        expected.extend(strings(WELL_KNOWN_LANGUAGES));
        expected.extend(strings(&["Beyond", "Farther"]));
        assert_eq!(candidates(&asked, &others, 1_000.0, 1), expected);
    }

    #[test]
    fn a_language_spoken_there_or_alike_to_one_is_never_wrong() {
        let mut asked = speaking(0, 0.0, &["Serbian"]);
        asked.languages_heard = strings(&["Urdu", "German"]);
        let others = [
            speaking(1, 1.0, &["Serbian"]),
            speaking(2, 2.0, &["Croatian"]), // alike to the card's
            speaking(3, 3.0, &["Hindi"]),    // alike to one heard
            speaking(4, 4.0, &["German"]),   // heard
            speaking(5, 5.0, &["Malay"]),
            speaking(6, 6.0, &["Indonesian"]), // alike to a nearer wrong one
            speaking(7, 7.0, &["Malay"]),      // twice
            speaking(8, 8.0, &["Tajik"]),
        ];
        let got = candidates(&asked, &others, 1_000.0, 1);
        assert_eq!(got[..3], strings(&["Malay", "Tajik", "French"]));
        for banned in [
            "Serbian",
            "Croatian",
            "Hindi",
            "Urdu",
            "German",
            "Indonesian",
        ] {
            assert!(!got.contains(&banned.to_string()), "{banned}");
        }
        assert_eq!(got.iter().filter(|l| *l == "Malay").count(), 1);
    }

    #[test]
    fn languages_are_alike_only_within_one_group() {
        assert!(same_or_alike("Urdu", "Urdu"));
        assert!(same_or_alike("Hindi", "Urdu") && same_or_alike("Urdu", "Hindi"));
        assert!(same_or_alike("Dari", "Tajik"));
        assert!(!same_or_alike("Hindi", "Dari"));
        assert!(!same_or_alike("Hindi", "French"));
        assert!(!same_or_alike("French", "Urdu"));
    }

    #[test]
    fn one_other_card_language_leads_and_the_seed_picks_which() {
        let asked = speaking(0, 0.0, &["Main", "Two", "Three"]);
        let firsts: Vec<String> = (0..8)
            .map(|seed| candidates(&asked, &[], 1_000.0, seed).remove(0))
            .collect();
        assert_eq!(firsts, PINNED_SECOND);
        for seed in 0..50 {
            let got = candidates(&asked, &[], 1_000.0, seed);
            // Then only languages not spoken there.
            assert_eq!(got[1..], strings(WELL_KNOWN_LANGUAGES));
        }
    }

    const PINNED_SECOND: [&str; 8] = ["Two", "Three", "Three", "Two", "Two", "Three", "Two", "Two"];

    #[test]
    fn a_language_question_has_the_main_one_and_at_most_one_more_right() {
        let asked = speaking(0, 0.0, &["Main", "Two", "Three"]);
        let others: Vec<ChoiceCountry> = (1..12)
            .map(|i| speaking(i, f64::from(i), &[&format!("L{i}")]))
            .collect();
        let mut others_shown = std::collections::BTreeSet::new();
        let mut rights = std::collections::BTreeSet::new();
        for seed in 0..500 {
            let made = ask(&asked, &others, seed);
            assert_eq!(made.correct, "Main");
            assert_eq!(made.choices.len(), 4);
            assert!(made.owners.is_empty());
            assert!(made.right.contains(&made.correct));
            rights.insert(made.right.len());
            let card: Vec<String> = made
                .choices
                .iter()
                .filter(|c| asked.languages.contains(c))
                .cloned()
                .collect();
            assert_eq!(made.right, card, "every card language on a button is right");
            others_shown.extend(made.right.into_iter().filter(|r| r != "Main"));
        }
        assert_eq!(rights, [1, 2].into());
        assert_eq!(
            others_shown.into_iter().collect::<Vec<_>>(),
            ["Three", "Two"]
        );
    }

    #[test]
    fn countries_already_answered_still_lend_their_languages() {
        let asked = speaking(0, 0.0, &["Main"]);
        let others: Vec<ChoiceCountry> = (1..4)
            .map(|i| speaking(i, f64::from(i), &[&format!("L{i}")]))
            .collect();
        let made = |excluding| {
            question_choices(
                AskedAbout::Language,
                asked.clone(),
                others.clone(),
                excluding,
                1_000.0,
                5,
            )
        };
        assert_eq!(made(vec![1, 2, 3]), made(vec![]));
    }

    #[test]
    fn a_country_with_no_language_has_a_blank_right_answer() {
        let made = ask(&speaking(0, 0.0, &[]), &[], 1);
        assert_eq!(made.correct, "");
        assert_eq!(made.right, [""]);
    }

    /// `Land{index}`, `x` along the row from the asked country at 0.
    fn at(index: u32, x: f64) -> ChoiceCountry {
        country(index, &format!("Land{index:02}"), x, 0.0)
    }

    /// The asked country and countries at these places, numbered from 1.
    fn map_at(places: &[f64]) -> Vec<ChoiceCountry> {
        let mut map = vec![at(0, 0.0)];
        map.extend((1..).zip(places).map(|(i, x)| at(i, *x)));
        map
    }

    /// Neighbours at 1 to 8, then countries at `more`.
    fn neighbours_and(more: &[f64]) -> Vec<ChoiceCountry> {
        let mut places: Vec<f64> = (1..=8).map(f64::from).collect();
        places.extend(more);
        map_at(&places)
    }

    /// The wrong names over 200 seeds, each with how often it was offered.
    fn wrong_names(map: &[ChoiceCountry], excluding: &[u32], width: f64) -> BTreeMap<u32, u32> {
        let mut seen = BTreeMap::new();
        for seed in 0..200 {
            let made = names(map, excluding, width, seed);
            for owner in made.owners.iter().filter(|o| o.country_index != 0) {
                *seen.entry(owner.country_index).or_default() += 1;
            }
        }
        seen
    }

    /// A name question about the first country of `map`.
    fn names(map: &[ChoiceCountry], excluding: &[u32], width: f64, seed: u64) -> QuestionChoices {
        question_choices(
            AskedAbout::Name,
            map[0].clone(),
            map.to_vec(),
            excluding.to_vec(),
            width,
            seed,
        )
    }

    #[test]
    fn two_neighbours_and_one_from_far_off() {
        let map = neighbours_and(&[200.0, 300.0, 400.0]);
        for seed in 0..200 {
            let made = names(&map, &[], 1_000.0, seed);
            assert_eq!(made.choices.len(), 4);
            let far = made.owners.iter().filter(|o| o.country_index > 8).count();
            assert_eq!(far, 1, "seed {seed}: {:?}", made.choices);
        }
        let seen = wrong_names(&map, &[], 1_000.0);
        assert_eq!(
            seen.keys().copied().collect::<Vec<_>>(),
            [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
        );
    }

    #[test]
    fn far_is_strictly_beyond_the_reach() {
        // 0.15 of a width of 1000 is 150; index 9 is on the edge.
        let seen = wrong_names(&neighbours_and(&[150.0, 150.5]), &[], 1_000.0);
        assert!(!seen.contains_key(&9), "the edge is inside");
        assert_eq!(seen[&10], 200, "just beyond is far");
    }

    #[test]
    fn a_remote_countrys_area_reaches_past_its_eighth_neighbour() {
        // The eighth nearest is at 200, so the area reaches 300.
        let mut places: Vec<f64> = (1..=7).map(f64::from).collect();
        places.extend([200.0, 250.0, 300.0, 300.5]);
        let seen = wrong_names(&map_at(&places), &[], 1_000.0);
        assert!(
            !seen.contains_key(&9) && !seen.contains_key(&10),
            "{seen:?}"
        );
        assert_eq!(seen[&11], 200);
    }

    #[test]
    fn what_is_far_wraps_around_the_map_edge() {
        // x=900 is 100 away across the edge, x=800 is 200.
        let seen = wrong_names(&neighbours_and(&[900.0, 800.0]), &[], 1_000.0);
        assert!(!seen.contains_key(&9));
        assert_eq!(seen[&10], 200);
    }

    #[test]
    fn with_fewer_than_eight_countries_the_last_one_sets_the_area() {
        // The last is at 200, so the area reaches 300 and nothing is far.
        let seen = wrong_names(&map_at(&[10.0, 20.0, 30.0, 200.0]), &[], 1_000.0);
        assert_eq!(seen.len(), 4);
        assert!(seen[&4] < 200, "not the far pick: {seen:?}");
    }

    #[test]
    fn with_nothing_far_a_third_neighbour_takes_its_place() {
        let map = neighbours_and(&[9.0, 10.0]);
        for seed in 0..200 {
            assert_eq!(names(&map, &[], 1_000.0, seed).choices.len(), 4);
        }
        let seen = wrong_names(&map, &[], 1_000.0);
        assert_eq!(
            seen.keys().copied().collect::<Vec<_>>(),
            [1, 2, 3, 4, 5, 6, 7, 8]
        );
    }

    #[test]
    fn with_no_neighbours_left_there_are_fewer_buttons() {
        let map = neighbours_and(&[200.0]);
        let everyone: Vec<u32> = (1..=9).collect();
        assert_eq!(names(&map, &everyone, 1_000.0, 1).choices, ["Land00"]);
        // Only the far one is left: it is offered once.
        let made = names(&map, &everyone[..8], 1_000.0, 1);
        assert_eq!(made.choices.len(), 2);
    }

    #[test]
    fn excluding_a_far_country_moves_the_far_pick_only_if_it_was_the_pick() {
        let map = neighbours_and(&[200.0, 210.0, 220.0, 230.0, 240.0]);
        for seed in 0..50 {
            let before = names(&map, &[], 1_000.0, seed);
            let pick = before
                .owners
                .iter()
                .map(|o| o.country_index)
                .find(|i| *i > 8)
                .unwrap();
            for gone in 9..=13 {
                let after = names(&map, &[gone], 1_000.0, seed);
                if gone == pick {
                    assert_eq!(after.choices.len(), 4);
                    assert_ne!(after.choices, before.choices);
                } else {
                    assert_eq!(after, before, "seed {seed} without {gone}");
                }
            }
        }
    }

    #[test]
    fn answering_the_neighbours_does_not_move_the_area() {
        // Without its eight neighbours, the eighth nearest left is at 200:
        // measured again, the area would reach 300 and take 200 in.
        let mut more: Vec<f64> = (100..107).map(f64::from).collect();
        more.push(200.0);
        let map = neighbours_and(&more);
        let neighbours: Vec<u32> = (1..=8).collect();
        let seen = wrong_names(&map, &neighbours, 1_000.0);
        assert_eq!(seen[&16], 200, "still the far pick: {seen:?}");
    }

    #[test]
    fn two_alike_flags_are_never_both_wrong() {
        let mut map = neighbours_and(&[200.0]);
        // Two groups among the neighbours, and the far one alike to another.
        for (index, iso2) in [
            (1, "MD"),
            (2, "TD"),
            (3, "SK"),
            (4, "SI"),
            (5, "MC"),
            (9, "ID"),
        ] {
            map[index].iso2 = iso2.into();
        }
        for seed in 0..300 {
            let made = question_choices(
                AskedAbout::Flag,
                map[0].clone(),
                map.clone(),
                vec![],
                1_000.0,
                seed,
            );
            assert_eq!(made.choices.len(), 4);
            let offered = |code: &str| made.choices.contains(&code.to_string());
            assert!(offered("C09"), "the far one is chosen first");
            assert!(!offered("C05"), "so never one alike to it");
            assert!(!(offered("C01") && offered("C02")), "{:?}", made.choices);
            assert!(!(offered("C03") && offered("C04")), "{:?}", made.choices);
        }
    }

    #[test]
    fn once_the_neighbours_are_used_up_the_next_nearest_follow() {
        let map = neighbours_and(&[10.0, 20.0, 30.0, 40.0]);
        let seen = |answered: std::ops::RangeInclusive<u32>| {
            let answered: Vec<u32> = answered.collect();
            wrong_names(&map, &answered, 1_000.0)
        };
        assert_eq!(seen(1..=8), [(9, 200), (10, 200), (11, 200)].into());
        // One neighbour left: it comes before the farther ones.
        assert_eq!(seen(1..=7), [(8, 200), (9, 200), (10, 200)].into());
    }

    /// `others` behind eight neighbours with no language, which hold the
    /// area to 150 of a width of 1000.
    fn beside_eight(others: Vec<ChoiceCountry>) -> Vec<ChoiceCountry> {
        let neighbours = (1..=8).map(|i| speaking(100 + i, f64::from(i), &[]));
        neighbours.chain(others).collect()
    }

    #[test]
    fn a_language_on_a_card_inside_the_area_is_not_far() {
        let mut asked = speaking(0, 0.0, &["Here"]);
        asked.languages_heard = strings(&["Heard"]);
        let others = [
            speaking(1, 100.0, &["Inner", "Spanish", "Malay"]),
            speaking(2, 200.0, &["Spanish"]),
            speaking(3, 210.0, &["Indonesian"]), // alike to Malay
            speaking(4, 220.0, &["Quechua", "Second"]), // only the main one
            speaking(8, 225.0, &["Heard"]),
            speaking(5, 230.0, &["Quechua"]),
            speaking(6, 240.0, &["Aymara"]),
            speaking(7, 250.0, &[]),
        ];
        let nearest = nearest_first(&asked, &others, 1_000.0);
        let mut far = far_languages(&asked, &nearest, 1_000.0, 150.0 * 150.0);
        far.sort();
        assert_eq!(far, ["Aymara", "Quechua"]);
        // On the edge is inside, as for the other kinds.
        let edge = far_languages(&asked, &nearest, 1_000.0, 220.0 * 220.0);
        assert_eq!(edge, ["Aymara"]);
    }

    #[test]
    fn each_far_language_is_as_likely_however_many_speak_it() {
        let asked = speaking(0, 0.0, &["Here"]);
        let mut others: Vec<ChoiceCountry> = (1..=9)
            .map(|i| speaking(i, 200.0 + f64::from(i), &["Quechua"]))
            .collect();
        others.push(speaking(10, 300.0, &["Aymara"]));
        let others = beside_eight(others);
        let aymara = (0..1_000)
            .filter(|seed| {
                ask(&asked, &others, *seed)
                    .choices
                    .contains(&"Aymara".to_string())
            })
            .count();
        assert!((420..580).contains(&aymara), "{aymara}");
    }

    #[test]
    fn a_neighbours_language_is_never_alike_to_the_far_one() {
        let mut asked = speaking(0, 0.0, &["Here"]);
        // Two well-known ones fewer, so that Hindi is in the pool.
        asked.languages_heard = strings(&["French", "German"]);
        let mut others = beside_eight(vec![speaking(1, 200.0, &["Quechua"])]);
        let hindi = |others: &[ChoiceCountry]| {
            (0..200).any(|seed| {
                let choices = ask(&asked, others, seed).choices;
                choices.contains(&"Hindi".to_string())
            })
        };
        assert!(hindi(&others));
        others.last_mut().unwrap().languages = strings(&["Urdu"]);
        assert!(!hindi(&others), "beside Urdu, the far one");
    }

    #[test]
    fn a_second_right_language_takes_a_neighbours_place() {
        let asked = speaking(0, 0.0, &["Main", "Two"]);
        let others = beside_eight(vec![speaking(1, 200.0, &["Quechua"])]);
        let mut rights = BTreeSet::new();
        for seed in 0..300 {
            let made = ask(&asked, &others, seed);
            assert_eq!(made.choices.len(), 4);
            assert!(made.choices.contains(&"Main".to_string()));
            assert!(made.choices.contains(&"Quechua".to_string()), "{seed}");
            assert!(!made.right.contains(&"Quechua".to_string()));
            rights.insert(made.right.len());
        }
        assert_eq!(rights, [1, 2].into());
    }

    #[test]
    fn the_same_seed_gives_the_same_buttons() {
        let map = neighbours_and(&[200.0, 300.0]);
        assert_eq!(names(&map, &[], 1_000.0, 42), names(&map, &[], 1_000.0, 42));
    }

    #[test]
    fn the_far_pick_and_the_right_answer_can_be_anywhere() {
        let map = neighbours_and(&(20..120).map(|i| f64::from(i) * 10.0).collect::<Vec<_>>());
        let mut far = [0u32; 4];
        let mut right = [0u32; 4];
        for seed in 0..1_000 {
            let made = names(&map, &[], 5_000.0, seed);
            let slot = |index: fn(u32) -> bool| {
                made.owners
                    .iter()
                    .position(|o| index(o.country_index))
                    .unwrap()
            };
            far[slot(|i| i > 8)] += 1;
            right[slot(|i| i == 0)] += 1;
        }
        for count in far.into_iter().chain(right) {
            assert!((180..320).contains(&count), "{far:?} {right:?}");
        }
    }

    #[test]
    fn blanks_repeats_and_the_right_answer_are_never_wrong() {
        let mut map = map_at(&[1.0, 2.0, 3.0, 4.0, 5.0, 6.0]);
        for (c, name) in map
            .iter_mut()
            .zip(["Lima", "", "  ", "Quito", "Quito", "Lima", "La Paz"])
        {
            c.name = name.into();
        }
        let mut choices = names(&map, &[], 1_000.0, 7).choices;
        choices.sort();
        assert_eq!(choices, ["La Paz", "Lima", "Quito"]);
    }

    #[test]
    fn a_blank_right_answer_is_still_offered_once() {
        let mut map = map_at(&[1.0, 2.0]);
        map[0].name = "  ".into();
        map[1].name = "  ".into();
        assert_eq!(names(&map, &[], 1_000.0, 1).choices.len(), 2);
    }

    #[test]
    fn the_pool_counts_usable_candidates_not_raw_ones() {
        // A blank and a repeat ahead don't push the eighth usable one out of
        // the pool; the ninth usable one never comes up.
        let mut map = map_at(&(1..=11).map(f64::from).collect::<Vec<_>>());
        map[1].name = "".into();
        map[3].name = map[2].name.clone();
        let seen = wrong_names(&map, &[], 1_000.0);
        assert_eq!(
            seen.keys().copied().collect::<Vec<_>>(),
            [2, 4, 5, 6, 7, 8, 9, 10]
        );
    }

    #[test]
    fn different_sittings_vary_the_order_and_the_wrong_answers() {
        let map = neighbours_and(&[]);
        let all: Vec<QuestionChoices> = (0..100)
            .map(|seed| names(&map, &[], 1_000.0, seed))
            .collect();
        for slot in 0..4 {
            assert!(
                all.iter().any(|c| c.choices[slot] == "Land00"),
                "slot {slot}"
            );
        }
        let used: HashSet<&String> = all.iter().flat_map(|c| &c.choices).collect();
        assert_eq!(
            used.len(),
            1 + NEIGHBOUR_POOL,
            "every near candidate gets used"
        );
    }

    #[test]
    fn askable_kinds_are_the_wanted_ones_it_has_in_quiz_order() {
        use AskedAbout::{Capital, Flag, Language, Name};
        let all = vec![Flag, Language, Capital, Name, Name];
        let full = country(0, "Full", 0.0, 0.0);
        assert_eq!(
            askable_kinds(all.clone(), full.clone()),
            [Name, Capital, Language, Flag]
        );
        assert_eq!(
            askable_kinds(vec![Language, Name], full.clone()),
            [Name, Language]
        );
        assert!(askable_kinds(vec![], full.clone()).is_empty());
        let lacking = |change: fn(&mut ChoiceCountry)| {
            let mut c = full.clone();
            change(&mut c);
            askable_kinds(all.clone(), c)
        };
        assert_eq!(lacking(|c| c.capitals.clear()), [Name, Language, Flag]);
        assert_eq!(lacking(|c| c.languages.clear()), [Name, Capital, Flag]);
        assert_eq!(lacking(|c| c.has_flag = false), [Name, Capital, Language]);
    }

    fn arb_languages() -> impl Strategy<Value = Vec<String>> {
        let pool = vec![
            "Hindi", "Urdu", "Serbian", "Croatian", "French", "Greek", "Fon", "Ewe", "Twi",
        ];
        prop::sample::subsequence(pool, 0..4)
            .prop_shuffle()
            .prop_map(|l| strings(&l))
    }

    fn arb_country(index: u32) -> impl Strategy<Value = ChoiceCountry> {
        (
            "[A-C][a-c]{0,2}",
            prop::collection::vec("[A-C][a-c]{0,5}( City)?", 0..3),
            any::<bool>(),
            any::<bool>(),
            0.0..100.0f64,
            -50.0..50.0f64,
            prop::sample::select(vec!["RO", "MD", "TD", "FR", "MC", "ID", "XX"]),
            (arb_languages(), arb_languages()),
        )
            .prop_map(
                move |(name, capitals, independent, has_flag, x, y, iso2, spoken)| ChoiceCountry {
                    index,
                    code: format!("C{index}"),
                    iso2: iso2.into(),
                    name,
                    capitals,
                    independent,
                    has_flag,
                    anchor_x: x,
                    anchor_y: y,
                    languages: spoken.0,
                    languages_heard: spoken.1,
                },
            )
    }

    fn arb_map() -> impl Strategy<Value = Vec<ChoiceCountry>> {
        (1usize..25).prop_flat_map(|n| (0..n as u32).map(arb_country).collect::<Vec<_>>())
    }

    proptest! {
        /// Answering countries that are on no button leaves every button
        /// where it was. (Flags: their codes are never shared.)
        #[test]
        fn a_button_goes_only_when_its_own_country_is_answered(
            map in arb_map(),
            pick in any::<prop::sample::Index>(),
            answered in prop::collection::vec(0u32..25, 0..20),
            seed: u64,
        ) {
            let asked = map[pick.index(map.len())].clone();
            let mut excluding = Vec::new();
            let flags = |excluding: &[u32]| question_choices(
                AskedAbout::Flag, asked.clone(), map.clone(), excluding.to_vec(), 100.0, seed);
            let mut before = flags(&excluding);
            for gone in answered {
                excluding.push(gone);
                let after = flags(&excluding);
                let shown = before.owners.iter().any(|o| o.country_index == gone);
                if !shown || gone == asked.index {
                    prop_assert_eq!(&after, &before, "{} answered", gone);
                }
                before = after;
            }
        }

        #[test]
        fn every_language_question_follows_the_rules(
            map in arb_map(),
            pick in any::<prop::sample::Index>(),
            seed: u64,
        ) {
            let asked = map[pick.index(map.len())].clone();
            prop_assume!(!asked.languages.is_empty());
            let made = question_choices(
                AskedAbout::Language,
                asked.clone(),
                map.clone(),
                vec![],
                100.0,
                seed,
            );
            // A far language is always one of them, if there is one.
            let nearest = nearest_first(&asked, &map, 100.0);
            let reach_squared = area_reach_squared(&asked, &nearest, 100.0);
            let far = far_languages(&asked, &nearest, 100.0, reach_squared);
            prop_assert!(far.is_empty() || made.choices.iter().any(|c| far.contains(c)));
            // There are always enough well-known languages for four.
            prop_assert_eq!(made.choices.len(), 4);
            prop_assert_eq!(&made.correct, &asked.languages[0]);
            prop_assert!(made.choices.contains(&made.correct));
            prop_assert!((1..=2).contains(&made.right.len()));
            prop_assert!(made.owners.is_empty());
            let distinct: HashSet<&String> = made.choices.iter().collect();
            prop_assert_eq!(distinct.len(), 4);
            let wrong: Vec<&String> =
                made.choices.iter().filter(|c| !made.right.contains(c)).collect();
            for (i, w) in wrong.iter().enumerate() {
                for spoken in asked.languages.iter().chain(&asked.languages_heard) {
                    prop_assert!(!same_or_alike(w, spoken), "{} with {}", w, spoken);
                }
                for other in &wrong[i + 1..] {
                    prop_assert!(!same_or_alike(w, other), "{} and {}", w, other);
                }
            }
            prop_assert!(made.right.iter().all(|r| asked.languages.contains(r)));
        }

        #[test]
        fn every_question_is_well_formed(
            map in arb_map(),
            pick in any::<prop::sample::Index>(),
            kind in prop::sample::select(vec![AskedAbout::Name, AskedAbout::Capital, AskedAbout::Flag]),
            excluding in prop::collection::vec(0u32..25, 0..5),
            seed: u64,
        ) {
            let asked = map[pick.index(map.len())].clone();
            let made = question_choices(kind, asked.clone(), map.clone(), excluding.clone(), 100.0, seed);
            prop_assert!((1..=4).contains(&made.choices.len()));
            prop_assert_eq!(made.choices.iter().filter(|c| **c == made.correct).count(), 1);
            prop_assert_eq!(made.owners.len(), made.choices.len());
            let distinct: std::collections::HashSet<&String> = made.choices.iter().collect();
            prop_assert_eq!(distinct.len(), made.choices.len(), "no button twice");
            if kind == AskedAbout::Name {
                // As many buttons as there are different names to offer, up to 4.
                let offerable: std::collections::HashSet<&String> = map
                    .iter()
                    .filter(|c| c.index != asked.index && c.independent && !excluding.contains(&c.index))
                    .map(|c| &c.name)
                    .filter(|name| **name != made.correct)
                    .collect();
                prop_assert_eq!(made.choices.len(), 4.min(1 + offerable.len()));
            }
            let alike = flag_look_alikes(asked.iso2.clone());
            let nearest = nearest_first(&asked, &map, 100.0);
            let reach_squared = area_reach_squared(&asked, &nearest, 100.0);
            let beyond = |c: &ChoiceCountry| distance_squared(c, &asked, 100.0) > reach_squared;
            let everyone = usable(wrong_answers(kind, &asked, &nearest), &made.correct);
            let pool: Vec<&String> = everyone.iter().take(NEIGHBOUR_POOL).map(|c| &c.answer).collect();
            let left: Vec<&ChoiceCountry> =
                nearest.into_iter().filter(|c| !excluding.contains(&c.index)).collect();
            let all = usable(wrong_answers(kind, &asked, &left), &made.correct);
            // Wrong answers come from the pool or from beyond the area (or,
            // once the pool is used up, from next nearest), and one is from
            // beyond if any can be. A flag may stay in the pool for being
            // alike to one on a button.
            let pool_used_up = kind != AskedAbout::Flag
                && all.iter().all(|c| !pool.contains(&&c.answer) || made.choices.contains(&c.answer));
            let wrong: Vec<&Candidate> = all.iter().filter(|c| made.choices.contains(&c.answer)).collect();
            prop_assert_eq!(wrong.len() + 1, made.choices.len());
            for c in &wrong {
                prop_assert!(pool.contains(&&c.answer) || beyond(c.owner.unwrap()) || pool_used_up || kind == AskedAbout::Flag);
            }
            if all.iter().any(|c| beyond(c.owner.unwrap())) {
                prop_assert!(wrong.iter().any(|c| beyond(c.owner.unwrap())));
            }
            if kind == AskedAbout::Flag {
                for (i, a) in wrong.iter().enumerate() {
                    for b in &wrong[i + 1..] {
                        let theirs = flag_look_alikes(a.owner.unwrap().iso2.clone());
                        prop_assert!(!theirs.contains(&b.owner.unwrap().iso2));
                    }
                }
            }
            for owner in &made.owners {
                prop_assert!(made.choices.contains(&owner.answer));
                if owner.country_index == asked.index {
                    prop_assert_eq!(&owner.answer, &made.correct);
                    continue;
                }
                let whose = map.iter().find(|c| c.index == owner.country_index).unwrap();
                prop_assert!(whose.index != asked.index && whose.independent);
                prop_assert!(!excluding.contains(&whose.index));
                match kind {
                    AskedAbout::Name => prop_assert_eq!(&whose.name, &owner.answer),
                    AskedAbout::Flag => {
                        prop_assert!(whose.has_flag && !alike.contains(&whose.iso2));
                        prop_assert_eq!(&whose.code, &owner.answer);
                    }
                    AskedAbout::Capital => {
                        prop_assert!(!asked.capitals.contains(&owner.answer));
                        let own: Vec<String> = asked.capitals.iter().flat_map(|c| words(c)).collect();
                        prop_assert!(words(&owner.answer).iter().all(|w| !own.contains(w)));
                    }
                    // Its own property: it has no owners.
                    AskedAbout::Language => unreachable!(),
                }
            }
        }
    }
}
