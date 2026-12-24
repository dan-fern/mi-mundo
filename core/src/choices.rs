//! What a question offers (requirements §3.2): the right answer and which
//! countries' names, capitals, languages or flags are plausible wrong
//! answers. [`crate::quiz_choices`] then picks the four buttons from those.

use std::collections::HashSet;

use crate::quiz::{SplitMix64, quiz_choices};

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

/// Groups of flags too alike to tell apart as small buttons (by ISO code):
/// none is offered as a wrong answer for another in its group. Wrong answers
/// come from the nearest countries, so neighbours matter most.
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

/// The countries that may give a wrong answer, nearest first. Equally near
/// ones keep the map's order (the sort is stable).
fn nearest_first<'a>(
    asked: &ChoiceCountry,
    others: &'a [ChoiceCountry],
    excluding: &[u32],
    map_width: f64,
) -> Vec<&'a ChoiceCountry> {
    let mut nearest: Vec<(f64, &ChoiceCountry)> = others
        .iter()
        .filter(|c| c.index != asked.index && c.independent && !excluding.contains(&c.index))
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
        // Not `seed` itself: quiz_choices draws with that, and reusing it
        // would tie which language is picked to whether it gets a button.
        found.push(&others[SplitMix64(!seed).below(others.len())]);
    }
    let reach = LANGUAGE_NEIGHBOUR_REACH * map_width;
    let (near, far): (Vec<_>, Vec<_>) = nearest
        .iter()
        .partition(|c| distance_squared(c, asked, map_width) <= reach * reach);
    fn main<'a>(c: &&'a ChoiceCountry) -> Option<&'a str> {
        c.languages.first().map(String::as_str)
    }
    let spoken: HashSet<&str> = asked
        .languages
        .iter()
        .chain(&asked.languages_heard)
        .map(String::as_str)
        .collect();
    let wrong = near
        .iter()
        .filter_map(main)
        .chain(WELL_KNOWN_LANGUAGES.iter().copied())
        .chain(far.iter().filter_map(main));
    let mut kept: Vec<&str> = Vec::new();
    for language in wrong {
        let clash = spoken.iter().any(|s| same_or_alike(s, language))
            || kept.iter().any(|k| same_or_alike(k, language));
        if !clash {
            kept.push(language);
        }
    }
    found.extend(kept);
    found.into_iter().map(String::from).collect()
}

/// Each usable wrong answer and whose it is, nearest first. Languages aren't
/// anyone's ([`language_candidates`]).
fn wrong_answers(
    kind: AskedAbout,
    asked: &ChoiceCountry,
    nearest: &[&ChoiceCountry],
) -> Vec<(String, u32)> {
    match kind {
        AskedAbout::Name => nearest.iter().map(|c| (c.name.clone(), c.index)).collect(),
        AskedAbout::Flag => nearest
            .iter()
            .filter(|c| c.has_flag && !look_alikes_of(&asked.iso2).any(|code| code == c.iso2))
            .map(|c| (c.code.clone(), c.index))
            .collect(),
        AskedAbout::Capital => {
            let own: Vec<String> = asked.capitals.iter().flat_map(|c| words(c)).collect();
            nearest
                .iter()
                .filter_map(|c| {
                    let capital = c.capitals.first()?;
                    let clash = asked.capitals.contains(capital)
                        || words(capital).iter().any(|w| own.contains(w));
                    (!clash).then(|| (capital.clone(), c.index))
                })
                .collect()
        }
        AskedAbout::Language => Vec::new(),
    }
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
/// Wrong answers are other independent countries, nearest first. For a
/// capital question, none is one of `asked`'s own capitals or shares a word
/// with one (both "Jerusalem" and "East Jerusalem" are arguably right). For
/// a flag question, only countries with a flag, and never a look-alike
/// ([`FLAG_LOOK_ALIKE_GROUPS`]). See [`correct_answer`] for a country with
/// no capital.
///
/// A language question is different: every card language is right, the main
/// one is always offered and at most one other ([`language_candidates`]).
#[uniffi::export]
pub fn question_choices(
    kind: AskedAbout,
    asked: ChoiceCountry,
    others: Vec<ChoiceCountry>,
    excluding: Vec<u32>,
    map_width: f64,
    seed: u64,
) -> QuestionChoices {
    let excluding = match kind {
        AskedAbout::Language => Vec::new(),
        _ => excluding,
    };
    let nearest = nearest_first(&asked, &others, &excluding, map_width);
    let candidates = wrong_answers(kind, &asked, &nearest);
    let correct = correct_answer(kind, &asked);
    let offered = match kind {
        AskedAbout::Language => language_candidates(&asked, &nearest, map_width, seed),
        _ => candidates
            .iter()
            .map(|(answer, _)| answer.clone())
            .collect(),
    };
    let choices = quiz_choices(correct.clone(), offered, seed);
    let right = choices
        .iter()
        .filter(|answer| {
            **answer == correct
                || (kind == AskedAbout::Language && asked.languages.contains(answer))
        })
        .cloned()
        .collect();
    let owned: &[String] = match kind {
        AskedAbout::Language => &[],
        _ => &choices,
    };
    let owners = owned
        .iter()
        .map(|answer| {
            // Every button is the right answer or one of `candidates`
            // (quiz_choices only picks from those); a shared answer belongs
            // to the nearest country giving it.
            let owner = if *answer == correct {
                Some(asked.index)
            } else {
                candidates
                    .iter()
                    .find(|(a, _)| a == answer)
                    .map(|(_, index)| *index)
            };
            debug_assert!(owner.is_some(), "button {answer:?} has no owner");
            ChoiceOwner {
                answer: answer.clone(),
                country_index: owner.unwrap_or(asked.index),
            }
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
/// to another country and coming back shows the same four buttons (no
/// re-rolling until only the right answer keeps turning up), but differs
/// between sittings. FNV-1a over the UTF-8 of "attempt|country|kind", where
/// the app passes `attempt` as `UUID.uuidString` (upper case, hyphenated)
/// and `kind` is "name", "capital", "language" or "flag": stable across launches and
/// devices.
#[uniffi::export]
pub fn question_seed(attempt: String, country: String, kind: AskedAbout) -> u64 {
    format!("{attempt}|{country}|{}", kind.word())
        .bytes()
        .fold(FNV_OFFSET_BASIS, |hash, byte| {
            (hash ^ u64::from(byte)).wrapping_mul(FNV_PRIME)
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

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

    /// Name, capital and flag buttons as they were before languages were
    /// added: a sitting keeps its buttons across the update.
    #[test]
    fn name_capital_and_flag_draws_are_pinned() {
        let mut others = row(20);
        for (c, letter) in others.iter_mut().zip('a'..) {
            c.capitals = vec![format!("Port{letter}")];
        }
        let draw = |kind| {
            question_choices(
                kind,
                others[0].clone(),
                others.clone(),
                vec![2],
                1_000.0,
                42,
            )
            .choices
        };
        assert_eq!(draw(AskedAbout::Name), PINNED_NAMES);
        assert_eq!(draw(AskedAbout::Capital), PINNED_CAPITALS);
        assert_eq!(draw(AskedAbout::Flag), PINNED_FLAGS);
    }

    const PINNED_NAMES: [&str; 4] = ["Land00", "Land07", "Land09", "Land01"];
    const PINNED_CAPITALS: [&str; 4] = ["Porta", "Porth", "Portj", "Portb"];
    const PINNED_FLAGS: [&str; 4] = ["C00", "C07", "C09", "C01"];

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
        let nearest = nearest_first(asked, others, &[], width);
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
        #[test]
        fn every_language_question_follows_the_rules(
            map in arb_map(),
            pick in any::<prop::sample::Index>(),
            seed: u64,
        ) {
            let asked = map[pick.index(map.len())].clone();
            prop_assume!(!asked.languages.is_empty());
            let made = ask(&asked, &map, seed);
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
            for owner in &made.owners {
                prop_assert!(made.choices.contains(&owner.answer));
                if owner.answer == made.correct {
                    prop_assert_eq!(owner.country_index, asked.index);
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
