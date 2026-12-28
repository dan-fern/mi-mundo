//! The personal board (requirements §3.6): a kid's own points, streak,
//! strongest countries and continents, and what they got better at over
//! the last 30 days. Not a competition: it only ever sees one kid's answers.
//!
//! Owner's decisions (Dec 2026):
//! - **Strength** is first-sitting accuracy: only answers from the first
//!   sitting each time a quiz comes up (attempt 1), since a retake comes
//!   straight after the first try. A "so close" flag counts by its share
//!   (¾ or ½ of a right answer), as for the end screen's stars and by the
//!   same code (`Share` in [`crate::quiz`]): Swift passes each answer's
//!   credit (a parent's verdict included), and its points.
//! - A country ranks after [`COUNTRY_MIN_ANSWERS`] such answers, a
//!   continent after [`CONTINENT_MIN_ANSWERS`] from at least
//!   [`CONTINENT_MIN_COUNTRIES`] countries. The board shows the top
//!   [`TOP_COUNTRIES`] and [`TOP_CONTINENTS`], each as 1–3 stars
//!   ([`crate::quiz::credit_stars`]), and only places with something right
//!   or nearly.
//! - **Most improved** compares first tries in the last
//!   [`IMPROVEMENT_WINDOW_DAYS`] game days with the same length before
//!   that, needing [`IMPROVEMENT_MIN_ANSWERS`] answers in each. For each
//!   level (area, continent, country) it names the biggest gain, and only
//!   one the kid can see: more stars than before.
//! - **Points** are everything ever earned (not the shop balance), plus
//!   what the last 7 game days earned.
//! - The **streak** forgives rest days ([`crate::attendance::day_streak`]).
//!
//! Swift fetches the kid's answers and visits from SwiftData, passes them
//! here as plain records, and lays out what comes back.

use std::cmp::Ordering;
use std::collections::{BTreeMap, BTreeSet};
use std::ops::RangeInclusive;

use crate::attendance::{AttendanceSummary, attendance_summary, best_day_streak};
use crate::days::game_day;
use crate::quiz::Share;
use crate::rewards::earned_total;

/// First-sitting answers a country needs before it can rank.
pub const COUNTRY_MIN_ANSWERS: u32 = 3;
/// First-sitting answers a continent needs before it can rank...
pub const CONTINENT_MIN_ANSWERS: u32 = 6;
/// ...and how many different countries they must come from.
pub const CONTINENT_MIN_COUNTRIES: usize = 2;
/// How many strongest countries the board shows.
pub const TOP_COUNTRIES: usize = 5;
/// How many strongest continents the board shows.
pub const TOP_CONTINENTS: usize = 3;
/// Length of each "most improved" window, in game days.
pub const IMPROVEMENT_WINDOW_DAYS: i32 = 30;
/// First tries needed in each window before a place can count as improved.
pub const IMPROVEMENT_MIN_ANSWERS: u32 = 3;
/// "+N this week": today and the 6 game days before it.
pub const WEEK_DAYS: i32 = 7;

/// One answer of the kid's, as Swift reads it from SwiftData.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BoardAnswer {
    /// The country asked about (its id in the map data).
    pub country_id: String,
    /// The quiz-sized area it's in ("Balkans"), or empty if unknown.
    pub area: String,
    /// Its continent ("Europe"), or empty if unknown.
    pub continent: String,
    /// The share of a right answer it was, in percent: 100 right, 75 or 50
    /// for a nearly right drawing, 0 wrong (a parent's verdict included).
    pub credit_percent: u32,
    /// Which sitting of the quiz this was, counted from 1 each time the
    /// quiz comes up.
    pub attempt_number: u32,
    /// Points it was awarded (a negative value, only in damaged data,
    /// counts as 0).
    pub points: i64,
    /// When it was answered, in Unix seconds.
    pub answered_at: i64,
}

/// How strong the kid is at one place.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BoardStrength {
    /// The country id or the continent name.
    pub key: String,
    /// 1–3 ([`crate::quiz::credit_stars`]).
    pub stars: u32,
    /// First-sitting answers that were fully right, and how many there were.
    pub right: u32,
    pub answered: u32,
}

/// What a "most improved" names.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum BoardLevel {
    /// A quiz-sized area, like "Balkans".
    Area,
    Continent,
    Country,
}

/// A place the kid got better at: stars before and after.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BoardImprovement {
    pub level: BoardLevel,
    /// The area or continent name, or the country id.
    pub key: String,
    /// Stars from first tries in the 30 game days before the last 30
    /// (0–2, since it went up).
    pub stars_before: u32,
    /// Stars from first tries in the last 30 game days (1–3).
    pub stars_after: u32,
}

/// The day streak, by the forgiving rule.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, uniffi::Record)]
pub struct BoardStreak {
    /// Days played in the current streak (0 when there's none).
    pub now: u32,
    /// The longest streak ever (at least `now`).
    pub best: u32,
}

/// Everything on one kid's personal board, from one call.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PersonalBoard {
    /// Every point the kid's answers ever earned (not the shop balance).
    pub points_ever: i64,
    /// What answers in the last 7 game days earned.
    pub points_this_week: i64,
    pub streak: BoardStreak,
    /// The attendance gauge and days played this week, as in the top bar.
    pub attendance: AttendanceSummary,
    /// Strongest first, at most [`TOP_COUNTRIES`]. Empty until a country
    /// has enough answers (Swift shows a friendly placeholder then).
    pub strongest_countries: Vec<BoardStrength>,
    /// Strongest first, at most [`TOP_CONTINENTS`].
    pub strongest_continents: Vec<BoardStrength>,
    /// At most one per level, in the order area, continent, country.
    /// Empty when nothing got better (the tile is hidden).
    pub most_improved: Vec<BoardImprovement>,
    /// Whether the kid has answered anything at all, for the empty board.
    pub has_answers: bool,
}

/// A kid's personal board, from their answers and the game days they
/// played (`visit_days`), as of game day `today`.
#[uniffi::export]
pub fn personal_board(
    answers: Vec<BoardAnswer>,
    visit_days: Vec<i32>,
    today: i32,
) -> PersonalBoard {
    let week = (i64::from(today) - i64::from(WEEK_DAYS) + 1)..=i64::from(today);
    let points_ever = earned_total(answers.iter().map(|a| a.points));
    let points_this_week = earned_total(
        answers
            .iter()
            .filter(|a| week.contains(&i64::from(game_day(a.answered_at))))
            .map(|a| a.points),
    );

    let attendance = attendance_summary(visit_days.clone(), today);
    let first_tries: Vec<FirstTry> = answers
        .iter()
        .filter(|a| a.attempt_number == 1)
        .map(FirstTry::from)
        .collect();

    PersonalBoard {
        points_ever,
        points_this_week,
        streak: BoardStreak {
            now: attendance.streak,
            best: best_day_streak(visit_days, today),
        },
        attendance,
        strongest_countries: strongest_countries(&first_tries),
        strongest_continents: strongest_continents(&first_tries),
        most_improved: most_improved(&first_tries, today),
        has_answers: !answers.is_empty(),
    }
}

/// A first-sitting answer, reduced to what the stats need.
struct FirstTry<'a> {
    country: &'a str,
    area: &'a str,
    continent: &'a str,
    credit: u32,
    day: i32,
}

impl<'a> FirstTry<'a> {
    /// Where this answer belongs at a level: its area, continent or country.
    fn key(&self, level: BoardLevel) -> &'a str {
        match level {
            BoardLevel::Area => self.area,
            BoardLevel::Continent => self.continent,
            BoardLevel::Country => self.country,
        }
    }
}

impl<'a> From<&'a BoardAnswer> for FirstTry<'a> {
    fn from(answer: &'a BoardAnswer) -> Self {
        FirstTry {
            country: &answer.country_id,
            area: &answer.area,
            continent: &answer.continent,
            credit: answer.credit_percent,
            day: game_day(answer.answered_at),
        }
    }
}

/// How one place's answers went.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
struct Tally {
    /// Fully right answers.
    right: u32,
    share: Share,
}

impl Tally {
    fn add(&mut self, credit_percent: u32) {
        self.share.add(credit_percent);
        if credit_percent >= 100 {
            self.right = self.right.saturating_add(1);
        }
    }

    fn answered(self) -> u32 {
        self.share.answered
    }

    fn stars(self) -> u32 {
        self.share.stars()
    }

    /// Compares accuracy exactly (no floating point): credit/answered.
    fn cmp_accuracy(self, other: Tally) -> Ordering {
        (u128::from(self.share.credit) * u128::from(other.answered()))
            .cmp(&(u128::from(other.share.credit) * u128::from(self.answered())))
    }
}

/// Tallies first tries by a key, skipping empty keys (unknown area or
/// continent).
fn tally_by<'a>(
    first_tries: impl Iterator<Item = &'a FirstTry<'a>>,
    key: impl Fn(&FirstTry<'a>) -> &'a str,
) -> BTreeMap<&'a str, Tally> {
    let mut tallies: BTreeMap<&str, Tally> = BTreeMap::new();
    for first_try in first_tries {
        let k = key(first_try);
        if !k.is_empty() {
            tallies.entry(k).or_default().add(first_try.credit);
        }
    }
    tallies
}

/// The strongest places: best accuracy first, then more answers (a 6 of 6
/// beats a 3 of 3), then by key so the order is stable. Places with
/// nothing right, or nearly, are left out: a kid's "best" should be something
/// they know.
fn ranked(tallies: BTreeMap<&str, Tally>, top: usize) -> Vec<BoardStrength> {
    let mut places: Vec<(&str, Tally)> = tallies
        .into_iter()
        .filter(|(_, t)| t.share.credit > 0)
        .collect();
    places.sort_by(|(ka, a), (kb, b)| {
        b.cmp_accuracy(*a)
            .then(b.answered().cmp(&a.answered()))
            .then(ka.cmp(kb))
    });
    places
        .into_iter()
        .take(top)
        .map(|(key, tally)| BoardStrength {
            key: key.to_string(),
            stars: tally.stars(),
            right: tally.right,
            answered: tally.answered(),
        })
        .collect()
}

fn strongest_countries(first_tries: &[FirstTry]) -> Vec<BoardStrength> {
    let mut tallies = tally_by(first_tries.iter(), |f| f.key(BoardLevel::Country));
    tallies.retain(|_, t| t.answered() >= COUNTRY_MIN_ANSWERS);
    ranked(tallies, TOP_COUNTRIES)
}

fn strongest_continents(first_tries: &[FirstTry]) -> Vec<BoardStrength> {
    let mut countries: BTreeMap<&str, BTreeSet<&str>> = BTreeMap::new();
    let known = |f: &&FirstTry| !f.continent.is_empty() && !f.country.is_empty();
    for f in first_tries.iter().filter(known) {
        countries.entry(f.continent).or_default().insert(f.country);
    }
    let mut tallies = tally_by(first_tries.iter(), |f| f.key(BoardLevel::Continent));
    tallies.retain(|continent, t| {
        t.answered() >= CONTINENT_MIN_ANSWERS
            && countries.get(continent).map_or(0, BTreeSet::len) >= CONTINENT_MIN_COUNTRIES
    });
    ranked(tallies, TOP_CONTINENTS)
}

/// For each level, the place whose stars went up most between the 30 game
/// days before the last 30 and the last 30. Ties go to the bigger gain in
/// accuracy, then the place with more answers in the last 30 days, then
/// the alphabetically first key.
fn most_improved(first_tries: &[FirstTry], today: i32) -> Vec<BoardImprovement> {
    let today = i64::from(today);
    let window = i64::from(IMPROVEMENT_WINDOW_DAYS);
    let recent = (today - window + 1)..=today;
    let before = (today - 2 * window + 1)..=(today - window);

    [BoardLevel::Area, BoardLevel::Continent, BoardLevel::Country]
        .into_iter()
        .filter_map(|level| {
            let earlier = tally_in(first_tries, &before, level);
            tally_in(first_tries, &recent, level)
                .into_iter()
                .filter_map(|(key, after)| {
                    let gain = Gain {
                        key,
                        before: *earlier.get(key)?,
                        after,
                    };
                    gain.counts().then_some(gain)
                })
                .max_by(Gain::cmp_size)
                .map(|gain| BoardImprovement {
                    level,
                    key: gain.key.to_string(),
                    stars_before: gain.before.stars(),
                    stars_after: gain.after.stars(),
                })
        })
        .collect()
}

/// First tries on game days in `days`, tallied by place at `level`.
fn tally_in<'a>(
    first_tries: &'a [FirstTry<'a>],
    days: &RangeInclusive<i64>,
    level: BoardLevel,
) -> BTreeMap<&'a str, Tally> {
    tally_by(
        first_tries
            .iter()
            .filter(|f| days.contains(&i64::from(f.day))),
        |f| f.key(level),
    )
}

/// One place's first tries before and after, as a candidate for "most
/// improved".
struct Gain<'a> {
    key: &'a str,
    before: Tally,
    after: Tally,
}

impl Gain<'_> {
    /// Enough answers in both windows, and more stars than before.
    fn counts(&self) -> bool {
        self.before.answered() >= IMPROVEMENT_MIN_ANSWERS
            && self.after.answered() >= IMPROVEMENT_MIN_ANSWERS
            && self.after.stars() > self.before.stars()
    }

    /// Which gain is bigger (see [`most_improved`] for the tie-breaks).
    fn cmp_size(&self, other: &Self) -> Ordering {
        let stars_up = |g: &Gain| g.after.stars() - g.before.stars();
        stars_up(self)
            .cmp(&stars_up(other))
            .then_with(|| accuracy_gain_cmp((self.before, self.after), (other.before, other.after)))
            .then(self.after.answered().cmp(&other.after.answered()))
            // Reversed, so that the alphabetically first key is the bigger.
            .then(other.key.cmp(self.key))
    }
}

/// Compares two accuracy gains (after − before) exactly, as fractions.
fn accuracy_gain_cmp(x: (Tally, Tally), y: (Tally, Tally)) -> Ordering {
    // gain = c_a/n_a − c_b/n_b = (c_a·n_b − c_b·n_a) / (n_a·n_b)
    let gain = |(before, after): (Tally, Tally)| {
        let num = i128::from(after.share.credit) * i128::from(before.answered())
            - i128::from(before.share.credit) * i128::from(after.answered());
        let den = i128::from(after.answered()) * i128::from(before.answered());
        (num, den.max(1))
    };
    let (nx, dx) = gain(x);
    let (ny, dy) = gain(y);
    (nx * dy).cmp(&(ny * dx))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::quiz::{credit_stars, quiz_stars};
    use chrono::{Days, NaiveDate, TimeZone};
    use chrono_tz::America::New_York;
    use proptest::prelude::*;

    /// Noon US Eastern on 2026-12-21, game day 20_808 (checked below).
    const NOON_TODAY: i64 = 1_797_872_400;

    fn today() -> i32 {
        game_day(NOON_TODAY)
    }

    /// An answer `days_ago` game days before today, at noon Eastern.
    fn answer(country: &str, right: bool, days_ago: i64) -> BoardAnswer {
        BoardAnswer {
            country_id: country.into(),
            area: area_of(country).into(),
            continent: continent_of(country).into(),
            credit_percent: if right { 100 } else { 0 },
            attempt_number: 1,
            points: if right { 10 } else { 0 },
            answered_at: NOON_TODAY - days_ago * 86_400,
        }
    }

    fn area_of(country: &str) -> &'static str {
        match country {
            "FR" | "DE" | "BE" => "Western Europe",
            "ES" | "PT" | "IT" => "Southern Europe",
            "NG" | "GH" => "West Africa",
            "KE" | "TZ" => "East Africa",
            "JP" | "KR" => "East Asia",
            _ => "",
        }
    }

    fn continent_of(country: &str) -> &'static str {
        match country {
            "FR" | "DE" | "BE" | "ES" | "PT" | "IT" => "Europe",
            "NG" | "GH" | "KE" | "TZ" => "Africa",
            "JP" | "KR" => "Asia",
            _ => "",
        }
    }

    /// `right` right and `wrong` wrong first tries for a country, all
    /// `days_ago`.
    fn many(country: &str, right: u32, wrong: u32, days_ago: i64) -> Vec<BoardAnswer> {
        (0..right)
            .map(|_| answer(country, true, days_ago))
            .chain((0..wrong).map(|_| answer(country, false, days_ago)))
            .collect()
    }

    fn board(answers: Vec<BoardAnswer>) -> PersonalBoard {
        personal_board(answers, vec![], today())
    }

    fn keys(strengths: &[BoardStrength]) -> Vec<&str> {
        strengths.iter().map(|s| s.key.as_str()).collect()
    }

    #[test]
    fn the_test_clock_is_noon_on_the_right_day() {
        let noon = New_York
            .with_ymd_and_hms(2026, 12, 21, 12, 0, 0)
            .single()
            .unwrap();
        assert_eq!(noon.timestamp(), NOON_TODAY);
        assert_eq!(crate::days::game_day_label(today()), "2026-12-21");
    }

    #[test]
    fn a_new_kid_has_an_empty_board() {
        let b = board(vec![]);
        assert_eq!(
            b,
            PersonalBoard {
                points_ever: 0,
                points_this_week: 0,
                streak: BoardStreak::default(),
                attendance: attendance_summary(vec![], today()),
                strongest_countries: vec![],
                strongest_continents: vec![],
                most_improved: vec![],
                has_answers: false,
            }
        );
    }

    #[test]
    fn one_answer_counts_points_but_ranks_nothing() {
        let b = board(vec![answer("FR", true, 0)]);
        assert!(b.has_answers);
        assert_eq!((b.points_ever, b.points_this_week), (10, 10));
        assert!(b.strongest_countries.is_empty());
        assert!(b.strongest_continents.is_empty());
        assert!(b.most_improved.is_empty());
    }

    #[test]
    fn points_ever_counts_retakes_and_this_week_only_the_last_seven_days() {
        let mut answers = vec![
            answer("FR", true, 0),
            answer("FR", true, 6),
            answer("FR", true, 7),
        ];
        answers.push(BoardAnswer {
            attempt_number: 2,
            ..answer("DE", true, 1)
        });
        answers.push(BoardAnswer {
            points: -50,
            ..answer("DE", false, 0)
        });
        let b = board(answers);
        assert_eq!(b.points_ever, 40);
        assert_eq!(b.points_this_week, 30);
    }

    #[test]
    fn a_country_needs_three_first_tries_to_rank() {
        let b = board(many("FR", 2, 0, 1));
        assert!(b.strongest_countries.is_empty());
        let b = board(many("FR", 3, 0, 1));
        assert_eq!(
            b.strongest_countries,
            vec![BoardStrength {
                key: "FR".into(),
                stars: 3,
                right: 3,
                answered: 3
            }]
        );
    }

    #[test]
    fn retakes_do_not_count_towards_strength() {
        let mut answers = many("FR", 1, 2, 1);
        answers.extend((0..5).map(|_| BoardAnswer {
            attempt_number: 2,
            ..answer("FR", true, 1)
        }));
        let b = board(answers);
        assert_eq!(b.strongest_countries[0].right, 1);
        assert_eq!(b.strongest_countries[0].answered, 3);
        assert_eq!(b.strongest_countries[0].stars, 1);
    }

    #[test]
    fn a_nearly_right_flag_counts_by_its_share_but_not_as_right() {
        let mut answers = many("FR", 2, 0, 1);
        answers.push(BoardAnswer {
            credit_percent: 50,
            points: 7,
            ..answer("FR", false, 1)
        });
        let b = board(answers.clone());
        assert_eq!(b.strongest_countries[0].right, 2);
        assert_eq!(b.strongest_countries[0].stars, 2);
        assert_eq!(b.points_ever, 27);
        // A mirror image's ¾ makes 91.7%.
        answers[2].credit_percent = 75;
        assert_eq!(board(answers.clone()).strongest_countries[0].stars, 3);
        answers[2].credit_percent = 0;
        assert_eq!(board(answers).strongest_countries[0].stars, 2);
    }

    #[test]
    fn countries_rank_by_accuracy_then_answers_then_id() {
        let mut answers = Vec::new();
        answers.extend(many("FR", 3, 0, 1)); // 100%, 3
        answers.extend(many("DE", 6, 0, 1)); // 100%, 6
        answers.extend(many("BE", 3, 0, 1)); // 100%, 3 (BE before FR)
        answers.extend(many("ES", 2, 1, 1)); // 67%
        answers.extend(many("PT", 3, 1, 1)); // 75%
        answers.extend(many("IT", 1, 3, 1)); // 25%: sixth, left out
        answers.extend(many("NG", 0, 4, 1)); // nothing right: left out
        let b = board(answers);
        assert_eq!(
            keys(&b.strongest_countries),
            vec!["DE", "BE", "FR", "PT", "ES"]
        );
    }

    #[test]
    fn nothing_right_ranks_nowhere() {
        let mut answers = many("FR", 0, 5, 1);
        answers.extend(many("DE", 0, 5, 1));
        let b = board(answers);
        assert!(b.strongest_countries.is_empty());
        assert!(b.strongest_continents.is_empty());
    }

    #[test]
    fn a_continent_needs_six_answers_from_two_countries() {
        // Six from one country isn't enough.
        let b = board(many("FR", 6, 0, 1));
        assert!(b.strongest_continents.is_empty());
        // Five from two isn't either.
        let mut answers = many("FR", 3, 0, 1);
        answers.extend(many("DE", 2, 0, 1));
        assert!(board(answers.clone()).strongest_continents.is_empty());
        answers.extend(many("DE", 0, 1, 1));
        assert_eq!(
            board(answers).strongest_continents,
            vec![BoardStrength {
                key: "Europe".into(),
                stars: 2,
                right: 5,
                answered: 6
            }]
        );
    }

    #[test]
    fn at_most_three_continents_and_unknown_ones_are_skipped() {
        let mut answers = Vec::new();
        for (a, b) in [("FR", "DE"), ("NG", "KE"), ("JP", "KR")] {
            answers.extend(many(a, 3, 0, 1));
            answers.extend(many(b, 3, 0, 1));
        }
        answers.extend(many("XX", 3, 0, 1));
        answers.extend(many("YY", 3, 0, 1));
        let b = board(answers);
        assert_eq!(
            keys(&b.strongest_continents),
            vec!["Africa", "Asia", "Europe"]
        );
    }

    #[test]
    fn improvement_compares_the_last_30_days_with_the_30_before() {
        let mut answers = many("FR", 1, 2, 40); // 1 star before
        answers.extend(many("FR", 3, 0, 5)); // 3 stars after
        let b = board(answers);
        assert_eq!(
            b.most_improved,
            vec![
                BoardImprovement {
                    level: BoardLevel::Area,
                    key: "Western Europe".into(),
                    stars_before: 1,
                    stars_after: 3,
                },
                BoardImprovement {
                    level: BoardLevel::Continent,
                    key: "Europe".into(),
                    stars_before: 1,
                    stars_after: 3,
                },
                BoardImprovement {
                    level: BoardLevel::Country,
                    key: "FR".into(),
                    stars_before: 1,
                    stars_after: 3,
                },
            ]
        );
    }

    #[test]
    fn improvement_needs_three_answers_in_each_window() {
        let mut answers = many("FR", 0, 2, 40);
        answers.extend(many("FR", 3, 0, 5));
        assert!(board(answers).most_improved.is_empty());
        let mut answers = many("FR", 0, 3, 40);
        answers.extend(many("FR", 2, 0, 5));
        assert!(board(answers).most_improved.is_empty());
    }

    #[test]
    fn improvement_must_show_in_the_stars() {
        // 60% -> 80% is a gain, but both are 2 stars.
        let mut answers = many("FR", 3, 2, 40);
        answers.extend(many("FR", 4, 1, 5));
        assert!(board(answers).most_improved.is_empty());
        // Getting worse is never an improvement.
        let mut answers = many("FR", 3, 0, 40);
        answers.extend(many("FR", 0, 3, 5));
        assert!(board(answers).most_improved.is_empty());
    }

    #[test]
    fn improvement_ignores_retakes() {
        let mut answers = many("FR", 0, 3, 40);
        answers.extend((0..3).map(|_| BoardAnswer {
            attempt_number: 2,
            ..answer("FR", true, 5)
        }));
        assert!(board(answers).most_improved.is_empty());
    }

    #[test]
    fn the_biggest_star_gain_wins_each_level() {
        let mut answers = many("FR", 2, 1, 40); // 2 -> 3
        answers.extend(many("FR", 3, 0, 5));
        answers.extend(many("NG", 0, 3, 40)); // 0 -> 3
        answers.extend(many("NG", 3, 0, 5));
        let b = board(answers);
        let country = b
            .most_improved
            .iter()
            .find(|i| i.level == BoardLevel::Country)
            .unwrap();
        assert_eq!(
            (
                country.key.as_str(),
                country.stars_before,
                country.stars_after
            ),
            ("NG", 0, 3)
        );
        let continent = b
            .most_improved
            .iter()
            .find(|i| i.level == BoardLevel::Continent)
            .unwrap();
        assert_eq!(continent.key, "Africa");
    }

    #[test]
    fn equal_star_gains_go_to_the_bigger_accuracy_gain_then_the_first_key() {
        // Both 1 -> 3 stars; DE went from 1/4 and FR from 1/3: DE gained more.
        let mut answers = many("FR", 1, 2, 40);
        answers.extend(many("FR", 3, 0, 5));
        answers.extend(many("DE", 1, 3, 40));
        answers.extend(many("DE", 3, 0, 5));
        let b = board(answers.clone());
        let country = b
            .most_improved
            .iter()
            .find(|i| i.level == BoardLevel::Country)
            .unwrap();
        assert_eq!(country.key, "DE");
        // Exactly equal: the alphabetically first wins.
        let mut answers = many("FR", 1, 2, 40);
        answers.extend(many("FR", 3, 0, 5));
        answers.extend(many("BE", 1, 2, 40));
        answers.extend(many("BE", 3, 0, 5));
        let b = board(answers);
        let country = b
            .most_improved
            .iter()
            .find(|i| i.level == BoardLevel::Country)
            .unwrap();
        assert_eq!(country.key, "BE");
    }

    /// First tries `days_ago` for a country that earned these credits.
    fn credited(country: &str, credits: &[u32], days_ago: i64) -> Vec<BoardAnswer> {
        credits
            .iter()
            .map(|&credit_percent| BoardAnswer {
                credit_percent,
                ..answer(country, false, days_ago)
            })
            .collect()
    }

    #[test]
    fn board_stars_change_exactly_at_90_and_60_percent_with_part_credit() {
        for (credits, stars) in [
            ([100, 100, 100, 100, 50], 3),
            ([100, 100, 100, 100, 49], 2),
            ([100, 100, 50, 50, 0], 2),
            ([100, 100, 50, 49, 0], 1),
        ] {
            let b = board(credited("FR", &credits, 1));
            assert_eq!(b.strongest_countries[0].stars, stars, "{credits:?}");
        }
    }

    #[test]
    fn a_place_with_only_so_close_answers_is_listed() {
        let mut answers = credited("FR", &[50, 0, 0], 1);
        answers.extend(credited("DE", &[75, 0, 0], 1));
        let b = board(answers);
        let only_so_close = |key: &str, answered| BoardStrength {
            key: key.into(),
            stars: 1,
            right: 0,
            answered,
        };
        assert_eq!(
            b.strongest_countries,
            vec![only_so_close("DE", 3), only_so_close("FR", 3)]
        );
        assert_eq!(b.strongest_continents, vec![only_so_close("Europe", 6)]);
    }

    #[test]
    fn part_credit_decides_the_ranking_of_countries_and_continents() {
        // As many fully right in each; only the part credit differs, and it
        // goes against the alphabet.
        let mut answers = credited("FR", &[100, 100, 75], 1);
        answers.extend(credited("DE", &[100, 100, 50], 1));
        answers.extend(credited("NG", &[100, 100, 50], 1));
        answers.extend(credited("KE", &[100, 100, 50], 1));
        let b = board(answers);
        assert_eq!(keys(&b.strongest_countries), vec!["FR", "DE", "KE", "NG"]);
        assert_eq!(keys(&b.strongest_continents), vec!["Europe", "Africa"]);
    }

    #[test]
    fn so_close_answers_alone_can_be_an_improvement() {
        let mut answers = many("FR", 0, 3, 40);
        answers.extend(credited("FR", &[50, 50, 50], 5));
        let b = board(answers);
        assert_eq!(b.most_improved.len(), 3);
        for i in &b.most_improved {
            assert_eq!((i.stars_before, i.stars_after), (0, 1), "{i:?}");
        }
    }

    #[test]
    fn part_credit_decides_between_equal_star_gains() {
        // Both 0 -> 2 stars with 2 fully right: FR's flag makes its gain bigger.
        let mut answers = many("BE", 0, 3, 40);
        answers.extend(credited("BE", &[100, 100, 0], 5));
        answers.extend(many("FR", 0, 3, 40));
        answers.extend(credited("FR", &[100, 100, 50], 5));
        let b = board(answers);
        let country = b
            .most_improved
            .iter()
            .find(|i| i.level == BoardLevel::Country)
            .unwrap();
        assert_eq!(country.key, "FR");
    }

    #[test]
    fn the_streak_comes_from_visits_by_the_forgiving_rule() {
        let t = today();
        let b = personal_board(vec![], vec![t, t - 2, t - 3, t - 10], t);
        assert_eq!(b.streak, BoardStreak { now: 3, best: 3 });
        // The days tile's gauge comes in the same call, as the top bar has it.
        assert_eq!(
            b.attendance,
            attendance_summary(vec![t, t - 2, t - 3, t - 10], t)
        );
        assert_eq!(b.attendance.days_played_last_7, 3);
        assert!(!b.has_answers);
    }

    #[test]
    fn unknown_area_is_left_out_of_areas_only() {
        let mut answers: Vec<BoardAnswer> = many("FR", 0, 3, 40)
            .into_iter()
            .chain(many("FR", 3, 0, 5))
            .map(|a| BoardAnswer {
                area: String::new(),
                ..a
            })
            .collect();
        answers.sort_by_key(|a| a.answered_at);
        let levels: Vec<BoardLevel> = board(answers)
            .most_improved
            .iter()
            .map(|i| i.level)
            .collect();
        assert_eq!(levels, vec![BoardLevel::Continent, BoardLevel::Country]);
    }

    /// Unix seconds at `hour:minute` US Eastern on `date`.
    fn et(date: NaiveDate, hour: u32, minute: u32) -> i64 {
        New_York
            .from_local_datetime(&date.and_hms_opt(hour, minute, 0).unwrap())
            .single()
            .expect("unambiguous ET time")
            .timestamp()
    }

    /// Three first tries for France at one instant.
    fn three_at(right: bool, answered_at: i64) -> Vec<BoardAnswer> {
        (0..3)
            .map(|_| BoardAnswer {
                answered_at,
                ..answer("FR", right, 0)
            })
            .collect()
    }

    /// The week and both improvement windows begin and end at 11 pm Eastern,
    /// including when that 11 pm is on a clock-change day (8 Mar and 1 Nov
    /// 2026) or a change falls inside a window.
    #[test]
    fn window_edges_are_11pm_eastern_even_around_clock_changes() {
        for (y, m, d) in [
            (2026, 12, 21), // no change nearby
            (2026, 3, 10),  // spring forward inside the week
            (2026, 3, 15),  // the week starts at 11 pm on 8 Mar
            (2026, 4, 7),   // the last 30 days start then
            (2026, 5, 7),   // the 30 before start then
            (2026, 11, 4),  // fall back inside the week
            (2026, 11, 8),  // the week starts at 11 pm on 1 Nov
            (2026, 12, 1),  // the last 30 days start then
            (2026, 12, 31), // the 30 before start then
        ] {
            let date = NaiveDate::from_ymd_opt(y, m, d).unwrap();
            let today = game_day(et(date, 12, 0));
            let eve = |days_back: u64| date - Days::new(days_back);
            let on = |answers: Vec<BoardAnswer>| personal_board(answers, vec![], today);

            // 10:59 pm and 11:00 pm on each side of the week.
            for (at, counted) in [
                (et(eve(7), 22, 59), 0),
                (et(eve(7), 23, 0), 30),
                (et(date, 22, 59), 30),
                (et(date, 23, 0), 0),
            ] {
                let points = on(three_at(true, at)).points_this_week;
                assert_eq!(points, counted, "week, today {date}, at {at}");
            }

            let recent_start = et(eve(30), 23, 0);
            let before_start = et(eve(60), 23, 0);
            let last_minute_today = et(date, 22, 59);
            let improved = |wrong_at: i64, right_at: i64| {
                let mut answers = three_at(false, wrong_at);
                answers.extend(three_at(true, right_at));
                on(answers).most_improved.len()
            };
            // The first and last minute of each window count...
            assert_eq!(improved(before_start, recent_start), 3, "{date}");
            assert_eq!(
                improved(et(eve(30), 22, 59), last_minute_today),
                3,
                "{date}"
            );
            // ...and a minute outside them doesn't.
            let too_old = et(eve(60), 22, 59);
            assert_eq!(improved(too_old, recent_start), 0, "{date}");
            assert_eq!(
                improved(before_start, et(eve(30), 22, 59)),
                0,
                "{date}: still in the 30 before"
            );
            assert_eq!(improved(before_start, et(date, 23, 0)), 0, "{date}");
        }
    }

    #[test]
    fn a_kid_with_only_retakes_has_points_but_ranks_nothing() {
        let mut answers = many("FR", 0, 6, 40);
        answers.extend(many("FR", 6, 0, 1));
        answers.extend(many("DE", 6, 0, 1));
        // Attempt 0 (damaged data) isn't a first try either.
        for (answer, attempt) in answers.iter_mut().zip([0, 2, u32::MAX].into_iter().cycle()) {
            answer.attempt_number = attempt;
        }
        let b = board(answers);
        assert!(b.has_answers);
        assert_eq!((b.points_ever, b.points_this_week), (120, 120));
        assert!(b.strongest_countries.is_empty());
        assert!(b.strongest_continents.is_empty());
        assert!(b.most_improved.is_empty());
    }

    #[test]
    fn huge_points_saturate_instead_of_overflowing() {
        let worth = |points| BoardAnswer {
            points,
            ..answer("FR", true, 0)
        };
        let b = board(vec![worth(i64::MAX), worth(i64::MAX), worth(i64::MIN)]);
        assert_eq!((b.points_ever, b.points_this_week), (i64::MAX, i64::MAX));
    }

    #[test]
    fn extreme_times_and_days_do_not_panic() {
        let at = |answered_at| BoardAnswer {
            answered_at,
            ..answer("FR", true, 0)
        };
        let answers = vec![at(i64::MIN), at(i64::MAX)];
        for today in [i32::MIN, i32::MAX] {
            let b = personal_board(answers.clone(), vec![i32::MIN, i32::MAX], today);
            assert_eq!((b.points_ever, b.points_this_week), (20, 0));
            assert_eq!(b.streak, BoardStreak { now: 1, best: 1 });
            assert!(b.most_improved.is_empty());
        }
        // The clock's clamped ends are still ordinary days to count from.
        for time in [i64::MIN, i64::MAX] {
            let b = personal_board(answers.clone(), vec![], game_day(time));
            assert_eq!(b.points_this_week, 10);
        }
    }

    #[test]
    fn a_blank_country_id_is_not_a_second_country() {
        let mut answers = many("FR", 6, 0, 1);
        answers.extend((0..3).map(|_| BoardAnswer {
            country_id: String::new(),
            continent: "Europe".into(),
            ..answer("FR", true, 1)
        }));
        let b = board(answers);
        assert_eq!(keys(&b.strongest_countries), vec!["FR"]);
        assert!(b.strongest_continents.is_empty());
    }

    #[test]
    fn one_id_in_two_continents_is_still_one_country_in_each() {
        let mut answers = many("FR", 6, 0, 1);
        answers.extend(many("FR", 6, 0, 1).into_iter().map(|a| BoardAnswer {
            continent: "Asia".into(),
            ..a
        }));
        let b = board(answers);
        assert_eq!(b.strongest_countries.len(), 1);
        assert_eq!(b.strongest_countries[0].answered, 12);
        assert!(b.strongest_continents.is_empty());
    }

    fn arb_answer() -> impl Strategy<Value = BoardAnswer> {
        (
            prop::sample::select(vec!["FR", "DE", "BE", "NG", "KE", "JP", "XX"]),
            prop::sample::select(vec![0u32, 50, 75, 100]),
            1u32..4,
            -5i64..200,
            0i64..90,
            0i64..86_400,
        )
            .prop_map(
                |(country, credit_percent, attempt, points, days_ago, secs)| BoardAnswer {
                    credit_percent,
                    attempt_number: attempt,
                    points,
                    answered_at: NOON_TODAY - days_ago * 86_400 + secs - 43_200,
                    ..answer(country, false, 0)
                },
            )
    }

    proptest! {
        #[test]
        fn the_board_keeps_its_limits(answers in prop::collection::vec(arb_answer(), 0..80)) {
            let b = board(answers.clone());
            prop_assert!(b.strongest_countries.len() <= TOP_COUNTRIES);
            prop_assert!(b.strongest_continents.len() <= TOP_CONTINENTS);
            prop_assert!(b.most_improved.len() <= 3);
            prop_assert!(b.points_this_week <= b.points_ever);
            prop_assert!(b.points_this_week >= 0);
            prop_assert_eq!(b.has_answers, !answers.is_empty());
            for s in b.strongest_countries.iter().chain(&b.strongest_continents) {
                prop_assert!((1..=3).contains(&s.stars));
                prop_assert!(s.right <= s.answered);
                // Part credit can only add to the strict stars.
                prop_assert!(s.stars >= quiz_stars(s.right, s.answered));
            }
            for c in &b.strongest_countries {
                prop_assert!(c.answered >= COUNTRY_MIN_ANSWERS);
            }
            for c in &b.strongest_continents {
                prop_assert!(c.answered >= CONTINENT_MIN_ANSWERS);
            }
            for i in &b.most_improved {
                prop_assert!(i.stars_after > i.stars_before);
                prop_assert!(i.stars_after <= 3);
            }
        }

        #[test]
        fn strongest_places_are_sorted_by_their_share(answers in prop::collection::vec(arb_answer(), 0..80)) {
            let b = board(answers.clone());
            type PlaceOf = fn(&BoardAnswer) -> &str;
            let lists: [(&[BoardStrength], PlaceOf); 2] = [
                (&b.strongest_countries, |a| a.country_id.as_str()),
                (&b.strongest_continents, |a| a.continent.as_str()),
            ];
            for (list, place_of) in lists {
                let credits = |key: &str| -> Vec<u32> {
                    answers
                        .iter()
                        .filter(|a| a.attempt_number == 1 && place_of(a) == key)
                        .map(|a| a.credit_percent)
                        .collect()
                };
                for s in list {
                    prop_assert_eq!(s.stars, credit_stars(credits(&s.key), s.answered));
                }
                for pair in list.windows(2) {
                    let sum = |s: &BoardStrength| credits(&s.key).iter().sum::<u32>();
                    let (x, y) = (&pair[0], &pair[1]);
                    prop_assert!(sum(x) * y.answered >= sum(y) * x.answered);
                }
            }
        }

        #[test]
        fn order_does_not_change_the_board(answers in prop::collection::vec(arb_answer(), 0..60)) {
            let mut reversed = answers.clone();
            reversed.reverse();
            prop_assert_eq!(board(answers), board(reversed));
        }

        #[test]
        fn points_ever_is_what_the_shop_counts_as_earned(
            points in prop::collection::vec(
                prop_oneof![-100i64..1_000, any::<i64>()],
                0..20,
            ),
        ) {
            // The board and the shop must always agree on what was earned.
            let expected = crate::rewards::reward_balance(points.clone(), vec![]).earned;
            let answers = points
                .into_iter()
                .map(|points| BoardAnswer { points, ..answer("FR", true, 0) })
                .collect();
            prop_assert_eq!(board(answers).points_ever, expected);
        }

        #[test]
        fn answers_older_than_60_days_never_change_most_improved(
            answers in prop::collection::vec(arb_answer(), 0..60),
            old in prop::collection::vec((arb_answer(), 90i64..1_000), 0..20),
        ) {
            let base = board(answers.clone()).most_improved;
            let mut more = answers;
            // arb_answer reaches back 90 days; move these well past 60.
            more.extend(old.into_iter().map(|(a, days_ago)| BoardAnswer {
                answered_at: NOON_TODAY - days_ago * 86_400,
                ..a
            }));
            prop_assert_eq!(board(more).most_improved, base);
        }

        #[test]
        fn retakes_change_only_the_points(
            answers in prop::collection::vec(arb_answer(), 0..60),
            retakes in prop::collection::vec(arb_answer(), 0..20),
        ) {
            let base = board(answers.clone());
            let mut more = answers;
            more.extend(retakes.into_iter().map(|a| BoardAnswer { attempt_number: 2, ..a }));
            let with = board(more);
            prop_assert_eq!(base.strongest_countries, with.strongest_countries);
            prop_assert_eq!(base.strongest_continents, with.strongest_continents);
            prop_assert_eq!(base.most_improved, with.most_improved);
            prop_assert!(with.points_ever >= base.points_ever);
        }
    }

    fn tally(right: u32, answered: u32) -> Tally {
        let mut tally = Tally::default();
        for i in 0..answered {
            tally.add(if i < right { 100 } else { 0 });
        }
        tally
    }

    #[test]
    fn accuracy_gains_compare_exactly_across_different_totals() {
        let gain = |r0, n0, r1, n1| (tally(r0, n0), tally(r1, n1));
        for (x, y, expected) in [
            // +1/2 and +1/2, out of different totals.
            (gain(1, 4, 3, 4), gain(2, 6, 5, 6), Ordering::Equal),
            // +2/3 − 1/4 = 5/12, against +1/2.
            (gain(1, 4, 2, 3), gain(1, 6, 4, 6), Ordering::Less),
            // +4/5 − 3/7 = 13/35, against 1/3.
            (gain(3, 7, 4, 5), gain(3, 9, 6, 9), Ordering::Greater),
        ] {
            assert_eq!(accuracy_gain_cmp(x, y), expected, "{x:?} {y:?}");
            assert_eq!(accuracy_gain_cmp(y, x), expected.reverse(), "{y:?} {x:?}");
        }
    }

    proptest! {
        /// The same order as the gains worked out in floating point. With
        /// totals under 13, different gains are far more than 1e-9 apart.
        #[test]
        fn accuracy_gains_order_like_their_fractions(
            counts in prop::array::uniform4((1u32..13, 0u32..13)),
        ) {
            let [a, b, c, d] = counts.map(|(n, r)| tally(r % (n + 1), n));
            let share = |t: Tally| f64::from(t.right) / f64::from(t.answered());
            let difference = (share(b) - share(a)) - (share(d) - share(c));
            let expected = if difference.abs() < 1e-9 {
                Ordering::Equal
            } else if difference > 0.0 {
                Ordering::Greater
            } else {
                Ordering::Less
            };
            prop_assert_eq!(accuracy_gain_cmp((a, b), (c, d)), expected);
        }
    }
}
