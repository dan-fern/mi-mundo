//! Checks the bundled country facts (apple/MiMundo/Resources/Countries.json)
//! against the map and the content rules in docs/REQUIREMENTS.md §4.

use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::process::Command;
use std::sync::OnceLock;

use mimundo_core::map::{World, equal_earth};
use mimundo_core::{
    AskedAbout, ChoiceCountry, QuestionChoices, askable_kinds, flag_look_alikes, question_choices,
};
use serde_json::Value;

const RESOURCES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../apple/MiMundo/Resources");

fn facts() -> &'static serde_json::Map<String, Value> {
    static FACTS: OnceLock<serde_json::Map<String, Value>> = OnceLock::new();
    FACTS.get_or_init(|| {
        let text = std::fs::read_to_string(format!("{RESOURCES}/Countries.json")).unwrap();
        serde_json::from_str::<Value>(&text)
            .unwrap()
            .as_object()
            .unwrap()
            .clone()
    })
}

fn world() -> &'static World {
    static WORLD: OnceLock<std::sync::Arc<World>> = OnceLock::new();
    WORLD.get_or_init(|| {
        World::new(std::fs::read(format!("{RESOURCES}/World.bin")).unwrap()).unwrap()
    })
}

/// ISO code of the country at a lon/lat, with tolerance in map units.
fn iso_at(lon: f64, lat: f64, tolerance: f32) -> Option<String> {
    let (x, y) = equal_earth(lon, lat);
    let countries = world().countries();
    world()
        .country_at(x as f32, y as f32, tolerance)
        .map(|i| countries[i as usize].iso2.clone())
}

fn strings(v: &Value) -> Vec<&str> {
    v.as_array()
        .unwrap()
        .iter()
        .map(|s| s.as_str().unwrap())
        .collect()
}

fn points(v: &Value) -> Vec<(&str, f64, f64)> {
    v.as_array()
        .unwrap()
        .iter()
        .map(|p| {
            (
                p["name"].as_str().unwrap(),
                p["lon"].as_f64().unwrap(),
                p["lat"].as_f64().unwrap(),
            )
        })
        .collect()
}

#[test]
fn facts_and_map_cover_the_same_countries() {
    let on_map: BTreeSet<String> = world()
        .countries()
        .into_iter()
        .map(|c| c.iso2)
        .filter(|iso| iso != "-99")
        .collect();
    let with_facts: BTreeSet<String> = facts().keys().cloned().collect();
    assert_eq!(on_map, with_facts);
}

#[test]
fn every_capital_has_a_location_in_the_same_order() {
    for (iso, f) in facts() {
        let names: Vec<&str> = points(&f["capitalPoints"]).iter().map(|p| p.0).collect();
        assert_eq!(names, strings(&f["capitals"]), "{iso}");
    }
}

#[test]
fn capitals_sit_in_their_own_country() {
    // Pitcairn's and the Turks and Caicos' capitals are on islands the
    // 1:50m outlines leave out (tools/build-countries.py).
    for (iso, f) in facts()
        .iter()
        .filter(|(iso, _)| !["PN", "TC"].contains(&iso.as_str()))
    {
        for (name, lon, lat) in points(&f["capitalPoints"]) {
            // On land it must be this country; a coastal capital may fall
            // just offshore of the simplified coastline (build-countries.py
            // checks it's close), but never inside a neighbour.
            let at = iso_at(lon, lat, 0.0);
            assert!(
                at.is_none() || at.as_deref() == Some(iso.as_str()),
                "{iso} {name} is in {at:?}"
            );
        }
    }
}

#[test]
fn landmarks_are_not_inside_another_country() {
    // Sites that span a border (UNESCO transboundary sites, shared lakes
    // and falls): the point can land on the other side.
    let shared = [
        "Victoria Falls",
        "Iguazu Falls",
        "Mount Everest",
        "Lake Titicaca",
        "Dead Sea",
        "Białowieża Forest",
        "W-Arly-Pendjari Complex",
        "Koutammakou",
        "Sangha Trinational",
        "Mount Nimba Strict Nature Reserve",
        "Stone Circles of Senegambia",
        "Old City of Jerusalem",
        "Maloti-Drakensberg Park",
        "Landscapes of Dauria",
    ];
    let mut wrong = Vec::new();
    for (iso, f) in facts() {
        for (name, lon, lat) in points(&f["landmarks"]) {
            if let Some(other) = iso_at(lon, lat, 0.0) {
                if &other != iso && !shared.contains(&name) {
                    wrong.push(format!("{iso} {name} is in {other}"));
                }
            }
        }
    }
    assert!(wrong.is_empty(), "{wrong:#?}");
}

#[test]
fn lists_are_short_enough_for_the_card() {
    for (iso, f) in facts() {
        for key in ["capitals", "languages", "landmarks"] {
            assert!(f[key].as_array().unwrap().len() <= 3, "{iso} {key}");
        }
        let uninhabited = f["population"].is_null();
        assert!(
            uninhabited || !strings(&f["languages"]).is_empty(),
            "{iso} has no language"
        );
    }
}

#[test]
fn only_uninhabited_places_have_no_population() {
    let none: BTreeSet<&str> = facts()
        .iter()
        .filter(|(_, f)| f["population"].is_null())
        .map(|(iso, _)| iso.as_str())
        .collect();
    assert_eq!(none, BTreeSet::from(["AQ", "GS", "HM", "IO", "TF"]));
}

#[test]
fn populations_are_plausible() {
    for (iso, f) in facts() {
        if let Some(p) = f["population"].as_u64() {
            assert!((30..1_600_000_000).contains(&p), "{iso}: {p}");
        }
    }
    for iso in ["CN", "IN"] {
        assert!(
            facts()[iso]["population"].as_u64().unwrap() > 1_000_000_000,
            "{iso}"
        );
    }
}

#[test]
fn no_landmark_is_about_atrocities_or_burials() {
    let heavy = [
        "genocide",
        "memorial",
        "concentration",
        "auschwitz",
        "massacre",
        "prison",
        "slave",
        "cemetery",
        "nuclear",
        "bikini",
    ];
    for (iso, f) in facts() {
        for (name, _, _) in points(&f["landmarks"]) {
            let lower = name.to_lowercase();
            assert!(!heavy.iter().any(|w| lower.contains(w)), "{iso}: {name}");
        }
    }
}

#[test]
fn border_decisions_hold() {
    // docs/REQUIREMENTS.md §4.
    let caps = |iso: &str| strings(&facts()[iso]["capitals"]).join(", ");
    assert_eq!(caps("TW"), "Taipei");
    assert!(caps("IL").contains("Jerusalem"));
    assert!(caps("PS").contains("Jerusalem"));
    assert_eq!(caps("UA"), "Kyiv");
    assert!(caps("YE").starts_with("Sanaa"));
}

#[test]
fn landmarks_belong_to_one_country_unless_shared() {
    let mut owners: HashMap<&str, Vec<&str>> = HashMap::new();
    for (iso, f) in facts() {
        for (name, _, _) in points(&f["landmarks"]) {
            owners.entry(name).or_default().push(iso);
        }
    }
    let mut shared: Vec<String> = owners
        .iter()
        .filter(|(_, isos)| isos.len() > 1)
        .map(|(name, isos)| format!("{name}: {isos:?}"))
        .collect();
    shared.sort();
    // Today: 10 genuinely shared sites (Victoria Falls, Iguazu, Titicaca…).
    assert!(shared.len() <= 12, "many shared landmarks: {shared:#?}");
}

#[test]
fn text_is_clean() {
    let is_qid =
        |s: &str| s.starts_with('Q') && s[1..].chars().all(|c| c.is_ascii_digit()) && s.len() > 1;
    for (iso, f) in facts() {
        let mut all: Vec<&str> = strings(&f["capitals"]);
        all.extend(strings(&f["languages"]));
        all.extend(strings(&f["languagesHeard"]));
        all.extend(points(&f["landmarks"]).iter().map(|p| p.0));
        for s in all {
            assert!(
                !s.is_empty() && s.trim() == s && !s.contains("  "),
                "{iso}: {s:?}"
            );
            assert!(!is_qid(s), "{iso}: unresolved Wikidata id {s}");
        }
    }
}

#[test]
fn every_country_has_a_flag() {
    for iso in facts().keys() {
        let set = format!(
            "{RESOURCES}/Flags.xcassets/flag-{}.imageset",
            iso.to_lowercase()
        );
        assert!(std::path::Path::new(&set).is_dir(), "no flag for {iso}");
    }
}

#[test]
fn independent_countries_are_marked_for_quiz_presets() {
    let independent = |iso: &str| {
        facts()[iso]["independent"]
            .as_bool()
            .unwrap_or_else(|| panic!("{iso} lacks independent"))
    };
    let count = facts().keys().filter(|iso| independent(iso)).count();
    assert!(
        (193..=200).contains(&count),
        "{count} independent countries"
    );
    for iso in ["FR", "US", "TW", "PS", "XK", "VA", "TV"] {
        assert!(independent(iso), "{iso}");
    }
    // Territories, and Antarctica (nobody lives there).
    for iso in ["GL", "PR", "HK", "BM", "AQ", "FK", "EH"] {
        assert!(!independent(iso), "{iso}");
    }
}

#[test]
fn quiz_regions_are_quiz_sized() {
    let mut sizes: HashMap<&str, usize> = HashMap::new();
    for (iso, f) in facts() {
        let region = f["region"]
            .as_str()
            .unwrap_or_else(|| panic!("{iso} has no region"));
        if f["independent"].as_bool().unwrap() {
            *sizes.entry(region).or_default() += 1;
        }
    }
    assert!(sizes.len() >= 20, "{sizes:?}");
    for (region, n) in &sizes {
        assert!(*n <= 14, "{region} has {n} countries");
    }
    let region = |iso: &str| facts()[iso]["region"].as_str().unwrap();
    assert_eq!(region("MX"), "North America");
    assert_eq!(region("HR"), "Balkans");
    assert_eq!(region("SA"), "Arabian Peninsula");
    assert_eq!(region("JM"), "Caribbean");
}

// The language question (core/src/choices.rs) over the real data.

/// Every country as the app passes it (`choiceCountry` in QuizPlay.swift),
/// with the map's width.
fn choice_countries() -> &'static (Vec<ChoiceCountry>, f64) {
    static COUNTRIES: OnceLock<(Vec<ChoiceCountry>, f64)> = OnceLock::new();
    COUNTRIES.get_or_init(|| {
        let metas = world().countries();
        let left = metas.iter().map(|m| m.min_x).fold(f32::MAX, f32::min);
        let right = metas.iter().map(|m| m.max_x).fold(f32::MIN, f32::max);
        let countries = metas
            .into_iter()
            .map(|m| {
                let f = facts().get(&m.iso2);
                let list = |key| {
                    f.map(|f| strings(&f[key]).into_iter().map(String::from).collect())
                        .unwrap_or_default()
                };
                let capital = f.and_then(|f| points(&f["capitalPoints"]).first().copied());
                let (anchor_x, anchor_y) = capital
                    .map(|(_, lon, lat)| equal_earth(lon, lat))
                    .unwrap_or((m.label_x.into(), m.label_y.into()));
                ChoiceCountry {
                    index: m.index,
                    code: m.id,
                    iso2: m.iso2,
                    name: m.name,
                    capitals: list("capitals"),
                    independent: f.is_some_and(|f| f["independent"] == true),
                    has_flag: true,
                    anchor_x,
                    anchor_y,
                    languages: list("languages"),
                    languages_heard: list("languagesHeard"),
                }
            })
            .collect();
        (countries, f64::from(right - left))
    })
}

fn language_question(asked: &ChoiceCountry, seed: u64) -> QuestionChoices {
    let (countries, width) = choice_countries();
    question_choices(
        AskedAbout::Language,
        asked.clone(),
        countries.clone(),
        vec![],
        *width,
        seed,
    )
}

/// The groups of languages too alike to set against each other, as agreed.
/// A copy on purpose: this checks the buttons, not the list that made them.
fn alike(a: &str, b: &str) -> bool {
    [
        &["Persian", "Dari", "Tajik"][..],
        &["Bosnian", "Croatian", "Serbian", "Montenegrin"],
        &["Hindi", "Urdu"],
        &["Malay", "Indonesian"],
        &["Kirundi", "Kinyarwanda"],
        &["Bulgarian", "Macedonian"],
        &["Dutch", "Afrikaans"],
    ]
    .iter()
    .any(|g| g.contains(&a) && g.contains(&b))
}

#[test]
fn every_language_question_is_fair() {
    let (countries, _) = choice_countries();
    let mut asked_about = 0;
    for asked in countries.iter().filter(|c| !c.languages.is_empty()) {
        asked_about += 1;
        for seed in 0..12 {
            let made = language_question(asked, seed);
            let who = format!("{} seed {seed}: {:?}", asked.iso2, made.choices);
            assert_eq!(made.choices.len(), 4, "{who}");
            assert_eq!(made.correct, asked.languages[0], "{who}");
            assert!(made.choices.contains(&made.correct), "{who}");
            assert!((1..=2).contains(&made.right.len()), "{who}");
            let wrong: Vec<&String> = made
                .choices
                .iter()
                .filter(|c| !made.right.contains(c))
                .collect();
            for (i, w) in wrong.iter().enumerate() {
                for spoken in asked.languages.iter().chain(&asked.languages_heard) {
                    assert!(*w != spoken && !alike(w, spoken), "{who}: {w}");
                }
                assert!(wrong[i + 1..].iter().all(|o| !alike(w, o)), "{who}: {w}");
            }
        }
    }
    assert!(asked_about > 225, "only {asked_about} countries");
}

#[test]
fn heard_languages_are_sorted_card_names_not_on_the_card() {
    let on_a_card: BTreeSet<&str> = facts()
        .values()
        .flat_map(|f| strings(&f["languages"]))
        .collect();
    for (iso, f) in facts() {
        let heard = strings(&f["languagesHeard"]);
        assert!(heard.windows(2).all(|w| w[0] < w[1]), "{iso}: {heard:?}");
        for h in &heard {
            assert!(on_a_card.contains(h), "{iso}: {h} is on no card");
            assert!(!strings(&f["languages"]).contains(h), "{iso}: {h} twice");
        }
        if f["population"].is_null() {
            assert!(strings(&f["languages"]).is_empty(), "{iso}");
            assert!(heard.is_empty(), "{iso}");
        }
    }
}

#[test]
fn card_languages_go_by_the_names_the_build_gives_them() {
    let cards: BTreeSet<&str> = facts()
        .values()
        .flat_map(|f| strings(&f["languages"]))
        .collect();
    // Run the build's own map over them: none may be a source name.
    let out = Command::new("python3")
        .args(["-I", "-c"])
        .arg(
            "import runpy, sys\n\
             name = runpy.run_path(sys.argv[1])['language_name']\n\
             print([l for l in sys.argv[2:] if name(l) != l])",
        )
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../tools/build-countries.py"
        ))
        .args(&cards)
        .output()
        .expect("python3 runs");
    assert!(out.status.success(), "{out:?}");
    assert_eq!(String::from_utf8_lossy(&out.stdout).trim(), "[]");
}

/// The card, and the usual wrong buttons: those in more than a tenth of
/// many sittings. A neighbour's turns up in about a quarter of them; any one
/// far language, of dozens, in a few in a hundred.
fn offered(iso: &str) -> (Vec<&'static str>, Vec<String>) {
    let (countries, _) = choice_countries();
    let asked = countries.iter().find(|c| c.iso2 == iso).unwrap();
    let mut wrong = BTreeMap::new();
    let mut right = BTreeSet::new();
    for seed in 0..200 {
        let made = language_question(asked, seed);
        right.extend(made.right.clone());
        for c in made.choices.into_iter().filter(|c| !made.right.contains(c)) {
            *wrong.entry(c).or_insert(0) += 1;
        }
    }
    let card = strings(&facts()[iso]["languages"]);
    let card_set: BTreeSet<String> = card.iter().map(|s| s.to_string()).collect();
    assert_eq!(right, card_set, "{iso}: every card language turns up");
    wrong.retain(|_, sittings| *sittings > 20);
    (card, wrong.into_keys().collect())
}

#[test]
fn language_questions_for_tricky_countries_are_pinned() {
    for (iso, card, wrong) in PINNED {
        let got = offered(iso);
        assert_eq!(got.0, card.split(", ").collect::<Vec<_>>(), "{iso}");
        assert_eq!(got.1.join(", "), wrong, "{iso}");
    }
}

/// ISO code, card, usual wrong answers.
const PINNED: [(&str, &str, &str); 13] = [
    (
        "AD",
        "Catalan",
        "Arabic, Croatian, Czech, Dutch, German, Italian, Luxembourgish, Slovene",
    ),
    (
        "BZ",
        "English, Spanish, Belizean Creole",
        "Arabic, French, Haitian Creole, Italian, Japanese, Portuguese, Russian",
    ),
    (
        "IL",
        "Hebrew, Arabic",
        "Albanian, Armenian, Azerbaijani, Bulgarian, Greek, Maltese, Turkish",
    ),
    (
        "RS",
        "Serbian",
        "Czech, German, Greek, Italian, Lithuanian, Polish, Slovene, Ukrainian",
    ),
    (
        "AF",
        "Dari, Pashto",
        "Armenian, Azerbaijani, Dzongkha, Georgian, Kazakh, Kyrgyz, Nepali",
    ),
    (
        "MD",
        "Romanian",
        "Albanian, German, Greek, Hungarian, Lithuanian, Polish, Serbian, Slovak",
    ),
    (
        "IN",
        "Hindi, English, Bengali",
        "Arabic, Burmese, German, Kyrgyz, Portuguese, Turkmen, Uzbek",
    ),
    (
        "PE",
        "Spanish, Quechua, Aymara",
        "Arabic, Chinese, French, German, Italian, Japanese, Portuguese",
    ),
    (
        "EG",
        "Arabic",
        "Albanian, Armenian, Bulgarian, Georgian, Greek, Hebrew, Maltese, Turkish",
    ),
    (
        "BW",
        "Setswana, English",
        "Bemba, Chichewa, Comorian, French, Malagasy, Oshiwambo, Portuguese",
    ),
    (
        "NL",
        "Dutch",
        "Catalan, Czech, Danish, Italian, Luxembourgish, Norwegian, Slovak, Slovene",
    ),
    (
        "FI",
        "Finnish, Swedish",
        "Czech, Hungarian, Latvian, Lithuanian, Polish, Slovak, Ukrainian",
    ),
    (
        "MX",
        "Spanish, Nahuatl, Maya",
        "Chinese, French, German, Haitian Creole, Italian, Japanese, Portuguese",
    ),
];

// Four buttons over the real data: two neighbours and one from far off. The
// area and what's safe to offer are worked out here again, not asked of the
// code that made the buttons.

fn distance(a: &ChoiceCountry, b: &ChoiceCountry) -> f64 {
    let width = choice_countries().1;
    let dx = (a.anchor_x - b.anchor_x).abs();
    (dx.min(width - dx)).hypot(a.anchor_y - b.anchor_y)
}

/// The other independent countries, nearest first (sorted once for each
/// country: these tests ask thousands of questions).
fn independents(asked: &ChoiceCountry) -> &'static [&'static ChoiceCountry] {
    static SORTED: OnceLock<HashMap<u32, Vec<&ChoiceCountry>>> = OnceLock::new();
    let sorted = SORTED.get_or_init(|| {
        let countries = &choice_countries().0;
        let others = |asked: &ChoiceCountry| {
            let mut all: Vec<&ChoiceCountry> = countries
                .iter()
                .filter(|c| c.independent && c.index != asked.index)
                .collect();
            all.sort_by(|a, b| distance(a, asked).total_cmp(&distance(b, asked)));
            all
        };
        countries.iter().map(|c| (c.index, others(c))).collect()
    });
    &sorted[&asked.index]
}

/// How far the asked country's area reaches.
fn reach(asked: &ChoiceCountry) -> f64 {
    let eighth = distance(independents(asked)[7], asked);
    (0.15 * choice_countries().1).max(1.5 * eighth)
}

fn words(name: &str) -> Vec<String> {
    name.to_lowercase()
        .split(|c: char| !c.is_alphabetic())
        .filter(|w| w.chars().count() >= 4 && *w != "city")
        .map(String::from)
        .collect()
}

/// What a country's button would say, if it may be offered about `asked`.
fn answer_of(kind: AskedAbout, asked: &ChoiceCountry, c: &ChoiceCountry) -> Option<String> {
    match kind {
        AskedAbout::Name => Some(c.name.clone()),
        AskedAbout::Flag => (c.has_flag && !flag_look_alikes(asked.iso2.clone()).contains(&c.iso2))
            .then(|| c.code.clone()),
        AskedAbout::Capital => {
            let own: Vec<String> = asked.capitals.iter().flat_map(|c| words(c)).collect();
            let capital = c.capitals.first()?;
            (!asked.capitals.contains(capital) && words(capital).iter().all(|w| !own.contains(w)))
                .then(|| capital.clone())
        }
        AskedAbout::Language => None,
    }
}

fn spoken(c: &ChoiceCountry) -> impl Iterator<Item = &String> {
    c.languages.iter().chain(&c.languages_heard)
}

/// Languages that may be the pick from far away.
fn far_languages(asked: &ChoiceCountry) -> BTreeSet<&'static str> {
    let reach = reach(asked);
    let (inside, beyond): (Vec<_>, Vec<_>) = independents(asked)
        .iter()
        .copied()
        .partition(|c| distance(c, asked) <= reach);
    let at_home: Vec<&String> = spoken(asked)
        .chain(inside.iter().flat_map(|c| &c.languages))
        .collect();
    beyond
        .into_iter()
        .filter_map(|c| c.languages.first().map(String::as_str))
        .filter(|l| !at_home.iter().any(|h| h.as_str() == *l || alike(h, l)))
        .collect()
}

/// The first eight of the usual order: the other card languages (one of
/// them), then neighbours' main languages, well-known ones and farther ones.
fn language_pool(asked: &ChoiceCountry, offered: &[String]) -> Vec<String> {
    let reach = 0.075 * choice_countries().1;
    let (close, farther): (Vec<_>, Vec<_>) = independents(asked)
        .iter()
        .copied()
        .partition(|c| distance(c, asked) <= reach);
    let main = |list: Vec<&ChoiceCountry>| -> Vec<String> {
        list.iter()
            .filter_map(|c| c.languages.first().cloned())
            .collect()
    };
    let well_known = [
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
    // Which second right one the seed picked shows on the button, if drawn.
    let second = asked.languages.len() > 1;
    let mut pool: Vec<String> = Vec::new();
    for l in main(close)
        .into_iter()
        .chain(well_known.map(String::from))
        .chain(main(farther))
    {
        if !spoken(asked).chain(&pool).any(|s| *s == l || alike(s, &l)) {
            pool.push(l);
        }
    }
    pool.truncate(if second { 7 } else { 8 });
    pool.extend(
        offered
            .iter()
            .filter(|o| asked.languages[1..].contains(o))
            .cloned(),
    );
    pool
}

const KINDS: [AskedAbout; 4] = [
    AskedAbout::Name,
    AskedAbout::Capital,
    AskedAbout::Language,
    AskedAbout::Flag,
];

/// Every question there can be, with its country.
fn every_question() -> impl Iterator<Item = (AskedAbout, &'static ChoiceCountry)> {
    choice_countries().0.iter().flat_map(|c| {
        askable_kinds(KINDS.to_vec(), c.clone())
            .into_iter()
            .map(move |kind| (kind, c))
    })
}

/// Checks one question's buttons; `excluding` as the app passes it.
fn check(kind: AskedAbout, asked: &ChoiceCountry, excluding: &[u32], seed: u64) {
    let (countries, width) = choice_countries();
    let made = question_choices(
        kind,
        asked.clone(),
        countries.clone(),
        excluding.to_vec(),
        *width,
        seed,
    );
    let who = format!("{kind:?} {} seed {seed}: {:?}", asked.iso2, made.choices);
    let distinct: BTreeSet<&String> = made.choices.iter().collect();
    assert_eq!(distinct.len(), made.choices.len(), "{who}");
    let wrong: Vec<&String> = made
        .choices
        .iter()
        .filter(|c| !made.right.contains(c))
        .collect();
    let reach = reach(asked);

    if kind == AskedAbout::Language {
        assert_eq!(made.choices.len(), 4, "{who}");
        assert!(made.choices.contains(&asked.languages[0]), "{who}");
        assert!(wrong.len() >= 2, "{who}");
        let far = far_languages(asked);
        assert!(!far.is_empty(), "{who}");
        // One wrong button is a far language (and so safe); any other is
        // from the usual pool.
        let pool = language_pool(asked, &made.choices);
        let picked_far = wrong.iter().any(|pick| {
            far.contains(pick.as_str()) && wrong.iter().all(|w| w == pick || pool.contains(w))
        });
        assert!(picked_far, "{who}: pool {pool:?}");
        for (i, w) in wrong.iter().enumerate() {
            assert!(!spoken(asked).any(|s| s == *w || alike(s, w)), "{who}: {w}");
            assert!(wrong[i + 1..].iter().all(|o| !alike(w, o)), "{who}: {w}");
        }
        return;
    }

    // Each usable answer and whose it is: the nearest country giving it.
    let mut seen = BTreeSet::new();
    let mut usable: Vec<(String, &ChoiceCountry)> = independents(asked)
        .iter()
        .copied()
        .filter_map(|c| Some((answer_of(kind, asked, c)?, c)))
        .collect();
    usable.retain(|(a, _)| *a != made.correct && seen.insert(a.clone()));
    // The neighbours are the first eight, answered or not.
    let pool: Vec<String> = usable.iter().take(8).map(|(a, _)| a.clone()).collect();
    usable.retain(|(_, c)| !excluding.contains(&c.index));
    assert_eq!(made.choices.len(), 4.min(1 + usable.len()), "{who}");
    let owner = |answer: &String| usable.iter().find(|(a, _)| a == answer).map(|(_, c)| *c);
    let offered: Vec<&ChoiceCountry> = wrong
        .iter()
        .map(|w| owner(w).unwrap_or_else(|| panic!("{who}: {w} isn't safe to offer")))
        .collect();
    for o in &made.owners {
        let expected = if o.answer == made.correct {
            asked.index
        } else {
            owner(&o.answer).unwrap().index
        };
        assert_eq!(o.country_index, expected, "{who}");
    }
    let beyond = |c: &ChoiceCountry| distance(c, asked) > reach;
    let far = offered.iter().filter(|c| beyond(c)).count();
    if usable.iter().any(|(_, c)| beyond(c)) {
        assert!(far >= 1, "{who}: nothing from far off");
    }
    if excluding.is_empty() {
        assert_eq!(far, 1, "{who}");
    }
    // All but one far one are neighbours, until those are used up.
    let strangers = wrong.iter().filter(|w| !pool.contains(w)).count();
    let waiting = |(a, c): &&(String, &ChoiceCountry)| {
        let alike = flag_look_alikes(c.iso2.clone());
        let beside_alike = offered.iter().any(|o| alike.contains(&o.iso2));
        pool.contains(a) && !wrong.contains(&a) && !(kind == AskedAbout::Flag && beside_alike)
    };
    if strangers > 1 {
        let left = usable.iter().find(waiting);
        assert!(left.is_none(), "{who}: {left:?} was nearer");
    }
    if kind == AskedAbout::Flag {
        for (i, a) in offered.iter().enumerate() {
            for b in &offered[i + 1..] {
                assert!(!flag_look_alikes(a.iso2.clone()).contains(&b.iso2), "{who}");
            }
        }
    }
}

#[test]
fn every_question_has_two_neighbours_and_one_from_far_off() {
    let mut asked = 0;
    for (kind, country) in every_question() {
        asked += 1;
        for seed in 0..6 {
            check(kind, country, &[], seed);
        }
    }
    assert!(asked > 900, "only {asked} questions");
}

#[test]
fn buttons_stay_safe_whatever_has_been_answered() {
    let (countries, _) = choice_countries();
    for (kind, country) in every_question() {
        for seed in 0..3u64 {
            // Every other, every third… country already answered, and the
            // near ones all at once.
            let step = seed as usize + 2;
            let some: Vec<u32> = countries
                .iter()
                .map(|c| c.index)
                .skip(seed as usize)
                .step_by(step)
                .collect();
            check(kind, country, &some, seed);
            let near: Vec<u32> = independents(country)
                .iter()
                .take(12 + step)
                .map(|c| c.index)
                .collect();
            check(kind, country, &near, seed);
        }
    }
}

/// A sitting: the countries get answered one after another, and a question
/// left open keeps every button whose own country isn't one of them.
#[test]
fn an_open_question_keeps_its_buttons_through_a_sitting() {
    let (countries, width) = choice_countries();
    for (seed, iso) in ["FR", "GW", "FJ", "BB", "RO", "TO"].into_iter().enumerate() {
        let asked = countries.iter().find(|c| c.iso2 == iso).unwrap();
        for kind in [AskedAbout::Name, AskedAbout::Capital, AskedAbout::Flag] {
            let buttons = |answered: &[u32]| {
                let (asked, answered) = (asked.clone(), answered.to_vec());
                question_choices(
                    kind,
                    asked,
                    countries.clone(),
                    answered,
                    *width,
                    seed as u64,
                )
            };
            let mut answered = Vec::new();
            let mut before = buttons(&answered);
            // Nearest first, the hardest order: it empties the pool.
            for gone in independents(asked).iter().take(40) {
                answered.push(gone.index);
                let after = buttons(&answered);
                if !before.owners.iter().any(|o| o.country_index == gone.index) {
                    assert_eq!(after, before, "{kind:?} {iso} once {} is done", gone.iso2);
                }
                before = after;
            }
        }
    }
}

#[test]
fn the_far_pick_and_the_right_answer_can_be_anywhere() {
    let (countries, width) = choice_countries();
    let asked = countries.iter().find(|c| c.iso2 == "TD").unwrap();
    let reach = reach(asked);
    for kind in KINDS {
        let mut far = [0u32; 4];
        let mut right = [0u32; 4];
        let far_languages = far_languages(asked);
        for seed in 0..1_000 {
            let made =
                question_choices(kind, asked.clone(), countries.clone(), vec![], *width, seed);
            let slot = made
                .choices
                .iter()
                .position(|c| *c == made.correct)
                .unwrap();
            right[slot] += 1;
            // A language's far pick can't be told from a well-known one, so
            // only names, capitals and flags count it.
            if kind != AskedAbout::Language {
                let owner = |answer: &String| {
                    let o = made.owners.iter().find(|o| o.answer == *answer).unwrap();
                    countries
                        .iter()
                        .find(|c| c.index == o.country_index)
                        .unwrap()
                };
                let slot = made
                    .choices
                    .iter()
                    .position(|c| distance(owner(c), asked) > reach)
                    .unwrap();
                far[slot] += 1;
            } else if let Some(slot) = made
                .choices
                .iter()
                .position(|c| far_languages.contains(c.as_str()))
            {
                far[slot] += 1;
            }
        }
        // 250 each if even; the seeds are fixed, so this can't flake.
        for count in right.into_iter().chain(far) {
            assert!(
                (180..320).contains(&count),
                "{kind:?}: far {far:?}, right {right:?}"
            );
        }
    }
}
