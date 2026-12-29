//! Practice suggestions (requirements §5.1): what one kid is likely to be
//! forgetting, as quizzes a parent can put in the queue.
//!
//! Owner's decisions (Dec 2026):
//! - **A rest that doubles.** Each question (a country's name, capital,
//!   language or flag) goes by its *first* try each time a quiz asked it: a
//!   retake comes straight after seeing the answer. Right, it rests
//!   [`REST_DAYS`], longer for each time in a row; missed ("so close"
//!   included), it's due again the next game day, or after
//!   [`REST_AFTER_PICKUP`] days if a retake got it right.
//! - **A suggestion is a quiz** for one area, and one "from all over" for
//!   what's scattered: [`MIN_COUNTRIES`] to [`MAX_COUNTRIES`] countries, the
//!   most overdue first, at most [`MAX_SUGGESTIONS`].
//! - **A near-copy isn't suggested twice.** A quiz already in the queue that
//!   asks three quarters of the same questions is pointed at instead.
//!
//! What was never asked is never suggested: that's new, not forgotten.

use std::cmp::Reverse;
use std::collections::{BTreeMap, BTreeSet};

use crate::choices::AskedAbout;
use crate::days::game_day;
use crate::queue::queue_from_today;
use crate::stats::{KINDS, Round, StatsAnswer, TryMark, questions};

/// Game days a question rests after being right at the first try once,
/// twice in a row, and so on; the last is for five times or more.
pub const REST_DAYS: [i64; 5] = [7, 14, 28, 56, 112];
/// Game days it rests after a miss that a retake put right.
pub const REST_AFTER_PICKUP: i64 = 3;
/// Game days until a miss that wasn't put right is due again.
pub const REST_AFTER_MISS: i64 = 1;
/// Fewest countries worth a quiz, and the fewest that must need a kind of
/// question for the quiz to ask it.
pub const MIN_COUNTRIES: usize = 3;
/// Most countries in one suggestion.
pub const MAX_COUNTRIES: usize = 10;
/// Most suggestions for one kid.
pub const MAX_SUGGESTIONS: usize = 3;

/// A country a quiz can ask about.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PracticeCountry {
    pub id: String,
    /// The quiz-sized area it's in ("Balkans"); empty if it has none.
    pub area: String,
    /// What can be asked about it (`askable_kinds`): no capital for a
    /// place without one.
    pub askable: Vec<AskedAbout>,
}

/// A quiz in the family queue.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct QueuedQuiz {
    pub id: String,
    pub country_ids: Vec<String>,
    pub kinds: Vec<AskedAbout>,
}

/// A quiz in the queue that would do instead of a new one.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AlreadyQueued {
    pub quiz_id: String,
    /// Quizzes until it comes up: 0 is today's, 1 the next.
    pub away: u32,
}

/// A quiz worth playing, and why.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PracticeSuggestion {
    /// The area, or none for "from all over".
    pub area: Option<String>,
    /// Missed at the first try the last time they were asked, the most
    /// overdue first.
    pub missed: Vec<String>,
    /// Known the last time, but not asked for a while.
    pub rested: Vec<String>,
    /// What to ask, in the order a quiz asks it.
    pub kinds: Vec<AskedAbout>,
    /// Due for some of these countries too, but for too few to ask.
    pub waiting: Vec<AskedAbout>,
    pub queued: Option<AlreadyQueued>,
}

/// [`MIN_COUNTRIES`], for the app to say.
#[uniffi::export]
pub fn practice_min_countries() -> u32 {
    MIN_COUNTRIES as u32
}

/// What to practise next, for one kid, as of game day `today`. `queue` is
/// the family queue in order and `current` today's quiz.
#[uniffi::export]
pub fn practice_suggestions(
    answers: Vec<StatsAnswer>,
    countries: Vec<PracticeCountry>,
    queue: Vec<QueuedQuiz>,
    current: Option<String>,
    today: i32,
) -> Vec<PracticeSuggestion> {
    let upcoming = coming_up(&queue, current);
    let by_id: BTreeMap<&str, &PracticeCountry> =
        countries.iter().map(|c| (c.id.as_str(), c)).collect();
    let mut areas: BTreeMap<&str, Vec<DueCountry>> = BTreeMap::new();
    for country in due_countries(&answers, &by_id, today) {
        areas
            .entry(&country.country.area)
            .or_default()
            .push(country);
    }
    let (mut whole, scattered): (Vec<_>, Vec<_>) = areas
        .into_iter()
        .partition(|(area, due)| !area.is_empty() && due.len() >= MIN_COUNTRIES);
    // The area with the most to practise first, then the longest overdue,
    // then by name (they come sorted, and the sort keeps ties in order).
    whole.sort_by_key(|(_, due)| {
        let longest = due.iter().map(|d| d.overdue).max();
        (Reverse(due.len()), Reverse(longest))
    });
    let mut suggestions: Vec<PracticeSuggestion> = whole
        .into_iter()
        .map(|(area, due)| suggest(Some(area), due, &upcoming))
        .collect();
    let scattered: Vec<DueCountry> = scattered.into_iter().flat_map(|(_, due)| due).collect();
    if scattered.len() >= MIN_COUNTRIES {
        suggestions.push(suggest(None, scattered, &upcoming));
    }
    suggestions.truncate(MAX_SUGGESTIONS);
    suggestions
}

/// The queue from today's quiz on, as it will come up.
fn coming_up(queue: &[QueuedQuiz], current: Option<String>) -> Vec<&QueuedQuiz> {
    let order = queue_from_today(queue.iter().map(|q| q.id.clone()).collect(), current);
    order
        .iter()
        .filter_map(|id| queue.iter().find(|q| q.id == *id))
        .collect()
}

/// A country with something due.
#[derive(Debug, Clone)]
struct DueCountry<'a> {
    country: &'a PracticeCountry,
    /// Which of [`KINDS`] are due.
    kinds: BTreeSet<usize>,
    /// How many game days ago the first of them was due.
    overdue: i64,
    /// One of them was missed the last time it was asked.
    missed: bool,
}

fn due_countries<'a>(
    answers: &[StatsAnswer],
    countries: &BTreeMap<&str, &'a PracticeCountry>,
    today: i32,
) -> Vec<DueCountry<'a>> {
    let mut due: BTreeMap<&str, DueCountry> = BTreeMap::new();
    // Dated later than today: the clock was ahead for a while. Counted, it
    // would hide every miss until that day.
    let so_far = answers.iter().filter(|a| game_day(a.answered_at) <= today);
    for ((id, kind), rounds) in &questions(so_far) {
        // Off the map since, or no longer asked about it.
        let Some(country) = countries.get(id).copied() else {
            continue;
        };
        let Some(latest) = rounds.last() else {
            continue;
        };
        let overdue = i64::from(today) - due_day(rounds, latest);
        if overdue < 0 || !country.askable.contains(&KINDS[*kind]) {
            continue;
        }
        let entry = due.entry(country.id.as_str()).or_insert(DueCountry {
            country,
            kinds: BTreeSet::new(),
            overdue,
            missed: false,
        });
        entry.kinds.insert(*kind);
        entry.overdue = entry.overdue.max(overdue);
        entry.missed |= latest.first() != TryMark::Right;
    }
    due.into_values().collect()
}

/// The game day a question is due again. `latest` is the last of `rounds`,
/// which are oldest first.
fn due_day(rounds: &[Round], latest: &Round) -> i64 {
    if latest.first() == TryMark::Right {
        // Right twice in one game day is one time: nothing rested between.
        let days: BTreeSet<i32> = rounds
            .iter()
            .rev()
            .take_while(|r| r.first() == TryMark::Right)
            .map(Round::day)
            .collect();
        let longest = REST_DAYS.len() - 1;
        i64::from(latest.day()) + REST_DAYS[(days.len() - 1).min(longest)]
    } else if latest.picked_up() {
        i64::from(latest.last_day()) + REST_AFTER_PICKUP
    } else {
        i64::from(latest.last_day()) + REST_AFTER_MISS
    }
}

fn suggest(
    area: Option<&str>,
    mut due: Vec<DueCountry>,
    upcoming: &[&QueuedQuiz],
) -> PracticeSuggestion {
    due.sort_by_key(|d| (Reverse(d.overdue), d.country.id.as_str()));
    let most_overdue = kinds_to_ask(&due[..due.len().min(MAX_COUNTRIES)]);
    // A country none of these questions is due for waits for a later
    // suggestion, unless that leaves too few for a quiz.
    let needs = |d: &DueCountry| d.kinds.iter().any(|k| most_overdue.contains(&KINDS[*k]));
    if due.iter().filter(|d| needs(d)).count() >= MIN_COUNTRIES {
        due.retain(needs);
    }
    due.truncate(MAX_COUNTRIES);
    // Again: those that took the free places may make it three for another
    // kind. It never drops one, so everyone in it still needs something.
    let kinds = kinds_to_ask(&due);
    let waiting = (0..KINDS.len())
        .filter(|kind| due.iter().any(|d| d.kinds.contains(kind)))
        .map(|kind| KINDS[kind])
        .filter(|kind| !kinds.contains(kind))
        .collect();
    let ids = |missed: bool| {
        due.iter()
            .filter(|d| d.missed == missed)
            .map(|d| d.country.id.clone())
            .collect()
    };
    PracticeSuggestion {
        area: area.map(Into::into),
        missed: ids(true),
        rested: ids(false),
        waiting,
        queued: already_queued(&due, &kinds, upcoming),
        kinds,
    }
}

/// A quiz asks the same of all its countries, so: each kind that at least
/// [`MIN_COUNTRIES`] of them need, or, if there's none, the one most need
/// (the first in quiz order if it's a tie).
fn kinds_to_ask(due: &[DueCountry]) -> Vec<AskedAbout> {
    let needed = |kind: usize| due.iter().filter(|d| d.kinds.contains(&kind)).count();
    let most = (0..KINDS.len()).map(needed).max().unwrap_or(0);
    let enough = |kind: &usize| needed(*kind) >= most.min(MIN_COUNTRIES);
    let asked = (0..KINDS.len()).filter(enough).map(|kind| KINDS[kind]);
    if most >= MIN_COUNTRIES {
        asked.collect()
    } else {
        asked.take(1).collect()
    }
}

/// The first quiz to come up that asks at least three quarters of what the
/// suggestion would, if there is one.
fn already_queued(
    due: &[DueCountry],
    kinds: &[AskedAbout],
    upcoming: &[&QueuedQuiz],
) -> Option<AlreadyQueued> {
    let asked: Vec<(&str, AskedAbout)> = due
        .iter()
        .flat_map(|d| kinds.iter().map(move |kind| (d.country, *kind)))
        .filter(|(country, kind)| country.askable.contains(kind))
        .map(|(country, kind)| (country.id.as_str(), kind))
        .collect();
    let (away, quiz) = upcoming.iter().enumerate().find(|(_, quiz)| {
        let covered = asked
            .iter()
            .filter(|(id, kind)| {
                quiz.kinds.contains(kind) && quiz.country_ids.iter().any(|c| c == id)
            })
            .count();
        4 * covered >= 3 * asked.len()
    })?;
    Some(AlreadyQueued {
        quiz_id: quiz.id.clone(),
        away: u32::try_from(away).ok()?,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use AskedAbout::{Capital, Flag, Language, Name};
    use proptest::prelude::*;

    const DAY: i64 = 86_400;
    /// Noon, UTC, on some day; `answer` counts game days from it.
    const START: i64 = 1_767_182_400;

    fn day(n: i32) -> i32 {
        game_day(START) + n
    }

    /// One answer on day `n`, in the time a quiz came up named `round`.
    fn answer(
        id: &str,
        kind: AskedAbout,
        n: i32,
        round: &str,
        attempt: u32,
        right: bool,
    ) -> StatsAnswer {
        StatsAnswer {
            country_id: id.into(),
            kind,
            round: round.into(),
            attempt_number: attempt,
            right,
            so_close: false,
            picked_country_id: None,
            picked_from_four: false,
            colours_shown: None,
            outline_shown: None,
            answered_at: START + i64::from(n) * DAY + i64::from(attempt),
        }
    }

    /// First tries on these days, each in a round of its own.
    fn first_tries(id: &str, kind: AskedAbout, tries: &[(i32, bool)]) -> Vec<StatsAnswer> {
        tries
            .iter()
            .map(|(n, right)| answer(id, kind, *n, &format!("day {n}"), 1, *right))
            .collect()
    }

    fn country(id: &str, area: &str) -> PracticeCountry {
        PracticeCountry {
            id: id.into(),
            area: area.into(),
            askable: KINDS.to_vec(),
        }
    }

    /// The day, counted like `answer`'s, one question is due.
    fn due_on(answers: &[StatsAnswer]) -> i64 {
        let all = questions(answers.iter());
        let rounds = all.values().next().unwrap();
        due_day(rounds, rounds.last().unwrap()) - i64::from(day(0))
    }

    #[test]
    fn the_rest_doubles_each_time_in_a_row_up_to_112_days() {
        let mut tries = vec![(0, true)];
        for (n, rest) in [
            (10, 7),
            (40, 14),
            (80, 28),
            (150, 56),
            (270, 112),
            (390, 112),
        ] {
            let last = tries.last().unwrap().0;
            assert_eq!(
                due_on(&first_tries("a", Name, &tries)),
                i64::from(last) + rest
            );
            tries.push((n, true));
        }
        // A miss starts over.
        tries.push((400, false));
        assert_eq!(due_on(&first_tries("a", Name, &tries)), 401);
        tries.push((401, true));
        assert_eq!(due_on(&first_tries("a", Name, &tries)), 408);
    }

    /// The example in the requirements.
    #[test]
    fn serbias_capital() {
        let mut answers = first_tries("SRB", Capital, &[(1, true)]);
        assert_eq!(due_on(&answers), 8);
        answers.extend(first_tries("SRB", Capital, &[(10, true)]));
        assert_eq!(due_on(&answers), 24);
        answers.push(answer("SRB", Capital, 25, "x", 1, false));
        assert_eq!(due_on(&answers), 26);
        answers.push(answer("SRB", Capital, 25, "x", 2, true));
        assert_eq!(due_on(&answers), 28);
    }

    #[test]
    fn a_retake_is_never_a_first_try() {
        // Missed, then right on a retake two days later: three days from then.
        let missed = [
            answer("a", Name, 0, "x", 1, false),
            answer("a", Name, 2, "x", 2, true),
        ];
        assert_eq!(due_on(&missed), 5);
        // Right, then missed on a retake: it was known.
        let known = [
            answer("a", Name, 0, "x", 1, true),
            answer("a", Name, 0, "x", 2, false),
        ];
        assert_eq!(due_on(&known), 7);
        // Put right, then missed again: not put right, and due after the last.
        let lost = [
            answer("a", Name, 0, "x", 1, false),
            answer("a", Name, 0, "x", 2, true),
            answer("a", Name, 3, "x", 3, false),
        ];
        assert_eq!(due_on(&lost), 4);
    }

    #[test]
    fn right_twice_in_one_day_is_one_time() {
        let answers = [
            answer("a", Name, 0, "x", 1, true),
            answer("a", Name, 0, "y", 1, true),
        ];
        assert_eq!(due_on(&answers), 7);
    }

    #[test]
    fn so_close_is_missed() {
        let mut close = answer("a", Flag, 0, "x", 1, false);
        close.so_close = true;
        assert_eq!(due_on(&[close]), 1);
    }

    fn suggestions(
        answers: Vec<StatsAnswer>,
        countries: &[PracticeCountry],
        n: i32,
    ) -> Vec<PracticeSuggestion> {
        practice_suggestions(answers, countries.to_vec(), vec![], None, day(n))
    }

    fn balkans() -> Vec<PracticeCountry> {
        ["ALB", "BGR", "GRC", "SRB"]
            .map(|id| country(id, "Balkans"))
            .to_vec()
    }

    #[test]
    fn it_takes_three_countries_and_their_day() {
        let mut answers = Vec::new();
        for id in ["ALB", "BGR"] {
            answers.extend(first_tries(id, Name, &[(0, false)]));
        }
        assert_eq!(suggestions(answers.clone(), &balkans(), 5), vec![]);
        answers.extend(first_tries("GRC", Name, &[(0, true)]));
        assert_eq!(suggestions(answers.clone(), &balkans(), 6), vec![]);
        let expected = PracticeSuggestion {
            area: Some("Balkans".into()),
            missed: vec!["ALB".into(), "BGR".into()],
            rested: vec!["GRC".into()],
            kinds: vec![Name],
            waiting: vec![],
            queued: None,
        };
        assert_eq!(suggestions(answers, &balkans(), 7), vec![expected]);
        assert_eq!(suggestions(vec![], &balkans(), 7), vec![]);
    }

    #[test]
    fn it_asks_the_kinds_three_countries_need_or_the_one_most_needed() {
        let miss = |id: &str, kind| answer(id, kind, 0, "x", 1, false);
        let mut answers = vec![
            miss("ALB", Capital),
            miss("BGR", Capital),
            miss("GRC", Flag),
        ];
        // No kind is needed by three: the one most need.
        assert_eq!(
            suggestions(answers.clone(), &balkans(), 1)[0].kinds,
            vec![Capital]
        );
        // A tie: the first in quiz order.
        answers.push(miss("SRB", Flag));
        assert_eq!(
            suggestions(answers.clone(), &balkans(), 1)[0].kinds,
            vec![Capital]
        );
        // Three need flags: only those, and BGR, which only needs its
        // capital, waits.
        answers.push(miss("ALB", Flag));
        let suggestion = &suggestions(answers.clone(), &balkans(), 1)[0];
        assert_eq!(suggestion.kinds, vec![Flag]);
        assert_eq!(suggestion.missed, ["ALB", "GRC", "SRB"]);
        assert_eq!(suggestion.waiting, vec![Capital]);
        answers.push(miss("SRB", Capital));
        let suggestion = &suggestions(answers, &balkans(), 1)[0];
        assert_eq!(suggestion.kinds, vec![Capital, Flag]);
        assert_eq!(suggestion.missed, ["ALB", "BGR", "GRC", "SRB"]);
    }

    #[test]
    fn countries_past_the_tenth_take_the_places_of_those_that_wait() {
        let countries: Vec<PracticeCountry> = (0..13)
            .map(|i| country(&format!("c{i:02}"), "Big"))
            .collect();
        let miss = |i: usize, kind| answer(&format!("c{i:02}"), kind, 0, "x", 1, false);
        // Of the first ten, eight need names and two only flags.
        let mut answers: Vec<StatsAnswer> = (0..8).map(|i| miss(i, Name)).collect();
        answers.extend([miss(8, Flag), miss(9, Flag), miss(0, Capital)]);
        answers.extend((10..13).map(|i| miss(i, Name)));
        let found = &suggestions(answers.clone(), &countries, 1)[0];
        let ids =
            |list: &[usize]| -> Vec<String> { list.iter().map(|i| format!("c{i:02}")).collect() };
        assert_eq!(found.missed, ids(&[0, 1, 2, 3, 4, 5, 6, 7, 10, 11]));
        assert_eq!(
            (&found.kinds, &found.waiting),
            (&vec![Name], &vec![Capital])
        );
        // The two that joined make it three for capitals: asked too.
        answers.extend([miss(10, Capital), miss(11, Capital)]);
        let found = &suggestions(answers, &countries, 1)[0];
        assert_eq!(found.missed, ids(&[0, 1, 2, 3, 4, 5, 6, 7, 10, 11]));
        assert_eq!(
            (&found.kinds, &found.waiting),
            (&vec![Name, Capital], &vec![])
        );
    }

    #[test]
    fn what_is_due_but_not_asked_waits() {
        let miss = |id: &str, kind| answer(id, kind, 0, "x", 1, false);
        let waiting = |answers: &[StatsAnswer], countries: &[PracticeCountry]| {
            let found = &suggestions(answers.to_vec(), countries, 1)[0];
            (found.kinds.clone(), found.waiting.clone())
        };
        // None is needed by three: the others wait, in quiz order.
        let mut answers = vec![miss("ALB", Flag), miss("BGR", Capital), miss("GRC", Name)];
        assert_eq!(
            waiting(&answers, &balkans()),
            (vec![Name], vec![Capital, Flag])
        );
        // Three need flags; the one capital and the one name wait.
        answers.extend([miss("BGR", Flag), miss("GRC", Flag)]);
        assert_eq!(
            waiting(&answers, &balkans()),
            (vec![Flag], vec![Name, Capital])
        );
        // What's asked isn't waiting too.
        answers.extend([miss("ALB", Name), miss("SRB", Name)]);
        assert_eq!(
            waiting(&answers, &balkans()),
            (vec![Name, Flag], vec![Capital])
        );
        // Only what's due for the countries in it: the eleventh isn't.
        let countries: Vec<PracticeCountry> = (0..11)
            .map(|i| country(&format!("c{i:02}"), "Big"))
            .collect();
        let mut answers: Vec<StatsAnswer> = countries.iter().map(|c| miss(&c.id, Name)).collect();
        answers.push(miss("c10", Flag));
        // The flag makes c10 no more overdue, so by name it's left out.
        assert_eq!(waiting(&answers, &countries), (vec![Name], vec![]));
    }

    #[test]
    fn the_app_is_told_the_fewest_countries() {
        assert_eq!(practice_min_countries(), 3);
    }

    #[test]
    fn what_cant_be_asked_or_isnt_on_the_map_isnt_suggested() {
        let answers: Vec<StatsAnswer> = ["ALB", "BGR", "GRC", "ATLANTIS"]
            .iter()
            .map(|id| answer(id, Capital, 0, "x", 1, false))
            .collect();
        let mut countries = balkans();
        assert_eq!(
            suggestions(answers.clone(), &countries, 1)[0].missed.len(),
            3
        );
        countries[0].askable = vec![Name, Flag];
        assert_eq!(suggestions(answers, &countries, 1), vec![]);
    }

    #[test]
    fn the_ten_most_overdue_of_an_area() {
        let countries: Vec<PracticeCountry> = (0..12)
            .map(|i| country(&format!("c{i:02}"), "Big"))
            .collect();
        let answers: Vec<StatsAnswer> = (0..12)
            .map(|i| answer(&format!("c{i:02}"), Name, 11 - i, "x", 1, false))
            .collect();
        let found = suggestions(answers, &countries, 20);
        let expected: Vec<String> = (2..12).rev().map(|i| format!("c{i:02}")).collect();
        assert_eq!(found[0].missed, expected);
        assert_eq!(found.len(), 1);
    }

    /// `areas` are how many countries are due in each, by its name; what's
    /// in an area is missed on the day given.
    fn areas(sizes: &[(&str, i32, i32)]) -> Vec<Option<String>> {
        let mut countries = Vec::new();
        let mut answers = Vec::new();
        for (area, size, on) in sizes {
            for i in 0..*size {
                let id = format!("{area}{i}");
                countries.push(country(&id, area));
                answers.push(answer(&id, Name, *on, "x", 1, false));
            }
        }
        suggestions(answers, &countries, 30)
            .into_iter()
            .map(|s| s.area)
            .collect()
    }

    #[test]
    fn the_area_with_most_to_practise_comes_first_and_three_at_most() {
        let named = |names: &[&str]| -> Vec<Option<String>> {
            names.iter().map(|n| Some((*n).to_string())).collect()
        };
        assert_eq!(areas(&[("a", 3, 5), ("b", 4, 5)]), named(&["b", "a"]));
        assert_eq!(areas(&[("a", 3, 5), ("b", 3, 4)]), named(&["b", "a"]));
        assert_eq!(areas(&[("b", 3, 5), ("a", 3, 5)]), named(&["a", "b"]));
        let four = [("a", 3, 5), ("b", 3, 5), ("c", 3, 5), ("d", 3, 5)];
        assert_eq!(areas(&four), named(&["a", "b", "c"]));
        // What's scattered comes last, if there's room.
        assert_eq!(areas(&[("a", 2, 5), ("b", 1, 5)]), vec![None]);
        assert_eq!(areas(&[("a", 2, 5)]), vec![]);
        assert_eq!(
            areas(&[("", 4, 5), ("b", 3, 5)]),
            vec![Some("b".into()), None]
        );
        assert_eq!(
            areas(&[("a", 3, 5), ("b", 3, 5), ("c", 3, 5), ("", 9, 5)]),
            named(&["a", "b", "c"])
        );
    }

    fn quiz(id: &str, countries: &[&str], kinds: &[AskedAbout]) -> QueuedQuiz {
        QueuedQuiz {
            id: id.into(),
            country_ids: countries.iter().map(|c| (*c).to_string()).collect(),
            kinds: kinds.to_vec(),
        }
    }

    #[test]
    fn a_queued_quiz_that_asks_three_quarters_of_it_is_pointed_at() {
        let answers: Vec<StatsAnswer> = ["ALB", "BGR", "GRC", "SRB"]
            .iter()
            .map(|id| answer(id, Name, 0, "x", 1, false))
            .collect();
        let queued = |queue: Vec<QueuedQuiz>, current: Option<&str>| {
            practice_suggestions(
                answers.clone(),
                balkans(),
                queue,
                current.map(Into::into),
                day(1),
            )[0]
            .queued
            .clone()
            .map(|q| (q.quiz_id, q.away))
        };
        let other = quiz("other", &["ALB", "BGR"], &[Name, Flag]); // half
        let near = quiz("near", &["GRC", "BGR", "ALB", "FRA"], &[Capital, Name]);
        let wrong_kind = quiz(
            "capitals",
            &["ALB", "BGR", "GRC", "SRB"],
            &[Capital, Language],
        );
        let full = quiz("full", &["ALB", "BGR", "GRC", "SRB"], &[Name]);
        assert_eq!(
            queued(vec![other.clone(), wrong_kind.clone()], Some("other")),
            None
        );
        assert_eq!(queued(vec![], None), None);
        let queue = vec![full, other, near, wrong_kind];
        // The first to come up, counted from today's.
        assert_eq!(
            queued(queue.clone(), Some("other")),
            Some(("near".into(), 1))
        );
        assert_eq!(
            queued(queue.clone(), Some("near")),
            Some(("near".into(), 0))
        );
        assert_eq!(queued(queue, Some("capitals")), Some(("full".into(), 1)));
    }

    #[test]
    fn a_round_without_its_first_sitting_says_nothing() {
        // A retake alone (the first try is lost) is not a first try.
        let retake = answer("a", Name, 0, "x", 2, false);
        assert!(questions([retake].iter()).is_empty());
    }

    #[test]
    fn an_unfinished_sitting_leaves_the_other_questions_as_they_were() {
        // Both missed; the retake stopped after the name.
        let mut answers = vec![
            answer("a", Name, 0, "x", 1, false),
            answer("a", Capital, 0, "x", 1, false),
            answer("a", Name, 0, "x", 2, true),
        ];
        let due = |answers: &[StatsAnswer], kind| {
            let of_kind: Vec<StatsAnswer> =
                answers.iter().filter(|a| a.kind == kind).cloned().collect();
            due_on(&of_kind)
        };
        assert_eq!((due(&answers, Name), due(&answers, Capital)), (3, 1));
        // A second quiz time cut short after one question.
        answers.push(answer("a", Capital, 5, "y", 1, true));
        assert_eq!((due(&answers, Name), due(&answers, Capital)), (3, 12));
    }

    #[test]
    fn the_same_question_in_two_quizzes_counts_each_time() {
        let mut answers = vec![
            answer("a", Name, 0, "europe", 1, true),
            answer("a", Name, 8, "balkans", 1, true),
        ];
        assert_eq!(due_on(&answers), 22);
        // The later quiz has the last word, on one day too.
        answers.push(answer("a", Name, 8, "flags", 1, false));
        assert_eq!(due_on(&answers), 9);
    }

    /// The game day turns at 11 pm US Eastern: an answer either side of it
    /// is due a day apart, and two such rights are two times in a row.
    #[test]
    fn answers_either_side_of_11pm_eastern() {
        use chrono::TimeZone;
        use chrono_tz::America::New_York;
        let et = |d, h, min, s| {
            New_York
                .with_ymd_and_hms(2026, 3, d, h, min, s)
                .single()
                .unwrap()
                .timestamp()
        };
        let at = |id: &str, round: &str, answered_at, right| StatsAnswer {
            answered_at,
            ..answer(id, Name, 0, round, 1, right)
        };
        let (before, after) = (et(1, 22, 59, 59), et(1, 23, 0, 0));
        let due = |answers: &[StatsAnswer]| {
            let all = questions(answers.iter());
            let rounds = all.values().next().unwrap();
            due_day(rounds, rounds.last().unwrap()) - i64::from(game_day(before))
        };
        assert_eq!(due(&[at("a", "x", before, false)]), 1);
        assert_eq!(due(&[at("a", "x", after, false)]), 2);
        let both = [at("a", "x", before, true), at("a", "y", after, true)];
        assert_eq!(due(&both), 1 + 14);
        // And so is what's suggested: due from 11 pm, not a second sooner.
        let missed: Vec<StatsAnswer> = ["ALB", "BGR", "GRC"]
            .map(|id| at(id, "x", before, false))
            .to_vec();
        let found = |now| {
            practice_suggestions(missed.clone(), balkans(), vec![], None, game_day(now)).len()
        };
        assert_eq!((found(before), found(after)), (0, 1));
    }

    #[test]
    fn nothing_is_due_while_the_clock_is_behind_the_answers() {
        let answers: Vec<StatsAnswer> = ["ALB", "BGR", "GRC"]
            .iter()
            .map(|id| answer(id, Name, 100, "x", 1, false))
            .collect();
        for today in [-1000, 0, 100] {
            assert_eq!(suggestions(answers.clone(), &balkans(), today), vec![]);
        }
        assert_eq!(suggestions(answers, &balkans(), 101).len(), 1);
    }

    #[test]
    fn answers_from_when_the_clock_was_ahead_dont_hide_later_misses() {
        let mut answers = Vec::new();
        for id in ["ALB", "BGR", "GRC"] {
            answers.extend(first_tries(id, Name, &[(900, true), (10, false)]));
        }
        assert_eq!(suggestions(answers.clone(), &balkans(), 10), vec![]);
        let found = suggestions(answers, &balkans(), 11);
        assert_eq!(found[0].missed, ["ALB", "BGR", "GRC"]);
    }

    #[test]
    fn a_country_is_missed_if_anything_due_was() {
        let mut answers = Vec::new();
        for id in ["ALB", "BGR", "GRC"] {
            answers.push(answer(id, Name, 0, "x", 1, id == "ALB"));
            answers.push(answer(id, Flag, 0, "x", 1, true));
        }
        // By day 7 all are due: ALB was known, the others had a miss, though
        // their flags (looked at after the names) were right.
        let found = &suggestions(answers, &balkans(), 7)[0];
        assert_eq!(found.missed, ["BGR", "GRC"]);
        assert_eq!(found.rested, ["ALB"]);
    }

    #[test]
    fn a_country_is_as_overdue_as_its_most_overdue_question() {
        let countries: Vec<PracticeCountry> = (0..11)
            .map(|i| country(&format!("c{i:02}"), "Big"))
            .collect();
        let mut answers: Vec<StatsAnswer> = (0..11)
            .map(|i| answer(&format!("c{i:02}"), Capital, 5, "x", 1, false))
            .collect();
        // The last by name has the oldest miss, in the kind looked at first
        // here and in the kind looked at last.
        for kind in [Name, Flag] {
            let mut more = answers.clone();
            more.push(answer("c10", kind, 0, "w", 1, false));
            let found = &suggestions(more, &countries, 20)[0];
            assert_eq!(found.missed[0], "c10", "{kind:?}");
            assert_eq!(found.missed.len(), MAX_COUNTRIES);
        }
        answers.push(answer("c10", Name, 5, "w", 1, false));
        assert!(
            !suggestions(answers, &countries, 20)[0]
                .missed
                .contains(&"c10".to_string())
        );
    }

    /// Whether `quiz`, the only one queued, would do for the suggestion made
    /// of these missed questions.
    fn would_do(
        countries: &[PracticeCountry],
        missed: &[(&str, AskedAbout)],
        queue: Vec<QueuedQuiz>,
    ) -> bool {
        let answers = missed
            .iter()
            .map(|(id, kind)| answer(id, *kind, 0, "x", 1, false))
            .collect();
        let found = practice_suggestions(answers, countries.to_vec(), queue, None, day(1));
        found[0].queued.is_some()
    }

    #[test]
    fn three_quarters_exactly_will_do_and_just_under_wont() {
        let ids = ["ALB", "BGR", "GRC", "SRB"];
        let names = ids.map(|id| (id, Name));
        let asks = |countries: &[&str], kinds: &[AskedAbout]| {
            would_do(&balkans(), &names, vec![quiz("q", countries, kinds)])
        };
        assert!(asks(&ids[..3], &[Name]));
        assert!(!asks(&ids[..2], &[Name]));
        // Two quizzes of half each aren't one that would do.
        let halves = vec![quiz("1", &ids[..2], &[Name]), quiz("2", &ids[2..], &[Name])];
        assert!(!would_do(&balkans(), &names, halves));
    }

    #[test]
    fn a_question_that_cant_be_asked_doesnt_count_against_a_near_copy() {
        // Five countries, two with no capital: eight questions, not ten.
        let ids = ["a", "b", "c", "d", "e"];
        let mut countries = ids.map(|id| country(id, "A")).to_vec();
        for c in &mut countries[3..] {
            c.askable = vec![Name, Language, Flag];
        }
        let mut missed: Vec<(&str, AskedAbout)> = ids.map(|id| (id, Name)).to_vec();
        missed.extend(["a", "b", "c"].map(|id| (id, Capital)));
        let asks = |kinds: &[AskedAbout], names: &[&str]| {
            would_do(&countries, &missed, vec![quiz("q", names, kinds)])
        };
        // Names of three and their capitals: six of eight.
        assert!(asks(&[Name, Capital], &["a", "b", "c"]));
        // The names, and nothing else: five of eight.
        assert!(!asks(&[Name], &ids));
        // Two capitals and the two without: six of eight again, then five.
        assert!(!asks(&[Name, Capital], &["a", "d", "e"]));
        assert!(asks(&[Name, Capital], &["a", "b", "d", "e"]));
    }

    #[test]
    fn with_todays_quiz_not_in_the_queue_it_counts_from_the_top() {
        let answers: Vec<StatsAnswer> = ["ALB", "BGR", "GRC"]
            .iter()
            .map(|id| answer(id, Name, 0, "x", 1, false))
            .collect();
        let queue = vec![
            quiz("other", &["FRA"], &[Name]),
            quiz("near", &["ALB", "BGR", "GRC"], &[Name]),
        ];
        let found = practice_suggestions(answers, balkans(), queue, Some("gone".into()), day(1));
        assert_eq!(
            found[0].queued,
            Some(AlreadyQueued {
                quiz_id: "near".into(),
                away: 1
            })
        );
    }

    /// One time a quiz asked one question: which country and kind, the day,
    /// the first try, and a retake (days later, right).
    type Asked = (usize, usize, i32, bool, Option<(i32, bool)>);

    fn history() -> impl Strategy<Value = Vec<Asked>> {
        let retake = proptest::option::of((0..3, any::<bool>()));
        // 29 countries: the last one isn't on the map.
        let asked = (0usize..29, 0usize..4, 0..40, any::<bool>(), retake);
        proptest::collection::vec(asked, 0..150)
    }

    fn answers_for(history: &[Asked]) -> Vec<StatsAnswer> {
        let mut answers = Vec::new();
        for (i, (c, kind, on, right, retake)) in history.iter().enumerate() {
            let (id, round) = (format!("c{c:02}"), format!("quiz {i}"));
            let mut first = answer(&id, KINDS[*kind], *on, &round, 1, *right);
            first.answered_at += i as i64 * 10;
            answers.push(first);
            if let Some((later, right)) = retake {
                let mut second = answer(&id, KINDS[*kind], on + later, &round, 2, *right);
                second.answered_at += i as i64 * 10;
                answers.push(second);
            }
        }
        answers
    }

    /// The rest rule walked forwards, apart from the code: for each question
    /// (country, kind), the day it's due and whether it was last missed.
    fn reference(history: &[Asked], today: i32) -> BTreeMap<(usize, usize), (i32, bool)> {
        let mut in_order: Vec<&Asked> = history.iter().filter(|a| a.2 <= today).collect();
        in_order.sort_by_key(|a| a.2); // stable: ties stay as they were asked
        let mut run: BTreeMap<(usize, usize), (usize, Option<i32>)> = BTreeMap::new();
        let mut due = BTreeMap::new();
        for &(c, kind, on, right, retake) in in_order {
            let (times, last) = run.entry((c, kind)).or_default();
            if right {
                if *last != Some(on) {
                    *times += 1;
                    *last = Some(on);
                }
                let rest = [7, 14, 28, 56, 112][(*times).min(5) - 1];
                due.insert((c, kind), (on + rest, false));
            } else {
                (*times, *last) = (0, None);
                let day = match retake.filter(|r| on + r.0 <= today) {
                    Some((later, true)) => on + later + 3,
                    Some((later, false)) => on + later + 1,
                    None => on + 1,
                };
                due.insert((c, kind), (day, true));
            }
        }
        due
    }

    /// 28 countries in two areas (one with over ten) and none; every third
    /// has no capital.
    fn world() -> Vec<PracticeCountry> {
        (0..28)
            .map(|c| {
                let mut country = country(&format!("c{c:02}"), ["A", "B", "", "A"][c % 4]);
                if c % 3 == 0 {
                    country.askable = vec![Name, Language, Flag];
                }
                country
            })
            .collect()
    }

    proptest! {
        #[test]
        fn the_order_answers_come_in_doesnt_matter(
            (given, shuffled) in history().prop_flat_map(|h| {
                let answers = answers_for(&h);
                (Just(answers.clone()), Just(answers).prop_shuffle())
            }),
            today in 0i32..200,
        ) {
            prop_assert_eq!(
                suggestions(given, &world(), today),
                suggestions(shuffled, &world(), today)
            );
        }

        #[test]
        fn suggestions_are_made_of_what_is_due(history in history(), today in 0i32..200) {
            let world = world();
            let found = suggestions(answers_for(&history), &world, today);
            // Per country on the map: days overdue, missed, and kinds due.
            let mut due: BTreeMap<String, (i32, bool, Vec<AskedAbout>)> = BTreeMap::new();
            for ((c, kind), (on, missed)) in reference(&history, today) {
                let askable = world.get(c).is_some_and(|w| w.askable.contains(&KINDS[kind]));
                if askable && on <= today {
                    let d = due.entry(world[c].id.clone()).or_default();
                    d.0 = d.0.max(today - on);
                    d.1 |= missed;
                    d.2.push(KINDS[kind]);
                }
            }
            let area_of = |id: &str| world.iter().find(|w| w.id == id).unwrap().area.clone();
            let in_area = |area: &str| due.keys().filter(|id| area_of(id) == area).count();
            let whole: Vec<&str> = ["A", "B"].into_iter().filter(|a| in_area(a) >= 3).collect();
            let rest: Vec<&String> = due
                .keys()
                .filter(|id| !whole.contains(&area_of(id).as_str()))
                .collect();
            let wanted = whole.len() + usize::from(rest.len() >= 3);
            prop_assert_eq!(found.len(), wanted.min(MAX_SUGGESTIONS));
            for s in &found {
                let pool: Vec<&String> = match &s.area {
                    Some(area) => due.keys().filter(|id| area_of(id) == *area).collect(),
                    None => rest.clone(),
                };
                let chosen: BTreeSet<&String> = s.missed.iter().chain(&s.rested).collect();
                prop_assert_eq!(chosen.len(), s.missed.len() + s.rested.len(), "a repeat");
                prop_assert!((MIN_COUNTRIES..=MAX_COUNTRIES).contains(&chosen.len()));
                prop_assert!(chosen.iter().all(|id| pool.contains(id)));
                prop_assert!(s.missed.iter().all(|id| due[id].1));
                prop_assert!(s.rested.iter().all(|id| !due[id].1));
                // Which were taken: the ten most overdue say what to ask,
                // and, if that's for three or more, only those who need it.
                let overdue = |id: &String| due[id].0;
                let asked_for = |ids: &[&String]| -> (usize, Vec<AskedAbout>) {
                    let needed = |k: &AskedAbout| ids.iter().filter(|id| due[**id].2.contains(k)).count();
                    let most = KINDS.iter().map(needed).max().unwrap();
                    let enough = KINDS.into_iter().filter(|k| needed(k) >= most.min(3));
                    (most, enough.take(if most < 3 { 1 } else { 4 }).collect())
                };
                let mut wanted = pool.clone();
                wanted.sort_by_key(|id| (Reverse(overdue(id)), *id));
                let (most, first) = asked_for(&wanted[..wanted.len().min(10)]);
                if most >= 3 {
                    wanted.retain(|id| due[*id].2.iter().any(|k| first.contains(k)));
                }
                wanted.truncate(10);
                prop_assert_eq!(&chosen, &wanted.iter().copied().collect());
                for list in [&s.missed, &s.rested] {
                    prop_assert!(list.is_sorted_by_key(|id| (Reverse(overdue(id)), id)));
                }
                let (most, kinds) = asked_for(&wanted);
                prop_assert_eq!(&s.kinds, &kinds);
                // Nobody is only along for the ride, but when no kind is
                // needed by three.
                let gains = |id: &&String| due[*id].2.iter().any(|k| kinds.contains(k));
                prop_assert!(most < 3 || chosen.iter().all(gains));
                // Asked and waiting: apart, and together all that's due here.
                let waiting: Vec<AskedAbout> = KINDS
                    .into_iter()
                    .filter(|k| !kinds.contains(k) && chosen.iter().any(|id| due[*id].2.contains(k)))
                    .collect();
                prop_assert_eq!(&s.waiting, &waiting);
            }
        }
    }
}
