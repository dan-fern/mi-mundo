//! What a question offers (requirements §3.2): the right answer and which
//! countries' names, capitals or flags are plausible wrong answers.
//! [`crate::quiz_choices`] then picks the four buttons from those.

use crate::quiz::quiz_choices;

/// What a question asks about a country.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AskedAbout {
    Name,
    Capital,
    /// Pick the flag from four: the answers are country codes.
    Flag,
}

impl AskedAbout {
    /// The word the app stores for this kind of question.
    fn word(self) -> &'static str {
        match self {
            AskedAbout::Name => "name",
            AskedAbout::Capital => "capital",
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
    pub correct: String,
    /// The buttons, in display order; `correct` is one of them.
    pub choices: Vec<String>,
    /// For every button, whose answer it is (so the app can show where a
    /// wrongly picked country is, and record what was confused with what).
    pub owners: Vec<ChoiceOwner>,
}

/// Groups of flags too alike to tell apart as small buttons (by ISO code):
/// no two from one group are offered together. Wrong answers come from the
/// nearest countries, so neighbours matter most.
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

/// The right answer: the name, the code (flags are drawn from codes), or
/// the main capital. A country with no capital gives an empty answer; the
/// app never asks a capital question about one
/// (`QuizTarget.hasCapitalQuestion`), so this only guards bad data.
fn correct_answer(kind: AskedAbout, asked: &ChoiceCountry) -> String {
    match kind {
        AskedAbout::Name => asked.name.clone(),
        AskedAbout::Flag => asked.code.clone(),
        AskedAbout::Capital => asked.capitals.first().cloned().unwrap_or_default(),
    }
}

/// Each usable wrong answer and whose it is, nearest first.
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
    }
}

/// The buttons for one question about `asked`.
///
/// - `others`: every other country on the map (`asked` itself is skipped
///   if it's there too).
/// - `excluding`: indexes of countries not to offer (already answered:
///   their names are on the map, so they could be ruled out).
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
#[uniffi::export]
pub fn question_choices(
    kind: AskedAbout,
    asked: ChoiceCountry,
    others: Vec<ChoiceCountry>,
    excluding: Vec<u32>,
    map_width: f64,
    seed: u64,
) -> QuestionChoices {
    let nearest = nearest_first(&asked, &others, &excluding, map_width);
    let candidates = wrong_answers(kind, &asked, &nearest);
    let correct = correct_answer(kind, &asked);
    let choices = quiz_choices(
        correct.clone(),
        candidates
            .iter()
            .map(|(answer, _)| answer.clone())
            .collect(),
        seed,
    );
    let owners = choices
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
        choices,
        owners,
    }
}

/// A seed for one question that stays the same within a sitting, so going
/// to another country and coming back shows the same four buttons (no
/// re-rolling until only the right answer keeps turning up), but differs
/// between sittings. FNV-1a over the UTF-8 of "attempt|country|kind", where
/// the app passes `attempt` as `UUID.uuidString` (upper case, hyphenated)
/// and `kind` is "name", "capital" or "flag": stable across launches and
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

    fn arb_country(index: u32) -> impl Strategy<Value = ChoiceCountry> {
        (
            "[A-C][a-c]{0,2}",
            prop::collection::vec("[A-C][a-c]{0,5}( City)?", 0..3),
            any::<bool>(),
            any::<bool>(),
            0.0..100.0f64,
            -50.0..50.0f64,
            prop::sample::select(vec!["RO", "MD", "TD", "FR", "MC", "ID", "XX"]),
        )
            .prop_map(move |(name, capitals, independent, has_flag, x, y, iso2)| {
                ChoiceCountry {
                    index,
                    code: format!("C{index}"),
                    iso2: iso2.into(),
                    name,
                    capitals,
                    independent,
                    has_flag,
                    anchor_x: x,
                    anchor_y: y,
                }
            })
    }

    fn arb_map() -> impl Strategy<Value = Vec<ChoiceCountry>> {
        (1usize..25).prop_flat_map(|n| (0..n as u32).map(arb_country).collect::<Vec<_>>())
    }

    proptest! {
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
                }
            }
        }
    }
}
