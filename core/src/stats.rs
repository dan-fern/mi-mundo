//! Parent stats (requirements §5.2): what one kid knows, what they're
//! learning and how fast, and where they need help, in one place (a region,
//! a continent or everywhere) over one stretch of time.
//!
//! Owner's decisions (Dec 2026):
//! - **Every try counts.** Each question (a country's name, capital,
//!   language or flag)
//!   is followed through its tries each time its quiz comes up: a *round*.
//!   [`RoundLabel`] says how a round went, [`Stick`] whether what was picked
//!   up was still known on a later game day.
//! - **Mastery** has two views: first tries, and after practice (the last
//!   try of each round). A round counts once in each, however many retakes.
//!   The cut-offs are the stars' ([`crate::quiz::quiz_stars`]) and the
//!   minimums the personal board's.
//! - Part credit isn't right; it's counted apart as "so close".
//! - **Mix-ups** count every try, and need [`MIXUP_MIN_TIMES`].
//!
//! Swift fetches one kid's answers from SwiftData, passes them here as plain
//! records, and lays out what comes back.

use std::cmp::Reverse;
use std::collections::{BTreeMap, BTreeSet};

use crate::board::{
    CONTINENT_MIN_ANSWERS, CONTINENT_MIN_COUNTRIES, COUNTRY_MIN_ANSWERS, IMPROVEMENT_WINDOW_DAYS,
};
use crate::choices::AskedAbout;
use crate::days::game_day;
use crate::quiz::quiz_stars;
use crate::rewards::{Purchase, RewardBalance, reward_balance};

/// First tries each half of the trend needs.
pub const TREND_MIN_ANSWERS: u32 = 6;
/// Smallest change, in percentage points, that isn't "about the same".
pub const TREND_MIN_CHANGE: u32 = 5;
/// Times two countries must be confused before it's a mix-up: with four
/// buttons, one wrong pick is often just a guess.
pub const MIXUP_MIN_TIMES: u32 = 2;
/// Missed tries that put a question under "takes longest".
pub const SLOW_MIN_MISSES: u32 = 2;
/// Rounds shown in a learning list's row.
const SHOWN_ROUNDS: usize = 3;

/// Which answers to look at.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum StatsWindow {
    AllTime,
    /// Today and the 29 game days before it.
    Last30Days,
}

/// One answer of the kid's, as Swift reads it from SwiftData.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct StatsAnswer {
    /// The country asked about (its id in the map data).
    pub country_id: String,
    pub kind: AskedAbout,
    /// Which time a quiz came up: the same for every sitting of one quiz in
    /// one run of the queue, different for any other.
    pub round: String,
    /// Which sitting of the round this was, from 1.
    pub attempt_number: u32,
    /// Right, as stored (a parent's verdict on a drawn flag included).
    pub right: bool,
    /// Not right, but a drawn flag that earned part of the points.
    pub so_close: bool,
    /// The country whose name, capital or flag was picked, if known (never
    /// for a drawn flag).
    pub picked_country_id: Option<String>,
    /// A flag picked from four instead of drawn.
    pub picked_from_four: bool,
    /// Whether the flag's colours were shown; nil if it wasn't recorded.
    pub colours_shown: Option<bool>,
    /// Whether the tracing outline was shown; nil if it wasn't recorded.
    pub outline_shown: Option<bool>,
    /// When it was answered, in Unix seconds.
    pub answered_at: i64,
}

/// A country in the place being looked at.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct StatsCountry {
    pub id: String,
    /// Self-governing. Territories are listed only once they've been asked,
    /// since a whole-region quiz leaves them out.
    pub independent: bool,
}

/// Right answers out of all.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, uniffi::Record)]
pub struct StatsTally {
    pub right: u32,
    /// Not right, but part of the points (not counted in `right`).
    pub so_close: u32,
    pub answered: u32,
    /// Right out of answered, rounded down so it never reads "90%" for
    /// something short of it. 0 when nothing was answered.
    pub percent: u32,
}

/// How well a place is known.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum Mastery {
    /// 90% or more.
    Strong,
    /// 60% or more.
    GettingThere,
    NeedsPractice,
    /// Asked, but too few answers to say.
    NotEnough,
    NotAsked,
}

/// A tally and what it amounts to.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct StatsScore {
    pub tally: StatsTally,
    pub mastery: Mastery,
}

/// How one try at a question went.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum TryMark {
    Right,
    SoClose,
    Missed,
}

/// How a question went over its tries in one round.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum RoundLabel {
    /// Right every time.
    KnewIt,
    /// Missed at first, then right from this try to the last.
    PickedUp { on_try: u32 },
    /// Missed at first and on the last of several tries.
    StillLearning,
    /// Right at first, then missed: the first may have been a guess.
    Wobbly,
    /// Missed, and not tried again.
    MissedOnce,
}

/// Whether something picked up was still known on a later game day.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum Stick {
    /// It hasn't come back yet (or it wasn't picked up in that round).
    NotYet,
    Stuck,
    Slipped,
}

/// One question's tries in one round.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct QuestionRound {
    /// The game day of the first try.
    pub day: i32,
    pub tries: Vec<TryMark>,
    pub label: RoundLabel,
    pub stick: Stick,
}

/// One kind of question about one country.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct KindStats {
    pub kind: AskedAbout,
    pub first_try: StatsTally,
    pub after_practice: StatsTally,
    /// Oldest first.
    pub rounds: Vec<QuestionRound>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CountryStats {
    pub country_id: String,
    pub first_try: StatsScore,
    pub after_practice: StatsScore,
    /// The last game day it was asked, however long ago; nil if never.
    pub last_asked: Option<i32>,
    /// Name, capital, language, flag; only the kinds asked.
    pub kinds: Vec<KindStats>,
}

/// A question on one of the learning lists.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LearningQuestion {
    pub country_id: String,
    pub kind: AskedAbout,
    /// Tries that weren't right, over every round.
    pub misses: u32,
    /// The window's rounds, oldest first; for `stuck` and `slipped`, from
    /// the one where it was picked up.
    pub rounds: Vec<QuestionRound>,
    /// The few of `rounds` (places in it, oldest first) for a short row:
    /// always the ones that put the question on this list.
    pub shown: Vec<u32>,
}

/// How many questions went each way, by each one's latest round.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, uniffi::Record)]
pub struct LearningCounts {
    pub knew_it: u32,
    pub picked_up: u32,
    pub still_learning: u32,
    pub wobbly: u32,
    pub missed_once: u32,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct Learning {
    pub counts: LearningCounts,
    /// One miss, then right on the second try. Newest first.
    pub quick: Vec<LearningQuestion>,
    /// Missed on at least [`SLOW_MIN_MISSES`] tries. Most misses first.
    pub slow: Vec<LearningQuestion>,
    /// Picked up, and right on the first try the last time it came back on
    /// a later day. Newest first.
    pub stuck: Vec<LearningQuestion>,
    /// Picked up, but missed on that first try. Newest first.
    pub slipped: Vec<LearningQuestion>,
}

/// Two countries the kid confuses, either way round.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MixUp {
    /// The two ids, the alphabetically first one first.
    pub country_a: String,
    pub country_b: String,
    pub times: u32,
    pub names: u32,
    pub capitals: u32,
    pub flags: u32,
}

/// How often a kind of help was used, out of the flags it's known for.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, uniffi::Record)]
pub struct HelpUse {
    pub used: u32,
    pub known: u32,
}

/// The help used on flag questions, over every try.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, uniffi::Record)]
pub struct FlagHelp {
    pub answered: u32,
    pub picked_from_four: u32,
    pub colours: HelpUse,
    pub outline: HelpUse,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum TrendDirection {
    Up,
    Down,
    AboutTheSame,
    /// Too few answers in one half or the other.
    NotEnough,
}

/// First tries in the last 30 game days against the 30 before.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Trend {
    pub before: StatsTally,
    pub recent: StatsTally,
    pub direction: TrendDirection,
}

/// Everything about one kid in one place, from one call.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct KidStats {
    pub first_try: StatsScore,
    pub after_practice: StatsScore,
    /// Whatever the window: always the last 30 game days and the 30 before.
    pub trend: Trend,
    /// In the order they were passed.
    pub countries: Vec<CountryStats>,
    pub learning: Learning,
    /// Most often confused first.
    pub mix_ups: Vec<MixUp>,
    pub flag_help: FlagHelp,
}

/// One kid's stats for the countries in one place, as of game day `today`.
#[uniffi::export]
pub fn kid_stats(
    answers: Vec<StatsAnswer>,
    countries: Vec<StatsCountry>,
    window: StatsWindow,
    today: i32,
) -> KidStats {
    let here: BTreeSet<&str> = countries.iter().map(|c| c.id.as_str()).collect();
    let asked_here = |a: &&StatsAnswer| here.contains(a.country_id.as_str());
    let days = Days::of(window, today);

    let every_question = questions(answers.iter().filter(asked_here));
    let windowed: BTreeMap<QuestionKey, Vec<Round>> = every_question
        .iter()
        .filter_map(|(key, rounds)| {
            let kept: Vec<Round> = rounds
                .iter()
                .filter(|r| days.contain(r.day()))
                .cloned()
                .collect();
            (!kept.is_empty()).then_some((*key, kept))
        })
        .collect();

    KidStats {
        first_try: place_score(&windowed, Round::first),
        after_practice: place_score(&windowed, Round::last),
        trend: trend(&every_question, today),
        countries: country_stats(&answers, &countries, &windowed),
        learning: learning(&windowed, &every_question, days),
        mix_ups: mix_ups(&answers, &here, days),
        flag_help: flag_help(
            answers
                .iter()
                .filter(asked_here)
                .filter(|a| days.contain(game_day(a.answered_at))),
        ),
    }
}

/// Which of `regions` (each a list of country ids) the kid answered in most
/// recently, by position; nil if none. The stats page opens there.
#[uniffi::export]
pub fn stats_latest_region(answers: Vec<StatsAnswer>, regions: Vec<Vec<String>>) -> Option<u32> {
    let region_of = |id: &str| regions.iter().position(|r| r.iter().any(|c| c == id));
    let mut newest_first: Vec<&StatsAnswer> = answers.iter().collect();
    // By country too, so answers given in the same second always agree.
    newest_first.sort_by_key(|a| (Reverse(a.answered_at), a.country_id.as_str()));
    newest_first
        .into_iter()
        .find_map(|a| region_of(&a.country_id))
        .and_then(|i| u32::try_from(i).ok())
}

/// Points an answer earned, and when.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct EarnedPoints {
    pub points: i64,
    /// In Unix seconds.
    pub at: i64,
}

/// A reward bought, and when.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct SpentPoints {
    pub purchase: Purchase,
    /// In Unix seconds.
    pub at: i64,
}

/// Points earned and spent in the window, by the shop's rules
/// ([`reward_balance`]): an undone purchase costs nothing.
#[uniffi::export]
pub fn stats_points(
    earned: Vec<EarnedPoints>,
    spent: Vec<SpentPoints>,
    window: StatsWindow,
    today: i32,
) -> RewardBalance {
    let days = Days::of(window, today);
    reward_balance(
        earned
            .into_iter()
            .filter(|e| days.contain(game_day(e.at)))
            .map(|e| e.points)
            .collect(),
        spent
            .into_iter()
            .filter(|s| days.contain(game_day(s.at)))
            .map(|s| s.purchase)
            .collect(),
    )
}

// MARK: Days

/// A stretch of game days, both ends included.
#[derive(Debug, Clone, Copy)]
struct Days {
    from: i64,
    to: i64,
}

impl Days {
    fn of(window: StatsWindow, today: i32) -> Self {
        match window {
            StatsWindow::AllTime => Days {
                from: i64::MIN,
                to: i64::MAX,
            },
            StatsWindow::Last30Days => Days::thirty_ending(i64::from(today)),
        }
    }

    fn thirty_ending(last: i64) -> Self {
        Days {
            from: last - i64::from(IMPROVEMENT_WINDOW_DAYS) + 1,
            to: last,
        }
    }

    fn contain(self, day: i32) -> bool {
        (self.from..=self.to).contains(&i64::from(day))
    }
}

// MARK: Rounds

/// One try: what it was worth and when.
#[derive(Debug, Clone, Copy)]
struct Try {
    number: u32,
    mark: TryMark,
    day: i32,
    at: i64,
}

/// One question's tries in one round, in order. Never empty, and it starts
/// with the first sitting.
#[derive(Debug, Clone)]
pub(crate) struct Round {
    tries: Vec<Try>,
    stick: Stick,
}

impl Round {
    pub(crate) fn first(&self) -> TryMark {
        self.tries[0].mark
    }

    fn last(&self) -> TryMark {
        self.tries[self.tries.len() - 1].mark
    }

    pub(crate) fn day(&self) -> i32 {
        self.tries[0].day
    }

    pub(crate) fn last_day(&self) -> i32 {
        self.tries[self.tries.len() - 1].day
    }

    fn misses(&self) -> u32 {
        count(self.tries.iter().filter(|t| t.mark != TryMark::Right))
    }

    fn label(&self) -> RoundLabel {
        let right = |t: &Try| t.mark == TryMark::Right;
        // Where the unbroken run of right answers up to the last one starts.
        let run = self
            .tries
            .iter()
            .rposition(|t| !right(t))
            .map_or(0, |i| i + 1);
        match (right(&self.tries[0]), self.tries.get(run)) {
            (true, _) if run == 0 => RoundLabel::KnewIt,
            (true, _) => RoundLabel::Wobbly,
            (false, Some(t)) => RoundLabel::PickedUp { on_try: t.number },
            (false, None) if self.tries.len() == 1 => RoundLabel::MissedOnce,
            (false, None) => RoundLabel::StillLearning,
        }
    }

    pub(crate) fn picked_up(&self) -> bool {
        matches!(self.label(), RoundLabel::PickedUp { .. })
    }

    fn record(&self) -> QuestionRound {
        QuestionRound {
            day: self.day(),
            tries: self.tries.iter().map(|t| t.mark).collect(),
            label: self.label(),
            stick: self.stick,
        }
    }
}

/// A country and the place of the kind of question in [`KINDS`].
pub(crate) type QuestionKey<'a> = (&'a str, usize);

/// The kinds of question, in the order a quiz asks them.
pub(crate) const KINDS: [AskedAbout; 4] = [
    AskedAbout::Name,
    AskedAbout::Capital,
    AskedAbout::Language,
    AskedAbout::Flag,
];

fn kind_index(kind: AskedAbout) -> usize {
    match kind {
        AskedAbout::Name => 0,
        AskedAbout::Capital => 1,
        AskedAbout::Language => 2,
        AskedAbout::Flag => 3,
    }
}

fn mark(answer: &StatsAnswer) -> TryMark {
    if answer.right {
        TryMark::Right
    } else if answer.so_close {
        TryMark::SoClose
    } else {
        TryMark::Missed
    }
}

/// Every question's rounds, oldest first, each with whether it stuck. A
/// round whose first sitting is missing (only in damaged data) is left out:
/// nothing says how it began.
pub(crate) fn questions<'a>(
    answers: impl Iterator<Item = &'a StatsAnswer>,
) -> BTreeMap<QuestionKey<'a>, Vec<Round>> {
    let mut by_round: BTreeMap<QuestionKey, BTreeMap<&str, Vec<Try>>> = BTreeMap::new();
    for a in answers {
        by_round
            .entry((a.country_id.as_str(), kind_index(a.kind)))
            .or_default()
            .entry(a.round.as_str())
            .or_default()
            .push(Try {
                number: a.attempt_number,
                mark: mark(a),
                day: game_day(a.answered_at),
                at: a.answered_at,
            });
    }
    by_round
        .into_iter()
        .filter_map(|(key, rounds)| {
            let mut rounds: Vec<Round> = rounds
                .into_values()
                .filter_map(|mut tries| {
                    tries.sort_by_key(|t| (t.number, t.at));
                    (tries.first()?.number == 1).then_some(Round {
                        tries,
                        stick: Stick::NotYet,
                    })
                })
                .collect();
            rounds.sort_by_key(|r| r.tries[0].at);
            settle(&mut rounds);
            (!rounds.is_empty()).then_some((key, rounds))
        })
        .collect()
}

/// Works out whether each picked-up round stuck: the first try of the next
/// round that starts on a later game day says so.
fn settle(rounds: &mut [Round]) {
    for i in 0..rounds.len() {
        if !rounds[i].picked_up() {
            continue;
        }
        let learned_on = rounds[i].last_day();
        let next = rounds[i + 1..].iter().find(|r| r.day() > learned_on);
        rounds[i].stick = match next.map(Round::first) {
            None => Stick::NotYet,
            Some(TryMark::Right) => Stick::Stuck,
            Some(_) => Stick::Slipped,
        };
    }
}

/// The latest round in the window that came on a later game day than one
/// where the question was picked up, with that earlier round: (picked up,
/// came back). Its first try says how well the question is remembered now.
fn latest_comeback(rounds: &[Round], days: Days) -> Option<(usize, usize)> {
    (0..rounds.len()).rev().find_map(|back| {
        let day = rounds[back].day();
        let learned = rounds[..back]
            .iter()
            .rposition(|r| r.picked_up() && r.last_day() < day)?;
        days.contain(day).then_some((learned, back))
    })
}

/// The rounds a row has room for, as places in `rounds`, oldest first: the
/// ones that put the question on its list, then the latest others.
fn shown_rounds(rounds: usize, why: &[usize]) -> Vec<u32> {
    let mut shown: BTreeSet<usize> = why.iter().copied().collect();
    for i in (0..rounds).rev() {
        if shown.len() >= SHOWN_ROUNDS {
            break;
        }
        shown.insert(i);
    }
    shown
        .into_iter()
        .filter_map(|i| u32::try_from(i).ok())
        .collect()
}

// MARK: Scores

fn count<T>(items: impl Iterator<Item = T>) -> u32 {
    u32::try_from(items.count()).unwrap_or(u32::MAX)
}

fn tally(marks: impl Iterator<Item = TryMark>) -> StatsTally {
    let mut t = StatsTally::default();
    for m in marks {
        t.answered = t.answered.saturating_add(1);
        match m {
            TryMark::Right => t.right = t.right.saturating_add(1),
            TryMark::SoClose => t.so_close = t.so_close.saturating_add(1),
            TryMark::Missed => {}
        }
    }
    let percent = (u64::from(t.right) * 100).checked_div(u64::from(t.answered));
    t.percent = percent.map_or(0, |p| p as u32);
    t
}

/// The mastery a tally shows, given whether there's enough to say.
fn mastery(tally: StatsTally, enough: bool) -> Mastery {
    if tally.answered == 0 {
        return Mastery::NotAsked;
    }
    if !enough {
        return Mastery::NotEnough;
    }
    match quiz_stars(tally.right, tally.answered) {
        3 => Mastery::Strong,
        2 => Mastery::GettingThere,
        _ => Mastery::NeedsPractice,
    }
}

/// The whole place's score, taking one try from each round.
fn place_score(
    questions: &BTreeMap<QuestionKey, Vec<Round>>,
    pick: fn(&Round) -> TryMark,
) -> StatsScore {
    let tally = tally(questions.values().flatten().map(pick));
    let countries: BTreeSet<&str> = questions.keys().map(|(country, _)| *country).collect();
    let enough =
        tally.answered >= CONTINENT_MIN_ANSWERS && countries.len() >= CONTINENT_MIN_COUNTRIES;
    StatsScore {
        tally,
        mastery: mastery(tally, enough),
    }
}

fn country_stats(
    answers: &[StatsAnswer],
    countries: &[StatsCountry],
    questions: &BTreeMap<QuestionKey, Vec<Round>>,
) -> Vec<CountryStats> {
    let mut last_asked: BTreeMap<&str, i32> = BTreeMap::new();
    for a in answers {
        let day = game_day(a.answered_at);
        last_asked
            .entry(&a.country_id)
            .and_modify(|d| *d = day.max(*d))
            .or_insert(day);
    }
    let score = |rounds: &[&Round], pick: fn(&Round) -> TryMark| {
        let tally = tally(rounds.iter().map(|r| pick(r)));
        StatsScore {
            tally,
            mastery: mastery(tally, tally.answered >= COUNTRY_MIN_ANSWERS),
        }
    };
    countries
        .iter()
        .filter(|c| c.independent || last_asked.contains_key(c.id.as_str()))
        .map(|c| {
            let kinds: Vec<(AskedAbout, &Vec<Round>)> = KINDS
                .iter()
                .enumerate()
                .filter_map(|(i, kind)| Some((*kind, questions.get(&(c.id.as_str(), i))?)))
                .collect();
            let all: Vec<&Round> = kinds.iter().flat_map(|(_, rounds)| rounds.iter()).collect();
            CountryStats {
                country_id: c.id.clone(),
                first_try: score(&all, Round::first),
                after_practice: score(&all, Round::last),
                last_asked: last_asked.get(c.id.as_str()).copied(),
                kinds: kinds
                    .into_iter()
                    .map(|(kind, rounds)| KindStats {
                        kind,
                        first_try: tally(rounds.iter().map(Round::first)),
                        after_practice: tally(rounds.iter().map(Round::last)),
                        rounds: rounds.iter().map(Round::record).collect(),
                    })
                    .collect(),
            }
        })
        .collect()
}

/// First tries in the last 30 game days against the 30 before.
fn trend(questions: &BTreeMap<QuestionKey, Vec<Round>>, today: i32) -> Trend {
    let today = i64::from(today);
    let first_tries = |days: Days| {
        tally(
            questions
                .values()
                .flatten()
                .filter(|r| days.contain(r.day()))
                .map(Round::first),
        )
    };
    let recent = first_tries(Days::thirty_ending(today));
    let before = first_tries(Days::thirty_ending(
        today - i64::from(IMPROVEMENT_WINDOW_DAYS),
    ));
    // Whether `b` is at least TREND_MIN_CHANGE points above `a`, from the
    // counts: the rounded percentages can be off by most of a point.
    let above = |b: StatsTally, a: StatsTally| {
        let share = |x: StatsTally, y: StatsTally| u128::from(x.right) * u128::from(y.answered);
        let all = u128::from(a.answered) * u128::from(b.answered);
        100 * share(b, a) >= 100 * share(a, b) + u128::from(TREND_MIN_CHANGE) * all
    };
    let direction = if recent.answered < TREND_MIN_ANSWERS || before.answered < TREND_MIN_ANSWERS {
        TrendDirection::NotEnough
    } else if above(recent, before) {
        TrendDirection::Up
    } else if above(before, recent) {
        TrendDirection::Down
    } else {
        TrendDirection::AboutTheSame
    };
    Trend {
        before,
        recent,
        direction,
    }
}

// MARK: Learning

/// `questions` has the window's rounds; `every_question` all of them, as a
/// question that came back in the window may have been picked up before it.
fn learning(
    questions: &BTreeMap<QuestionKey, Vec<Round>>,
    every_question: &BTreeMap<QuestionKey, Vec<Round>>,
    days: Days,
) -> Learning {
    let mut out = Learning::default();
    // Each question with when it was last tried, newest first (then by
    // country and kind, so the order is stable).
    let mut newest_first: Vec<(&QuestionKey, &Vec<Round>)> = questions.iter().collect();
    newest_first.sort_by_key(|(_, rounds)| {
        let latest = rounds.iter().flat_map(|r| &r.tries).map(|t| t.at).max();
        Reverse(latest)
    });
    for (&(country, kind), rounds) in newest_first {
        let Some(latest) = rounds.last() else {
            continue;
        };
        let counter = match latest.label() {
            RoundLabel::KnewIt => &mut out.counts.knew_it,
            RoundLabel::PickedUp { .. } => &mut out.counts.picked_up,
            RoundLabel::StillLearning => &mut out.counts.still_learning,
            RoundLabel::Wobbly => &mut out.counts.wobbly,
            RoundLabel::MissedOnce => &mut out.counts.missed_once,
        };
        *counter += 1;

        let misses: u32 = rounds.iter().map(Round::misses).sum();
        let question = |rounds: Vec<&Round>, why: &[usize]| LearningQuestion {
            country_id: country.to_string(),
            kind: KINDS[kind],
            misses,
            shown: shown_rounds(rounds.len(), why),
            rounds: rounds.into_iter().map(Round::record).collect(),
        };
        // How it went the last time it came back after being picked up. Its
        // rounds go back to that one, even if it's before the window.
        let all = &every_question[&(country, kind)];
        if let Some((learned, back)) = latest_comeback(all, days) {
            let kept: Vec<usize> = (0..all.len())
                .filter(|i| (learned..=back).contains(i) || days.contain(all[*i].day()))
                .collect();
            let why: Vec<usize> = (0..kept.len())
                .filter(|k| kept[*k] == learned || kept[*k] == back)
                .collect();
            let came_back = question(kept.iter().map(|i| &all[*i]).collect(), &why);
            match all[back].first() {
                TryMark::Right => out.stuck.push(came_back),
                _ => out.slipped.push(came_back),
            }
        }
        if misses >= SLOW_MIN_MISSES {
            // The latest rounds that make up enough misses.
            let mut seen = 0;
            let why: Vec<usize> = (0..rounds.len())
                .rev()
                .filter(|i| rounds[*i].misses() > 0)
                .take_while(|i| {
                    let more = seen < SLOW_MIN_MISSES;
                    seen += rounds[*i].misses();
                    more
                })
                .collect();
            out.slow.push(question(rounds.iter().collect(), &why));
        } else if let Some(i) = rounds
            .iter()
            .rposition(|r| r.label() == RoundLabel::PickedUp { on_try: 2 })
        {
            out.quick.push(question(rounds.iter().collect(), &[i]));
        }
    }
    // Stable, so equal ones stay newest first.
    out.slow.sort_by_key(|q| Reverse(q.misses));
    out
}

// MARK: Mix-ups and help

/// Pairs confused at least [`MIXUP_MIN_TIMES`], with either country here.
/// Languages are left out: a picked one belongs to no single country.
fn mix_ups(answers: &[StatsAnswer], here: &BTreeSet<&str>, days: Days) -> Vec<MixUp> {
    let mut pairs: BTreeMap<(&str, &str), [u32; 4]> = BTreeMap::new();
    for a in answers {
        let asked = a.country_id.as_str();
        let Some(picked) = a.picked_country_id.as_deref() else {
            continue;
        };
        if a.right || picked == asked || !days.contain(game_day(a.answered_at)) {
            continue;
        }
        if here.contains(asked) || here.contains(picked) {
            let pair = (asked.min(picked), asked.max(picked));
            pairs.entry(pair).or_default()[kind_index(a.kind)] += 1;
        }
    }
    let mut found: Vec<MixUp> = pairs
        .into_iter()
        .map(|((a, b), [names, capitals, _, flags])| MixUp {
            country_a: a.to_string(),
            country_b: b.to_string(),
            times: names + capitals + flags,
            names,
            capitals,
            flags,
        })
        .filter(|m| m.times >= MIXUP_MIN_TIMES)
        .collect();
    // Stable, so equal ones stay in order of their ids.
    found.sort_by_key(|m| Reverse(m.times));
    found
}

fn flag_help<'a>(answers: impl Iterator<Item = &'a StatsAnswer>) -> FlagHelp {
    let mut help = FlagHelp::default();
    let note = |tally: &mut HelpUse, shown: Option<bool>| {
        if let Some(shown) = shown {
            tally.known += 1;
            tally.used += u32::from(shown);
        }
    };
    for a in answers.filter(|a| a.kind == AskedAbout::Flag) {
        help.answered += 1;
        help.picked_from_four += u32::from(a.picked_from_four);
        note(&mut help.colours, a.colours_shown);
        note(&mut help.outline, a.outline_shown);
    }
    help
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    /// Noon US Eastern on 2026-12-21, game day 20_808 (checked in board.rs).
    const NOON_TODAY: i64 = 1_797_872_400;
    const DAY: i64 = 86_400;
    const PLACE: [&str; 5] = ["BE", "DE", "FR", "NE", "NG"];

    fn today() -> i32 {
        game_day(NOON_TODAY)
    }

    /// One try at a country's name, `days_ago` game days before today, a
    /// minute after the try before it.
    fn answer(country: &str, round: &str, attempt: u32, right: bool, days_ago: i64) -> StatsAnswer {
        StatsAnswer {
            country_id: country.into(),
            kind: AskedAbout::Name,
            round: round.into(),
            attempt_number: attempt,
            right,
            so_close: false,
            picked_country_id: None,
            picked_from_four: false,
            colours_shown: None,
            outline_shown: None,
            answered_at: NOON_TODAY - days_ago * DAY + i64::from(attempt) * 60,
        }
    }

    /// One round, a character per try: ✓ right, ✗ missed, ~ so close.
    fn tries(country: &str, round: &str, marks: &str, days_ago: i64) -> Vec<StatsAnswer> {
        marks
            .chars()
            .zip(1..)
            .map(|(mark, attempt)| StatsAnswer {
                so_close: mark == '~',
                ..answer(country, round, attempt, mark == '✓', days_ago)
            })
            .collect()
    }

    /// `right` right and `wrong` wrong first tries, each its own round.
    fn many(country: &str, right: u32, wrong: u32, days_ago: i64) -> Vec<StatsAnswer> {
        (0..right + wrong)
            .map(|i| {
                let round = format!("{days_ago}-{i}");
                StatsAnswer {
                    answered_at: NOON_TODAY - days_ago * DAY + i64::from(i),
                    ..answer(country, &round, 1, i < right, days_ago)
                }
            })
            .collect()
    }

    /// A wrong pick of `picked` when asked about `asked`.
    fn confused(asked: &str, picked: &str, round: &str, kind: AskedAbout) -> StatsAnswer {
        StatsAnswer {
            kind,
            picked_country_id: Some(picked.into()),
            ..answer(asked, round, 1, false, 0)
        }
    }

    fn places(ids: &[&str]) -> Vec<StatsCountry> {
        ids.iter()
            .map(|id| StatsCountry {
                id: (*id).into(),
                independent: true,
            })
            .collect()
    }

    fn windowed(answers: Vec<StatsAnswer>, window: StatsWindow) -> KidStats {
        kid_stats(answers, places(&PLACE), window, today())
    }

    fn stats(answers: Vec<StatsAnswer>) -> KidStats {
        windowed(answers, StatsWindow::AllTime)
    }

    fn country<'a>(stats: &'a KidStats, id: &str) -> &'a CountryStats {
        stats.countries.iter().find(|c| c.country_id == id).unwrap()
    }

    /// The rounds of FR's name question.
    fn rounds(answers: Vec<StatsAnswer>) -> Vec<QuestionRound> {
        country(&stats(answers), "FR").kinds[0].rounds.clone()
    }

    fn ids(list: &[LearningQuestion]) -> Vec<&str> {
        list.iter().map(|q| q.country_id.as_str()).collect()
    }

    fn right_of(tally: StatsTally) -> (u32, u32) {
        (tally.right, tally.answered)
    }

    // Round labels

    #[test]
    fn each_pattern_of_tries_has_its_label() {
        use RoundLabel::*;
        for (marks, expected) in [
            ("✓", KnewIt),
            ("✓✓✓", KnewIt),
            ("✗✓", PickedUp { on_try: 2 }),
            ("✗✓✓", PickedUp { on_try: 2 }),
            ("✗✗✓", PickedUp { on_try: 3 }),
            ("✗✓✗✓", PickedUp { on_try: 4 }),
            ("✗✗✗", StillLearning),
            ("✗✓✗", StillLearning),
            ("✓✗✓", Wobbly),
            ("✓✗✗", Wobbly),
            ("✗", MissedOnce),
            ("~", MissedOnce),
            ("~✓", PickedUp { on_try: 2 }),
            ("✓~", Wobbly),
            ("✗~", StillLearning),
        ] {
            let got = rounds(tries("FR", "q", marks, 0));
            assert_eq!(got.len(), 1, "{marks}");
            assert_eq!(got[0].label, expected, "{marks}");
        }
    }

    #[test]
    fn tries_go_by_attempt_number_whatever_order_they_arrive_in() {
        let mut answers = tries("FR", "q", "✗~✓", 0);
        answers.reverse();
        answers.swap(0, 1);
        let got = rounds(answers);
        assert_eq!(
            got[0].tries,
            vec![TryMark::Missed, TryMark::SoClose, TryMark::Right]
        );
        assert_eq!(got[0].label, RoundLabel::PickedUp { on_try: 3 });
    }

    // Rounds and tallies

    #[test]
    fn retakes_count_once_on_first_tries_and_once_after_practice() {
        let s = stats(tries("FR", "q", "✗✗✓", 0));
        assert_eq!(right_of(s.first_try.tally), (0, 1));
        assert_eq!(right_of(s.after_practice.tally), (1, 1));
        let fr = country(&s, "FR");
        assert_eq!(right_of(fr.kinds[0].first_try), (0, 1));
        assert_eq!(right_of(fr.kinds[0].after_practice), (1, 1));
    }

    #[test]
    fn so_close_is_counted_apart_from_right() {
        let s = stats(tries("FR", "q", "~", 0));
        let t = s.first_try.tally;
        assert_eq!((t.right, t.so_close, t.answered, t.percent), (0, 1, 1, 0));
    }

    #[test]
    fn a_quiz_coming_up_again_is_a_new_round() {
        let mut answers = tries("FR", "first time", "✗✓", 10);
        answers.extend(tries("FR", "second time", "✓", 2));
        let got = rounds(answers.clone());
        assert_eq!(got.len(), 2);
        assert_eq!(got[0].day, today() - 10);
        assert_eq!(got[1].day, today() - 2);
        assert_eq!(right_of(stats(answers).first_try.tally), (1, 2));
    }

    #[test]
    fn each_kind_of_question_is_followed_on_its_own_in_quiz_order() {
        let mut answers = tries("FR", "q", "✓", 0);
        for kind in [AskedAbout::Flag, AskedAbout::Language, AskedAbout::Capital] {
            answers.push(StatsAnswer {
                kind,
                ..answer("FR", "q", 1, false, 0)
            });
        }
        let s = stats(answers);
        let kinds: Vec<AskedAbout> = country(&s, "FR").kinds.iter().map(|k| k.kind).collect();
        assert_eq!(
            kinds,
            vec![
                AskedAbout::Name,
                AskedAbout::Capital,
                AskedAbout::Language,
                AskedAbout::Flag
            ]
        );
        assert_eq!(right_of(country(&s, "FR").first_try.tally), (1, 4));
    }

    #[test]
    fn a_round_without_its_first_sitting_is_ignored() {
        let s = stats(vec![answer("FR", "q", 2, true, 0)]);
        assert_eq!(s.first_try.mastery, Mastery::NotAsked);
        assert_eq!(s.after_practice.tally, StatsTally::default());
        assert!(country(&s, "FR").kinds.is_empty());
        assert_eq!(s.learning, Learning::default());
    }

    // Did it stick?

    fn first_stick(later: &str, later_days_ago: i64) -> Stick {
        let mut answers = tries("FR", "learned", "✗✓", 5);
        answers.extend(tries("FR", "again", later, later_days_ago));
        rounds(answers)[0].stick
    }

    #[test]
    fn the_next_days_first_try_says_whether_it_stuck() {
        assert_eq!(rounds(tries("FR", "q", "✗✓", 5))[0].stick, Stick::NotYet);
        assert_eq!(first_stick("✓", 4), Stick::Stuck);
        assert_eq!(first_stick("✓✗", 4), Stick::Stuck);
        assert_eq!(first_stick("✗✓", 4), Stick::Slipped);
        assert_eq!(first_stick("~", 4), Stick::Slipped);
    }

    #[test]
    fn a_round_that_was_not_picked_up_has_nothing_to_stick() {
        for marks in ["✓", "✗", "✗✗", "✓✗"] {
            let mut answers = tries("FR", "a", marks, 5);
            answers.extend(tries("FR", "b", "✓", 1));
            assert_eq!(rounds(answers)[0].stick, Stick::NotYet, "{marks}");
        }
    }

    /// Picked up today, then a different quiz asks it at `seconds` past noon.
    fn stick_at(seconds: i64) -> Stick {
        let mut answers = tries("FR", "learned", "✗✓", 0);
        answers.push(StatsAnswer {
            answered_at: NOON_TODAY + seconds,
            ..answer("FR", "other quiz", 1, false, 0)
        });
        rounds(answers)[0].stick
    }

    #[test]
    fn only_a_later_game_day_counts_and_it_starts_at_11_pm_eastern() {
        let eleven_pm = 11 * 3_600;
        assert_eq!(stick_at(eleven_pm - 1), Stick::NotYet);
        assert_eq!(stick_at(eleven_pm), Stick::Slipped);
    }

    #[test]
    fn a_same_day_comeback_is_skipped_for_the_next_days() {
        let mut answers = tries("FR", "learned", "✗✓", 5);
        answers.push(StatsAnswer {
            answered_at: NOON_TODAY - 5 * DAY + 3_600,
            ..answer("FR", "same day", 1, false, 5)
        });
        answers.extend(tries("FR", "next day", "✓", 4));
        assert_eq!(rounds(answers)[0].stick, Stick::Stuck);
    }

    #[test]
    fn a_round_is_never_its_own_comeback_even_if_the_clock_moved_back() {
        let mut answers = tries("FR", "q", "✗✓", 0);
        answers[1].answered_at -= DAY;
        assert_eq!(rounds(answers)[0].stick, Stick::NotYet);
    }

    // Mastery

    #[test]
    fn mastery_cuts_off_at_90_and_60_percent() {
        for (right, wrong, percent, expected) in [
            (9, 1, 90, Mastery::Strong),
            (8, 1, 88, Mastery::GettingThere),
            (53, 6, 89, Mastery::GettingThere),
            (3, 2, 60, Mastery::GettingThere),
            (10, 7, 58, Mastery::NeedsPractice),
            (0, 3, 0, Mastery::NeedsPractice),
        ] {
            let s = stats(many("FR", right, wrong, 0));
            let got = country(&s, "FR").first_try;
            assert_eq!((got.tally.percent, got.mastery), (percent, expected));
        }
    }

    #[test]
    fn a_country_needs_three_answers() {
        let s = stats(many("FR", 2, 0, 0));
        assert_eq!(country(&s, "FR").first_try.mastery, Mastery::NotEnough);
        assert_eq!(country(&s, "DE").first_try.mastery, Mastery::NotAsked);
        let s = stats(many("FR", 3, 0, 0));
        assert_eq!(country(&s, "FR").first_try.mastery, Mastery::Strong);
    }

    #[test]
    fn a_region_needs_six_answers_from_two_countries() {
        let region = |fr, de| {
            let mut answers = many("FR", fr, 0, 0);
            answers.extend(many("DE", de, 0, 1));
            stats(answers).first_try.mastery
        };
        assert_eq!(region(0, 0), Mastery::NotAsked);
        assert_eq!(region(6, 0), Mastery::NotEnough);
        assert_eq!(region(4, 1), Mastery::NotEnough);
        assert_eq!(region(5, 1), Mastery::Strong);
    }

    #[test]
    fn mastery_has_a_first_try_view_and_an_after_practice_view() {
        let answers: Vec<StatsAnswer> = ["a", "b", "c"]
            .iter()
            .flat_map(|q| tries("FR", q, "✗✓", 0))
            .collect();
        let s = stats(answers);
        let fr = country(&s, "FR");
        assert_eq!(fr.first_try.mastery, Mastery::NeedsPractice);
        assert_eq!(fr.after_practice.mastery, Mastery::Strong);
    }

    // Window and trend

    #[test]
    fn the_last_30_days_are_today_and_the_29_before() {
        let count = |days_ago| {
            let s = windowed(tries("FR", "q", "✓", days_ago), StatsWindow::Last30Days);
            s.first_try.tally.answered
        };
        assert_eq!(count(0), 1);
        assert_eq!(count(29), 1);
        assert_eq!(count(30), 0);
        assert_eq!(count(-1), 0);
    }

    #[test]
    fn last_asked_ignores_the_window() {
        let s = windowed(tries("FR", "q", "✓", 100), StatsWindow::Last30Days);
        assert_eq!(country(&s, "FR").last_asked, Some(today() - 100));
        assert_eq!(country(&s, "FR").first_try.mastery, Mastery::NotAsked);
        assert_eq!(country(&s, "DE").last_asked, None);
    }

    #[test]
    fn stick_is_worked_out_before_the_window_is_applied() {
        // Picked up inside the window; the comeback is after "today".
        let mut answers = tries("FR", "learned", "✗✓", 1);
        answers.extend(tries("FR", "again", "✓", -1));
        let s = windowed(answers, StatsWindow::Last30Days);
        let got = &country(&s, "FR").kinds[0].rounds;
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].stick, Stick::Stuck);
    }

    #[test]
    fn a_comeback_in_the_window_counts_even_if_it_was_learned_before() {
        for (again, stuck, slipped) in [("✓", vec!["FR"], vec![]), ("✗", vec![], vec!["FR"])] {
            let mut answers = tries("FR", "learned", "✗✓", 40);
            answers.extend(tries("FR", "again", again, 1));
            let got = windowed(answers, StatsWindow::Last30Days).learning;
            assert_eq!(ids(&got.stuck), stuck);
            assert_eq!(ids(&got.slipped), slipped);
            // It shows where it was picked up, but only the window is counted.
            let q = got.stuck.iter().chain(&got.slipped).next().unwrap();
            assert_eq!(q.rounds.len(), 2);
            assert_eq!(q.misses, u32::from(again == "✗"));
        }
    }

    #[test]
    fn a_stuck_question_keeps_the_rounds_before_it_was_picked_up() {
        let mut answers = tries("FR", "first", "✗", 9);
        answers.extend(tries("FR", "learned", "✗✓", 6));
        answers.extend(tries("FR", "again", "✓", 1));
        let got = stats(answers).learning;
        assert_eq!(got.stuck[0].rounds.len(), 3);
    }

    /// One question's history, a round every other day up to today.
    fn history(rounds: &[&str]) -> Learning {
        let answers = rounds.iter().rev().enumerate().flat_map(|(i, marks)| {
            tries("FR", &format!("r{i}"), marks, 2 * i64::try_from(i).unwrap())
        });
        stats(answers.collect()).learning
    }

    #[test]
    fn stuck_and_slipped_go_by_the_last_time_it_came_back() {
        // Missed once after being picked up, but known ever since.
        let got = history(&["✗✓", "✗", "✓", "✓", "✓"]);
        assert_eq!((got.stuck.len(), got.slipped.len()), (1, 0));
        // The row shows where it was picked up and the last time.
        assert_eq!(got.stuck[0].shown, vec![0, 3, 4]);

        // Known once after being picked up, but missed since.
        let got = history(&["✗✓", "✓", "✗", "✗"]);
        assert_eq!((got.stuck.len(), got.slipped.len()), (0, 1));
        assert_eq!(got.slipped[0].shown, vec![0, 2, 3]);

        // Picked up again after slipping: it hasn't come back since.
        let got = history(&["✗✓", "✗✓"]);
        assert_eq!((got.stuck.len(), got.slipped.len()), (0, 1));
    }

    #[test]
    fn coming_up_again_the_same_day_is_not_a_comeback() {
        for later in ["✓", "✗"] {
            let mut answers = tries("FR", "learned", "✗✓", 0);
            answers.extend(
                tries("FR", "later", later, 0)
                    .into_iter()
                    .map(|a| StatsAnswer {
                        answered_at: a.answered_at + 3_600,
                        ..a
                    }),
            );
            let got = stats(answers).learning;
            assert!(got.stuck.is_empty() && got.slipped.is_empty(), "{later}");
        }
    }

    #[test]
    fn a_row_shows_the_rounds_that_put_the_question_on_its_list() {
        let got = history(&["✗✓", "✓", "✓", "✓", "✓"]);
        assert_eq!(got.quick[0].shown, vec![0, 3, 4]);
        let got = history(&["✗", "✗", "✓", "✓", "✓"]);
        assert_eq!(got.slow[0].shown, vec![0, 1, 4]);
        // The latest that make up two misses, not every round with one.
        let got = history(&["✗✗", "✗✗", "✓", "✓", "✓"]);
        assert_eq!(got.slow[0].shown, vec![1, 3, 4]);
        let got = history(&["✗✗"]);
        assert_eq!(got.slow[0].shown, vec![0]);
    }

    #[test]
    fn a_round_dated_after_today_neither_joins_nor_pushes_out_a_row() {
        let mut answers = tries("FR", "learned", "✗✓", 40);
        answers.extend(tries("FR", "older", "✓", 35));
        answers.extend(tries("FR", "in", "✓", 5));
        answers.extend(tries("FR", "again", "✓", 1));
        answers.extend(tries("FR", "future", "✗", -3));
        let got = windowed(answers, StatsWindow::Last30Days).learning;
        assert!(got.slipped.is_empty());
        let marks: Vec<i32> = got.stuck[0].rounds.iter().map(|r| r.day).collect();
        let t = today();
        assert_eq!(marks, vec![t - 40, t - 35, t - 5, t - 1]);
    }

    #[test]
    fn an_older_slip_gives_way_to_a_right_first_try_in_the_window() {
        let mut answers = tries("FR", "learned", "✗✓", 50);
        answers.extend(tries("FR", "again", "✗", 40));
        answers.extend(tries("FR", "now", "✓", 1));
        let got = windowed(answers, StatsWindow::Last30Days).learning;
        assert_eq!(ids(&got.stuck), vec!["FR"]);
        assert!(got.slipped.is_empty());
    }

    #[test]
    fn the_trend_compares_exact_shares_not_rounded_percentages() {
        // 66.7% to 71.4% is 4.8 points, though it shows as 66% and 71%.
        assert_eq!(
            trend_of((4, 2), (5, 2)).direction,
            TrendDirection::AboutTheSame
        );
        assert_eq!(
            trend_of((5, 2), (4, 2)).direction,
            TrendDirection::AboutTheSame
        );
    }

    fn trend_of(before: (u32, u32), recent: (u32, u32)) -> Trend {
        let mut answers = many("FR", before.0, before.1, 45);
        answers.extend(many("FR", recent.0, recent.1, 5));
        windowed(answers, StatsWindow::Last30Days).trend
    }

    #[test]
    fn the_trend_compares_two_30_day_halves_whatever_the_window() {
        let t = trend_of((3, 3), (6, 0));
        assert_eq!(right_of(t.before), (3, 6));
        assert_eq!(right_of(t.recent), (6, 6));
        assert_eq!(t.direction, TrendDirection::Up);

        let mut answers = many("FR", 1, 0, 0);
        answers.extend(many("FR", 1, 0, 29));
        answers.extend(many("FR", 0, 1, 30));
        answers.extend(many("FR", 0, 1, 59));
        answers.extend(many("FR", 0, 1, 60));
        let t = stats(answers).trend;
        assert_eq!(right_of(t.recent), (2, 2));
        assert_eq!(right_of(t.before), (0, 2));
    }

    #[test]
    fn the_trend_needs_six_first_tries_in_each_half() {
        assert_eq!(
            trend_of((5, 0), (6, 0)).direction,
            TrendDirection::NotEnough
        );
        assert_eq!(
            trend_of((6, 0), (5, 0)).direction,
            TrendDirection::NotEnough
        );
        assert_eq!(
            trend_of((6, 0), (6, 0)).direction,
            TrendDirection::AboutTheSame
        );
    }

    #[test]
    fn five_points_either_way_is_a_change_and_four_is_not() {
        use TrendDirection::*;
        // 50% against 55%, then against 54%.
        assert_eq!(trend_of((10, 10), (11, 9)).direction, Up);
        assert_eq!(trend_of((11, 9), (10, 10)).direction, Down);
        assert_eq!(trend_of((50, 50), (54, 46)).direction, AboutTheSame);
        assert_eq!(trend_of((54, 46), (50, 50)).direction, AboutTheSame);
    }

    // Which countries

    #[test]
    fn countries_keep_their_order_and_territories_wait_to_be_asked() {
        let mut list = places(&["NG", "FR", "DE"]);
        list[1].independent = false;
        let listed = |answers| {
            kid_stats(answers, list.clone(), StatsWindow::AllTime, today())
                .countries
                .into_iter()
                .map(|c| c.country_id)
                .collect::<Vec<_>>()
        };
        assert_eq!(listed(vec![]), ["NG", "DE"]);
        assert_eq!(listed(tries("FR", "q", "✓", 0)), ["NG", "FR", "DE"]);
    }

    #[test]
    fn answers_outside_the_place_do_not_count() {
        let mut answers = many("JP", 0, 8, 0);
        answers.extend(many("JP", 8, 0, 40));
        answers.push(StatsAnswer {
            kind: AskedAbout::Flag,
            ..answer("JP", "flag", 1, false, 0)
        });
        let s = stats(answers);
        assert_eq!(s, stats(vec![]));
    }

    // Learning

    #[test]
    fn questions_are_counted_by_their_latest_round() {
        let mut answers = tries("FR", "old", "✗", 9);
        answers.extend(tries("FR", "new", "✓", 1));
        answers.extend(tries("DE", "q", "✗✓", 1));
        answers.extend(tries("BE", "q", "✗✗", 1));
        answers.extend(tries("NE", "q", "✓✗", 1));
        answers.extend(tries("NG", "q", "✗", 1));
        assert_eq!(
            stats(answers).learning.counts,
            LearningCounts {
                knew_it: 1,
                picked_up: 1,
                still_learning: 1,
                wobbly: 1,
                missed_once: 1,
            }
        );
    }

    #[test]
    fn one_miss_then_right_on_try_two_is_quick_and_two_misses_are_slow() {
        let mut answers = tries("FR", "q", "✗✓✓", 2);
        answers.extend(tries("DE", "q", "✗✗✓", 2));
        answers.extend(tries("BE", "q", "✗", 2));
        // One quick round, but missed again another time.
        answers.extend(tries("NE", "a", "✗✓", 8));
        answers.extend(tries("NE", "b", "✗", 1));
        // One miss, but not right on try 2.
        answers.extend(tries("NG", "q", "✓✗", 2));
        let l = stats(answers).learning;
        assert_eq!(ids(&l.quick), ["FR"]);
        assert_eq!(ids(&l.slow), ["NE", "DE"]);
        assert_eq!((l.slow[0].misses, l.slow[0].rounds.len()), (2, 2));
    }

    #[test]
    fn the_slowest_come_first_and_ties_newest_first() {
        let mut answers = tries("BE", "q", "✗✗", 9);
        answers.extend(tries("DE", "q", "✗✗✗", 20));
        answers.extend(tries("FR", "q", "✗~", 3));
        let l = stats(answers).learning;
        assert_eq!(ids(&l.slow), ["DE", "FR", "BE"]);
    }

    #[test]
    fn quick_stuck_and_slipped_are_newest_first() {
        let mut answers = Vec::new();
        for (id, days_ago, later) in [
            ("BE", 9, "✓"),
            ("DE", 7, "✓"),
            ("FR", 8, "✗"),
            ("NE", 6, "✗"),
        ] {
            answers.extend(tries(id, "learned", "✗✓", days_ago));
            answers.extend(tries(id, "again", later, days_ago - 5));
        }
        let l = stats(answers).learning;
        assert_eq!(ids(&l.stuck), ["DE", "BE"]);
        assert_eq!(ids(&l.slipped), ["NE", "FR"]);
        assert_eq!(ids(&l.quick), ["DE", "BE"]);
        assert_eq!(ids(&l.slow), ["NE", "FR"]);
    }

    #[test]
    fn the_latest_comeback_decides_stuck_or_slipped() {
        let mut answers = tries("FR", "a", "✗✓", 9);
        answers.extend(tries("FR", "b", "✗✓", 6));
        answers.extend(tries("FR", "c", "✓", 3));
        let l = stats(answers).learning;
        assert_eq!(ids(&l.stuck), ["FR"]);
        assert!(l.slipped.is_empty());
    }

    // Mix-ups

    #[test]
    fn a_mix_up_adds_both_directions_every_try_and_every_kind() {
        let answers = vec![
            confused("NG", "NE", "a", AskedAbout::Name),
            confused("NE", "NG", "b", AskedAbout::Capital),
            StatsAnswer {
                attempt_number: 3,
                ..confused("NE", "NG", "c", AskedAbout::Flag)
            },
        ];
        assert_eq!(
            stats(answers).mix_ups,
            vec![MixUp {
                country_a: "NE".into(),
                country_b: "NG".into(),
                times: 3,
                names: 1,
                capitals: 1,
                flags: 1,
            }]
        );
    }

    #[test]
    fn once_is_not_a_mix_up_and_right_or_unknown_picks_do_not_count() {
        let once = confused("NE", "NG", "a", AskedAbout::Name);
        let right = StatsAnswer {
            right: true,
            ..confused("NE", "NG", "b", AskedAbout::Name)
        };
        let drawn = StatsAnswer {
            picked_country_id: None,
            ..confused("NE", "NG", "c", AskedAbout::Flag)
        };
        let own = confused("NE", "NE", "d", AskedAbout::Name);
        assert!(stats(vec![once, right, drawn, own]).mix_ups.is_empty());
    }

    #[test]
    fn a_mix_up_needs_either_country_in_the_place() {
        let pair = |asked, picked| {
            vec![
                confused(asked, picked, "a", AskedAbout::Name),
                confused(asked, picked, "b", AskedAbout::Name),
            ]
        };
        assert_eq!(stats(pair("FR", "JP")).mix_ups.len(), 1);
        assert_eq!(stats(pair("JP", "FR")).mix_ups.len(), 1);
        assert!(stats(pair("JP", "KR")).mix_ups.is_empty());
    }

    #[test]
    fn mix_ups_are_most_frequent_first_then_by_id_and_keep_to_the_window() {
        let mut answers = Vec::new();
        for (asked, picked, times) in [("NG", "NE", 2), ("BE", "DE", 2), ("FR", "DE", 3)] {
            for i in 0..times {
                answers.push(confused(asked, picked, &i.to_string(), AskedAbout::Name));
            }
        }
        let got: Vec<(String, u32)> = stats(answers.clone())
            .mix_ups
            .into_iter()
            .map(|m| (m.country_a, m.times))
            .collect();
        assert_eq!(got, [("DE".into(), 3), ("BE".into(), 2), ("NE".into(), 2)]);
        for a in &mut answers {
            a.answered_at -= 30 * DAY;
        }
        assert!(
            windowed(answers, StatsWindow::Last30Days)
                .mix_ups
                .is_empty()
        );
    }

    #[test]
    fn a_picked_language_is_never_a_mix_up() {
        let language = |round| confused("NE", "NG", round, AskedAbout::Language);
        assert!(stats(vec![language("a"), language("b")]).mix_ups.is_empty());
        // Nor does it add to one.
        let mixed = vec![
            confused("NE", "NG", "c", AskedAbout::Name),
            confused("NE", "NG", "d", AskedAbout::Name),
            language("e"),
        ];
        assert_eq!(stats(mixed).mix_ups[0].times, 2);
    }

    // Flag help

    #[test]
    fn flag_help_counts_every_flag_try_and_only_what_was_recorded() {
        let flag = |attempt, four, colours, outline| StatsAnswer {
            kind: AskedAbout::Flag,
            picked_from_four: four,
            colours_shown: colours,
            outline_shown: outline,
            ..answer("FR", "q", attempt, false, 0)
        };
        let answers = vec![
            flag(1, true, Some(true), None),
            flag(2, false, Some(false), Some(true)),
            flag(3, false, None, None),
            // Not a flag question.
            StatsAnswer {
                picked_from_four: true,
                colours_shown: Some(true),
                outline_shown: Some(true),
                ..answer("FR", "q", 1, false, 0)
            },
        ];
        assert_eq!(
            stats(answers).flag_help,
            FlagHelp {
                answered: 3,
                picked_from_four: 1,
                colours: HelpUse { used: 1, known: 2 },
                outline: HelpUse { used: 1, known: 1 },
            }
        );
    }

    #[test]
    fn flag_help_keeps_to_the_window() {
        let old = StatsAnswer {
            kind: AskedAbout::Flag,
            ..answer("FR", "q", 1, true, 30)
        };
        let s = windowed(vec![old], StatsWindow::Last30Days);
        assert_eq!(s.flag_help, FlagHelp::default());
    }

    // Latest region

    #[test]
    fn the_latest_region_is_where_the_newest_known_answer_was() {
        let regions = vec![vec!["FR".into(), "DE".into()], vec!["NG".into()]];
        let latest = |answers| stats_latest_region(answers, regions.clone());
        assert_eq!(latest(vec![]), None);
        let older = answer("FR", "a", 1, true, 3);
        let newer = answer("NG", "b", 1, false, 1);
        let elsewhere = answer("JP", "c", 1, true, 0);
        assert_eq!(latest(vec![older.clone(), newer.clone()]), Some(1));
        assert_eq!(
            latest(vec![newer, older.clone(), elsewhere.clone()]),
            Some(1)
        );
        assert_eq!(latest(vec![older, elsewhere.clone()]), Some(0));
        assert_eq!(latest(vec![elsewhere]), None);
        // Two in the same second: the same one, whatever the order.
        let (fr, ng) = (answer("FR", "d", 1, true, 0), answer("NG", "d", 1, true, 0));
        assert_eq!(latest(vec![fr.clone(), ng.clone()]), Some(0));
        assert_eq!(latest(vec![ng, fr]), Some(0));
    }

    // Points

    #[test]
    fn points_are_those_of_the_window_and_cancelled_purchases_cost_nothing() {
        let earned = |points, days_ago: i64| EarnedPoints {
            points,
            at: NOON_TODAY - days_ago * DAY,
        };
        let spent = |cost, cancelled, days_ago: i64| SpentPoints {
            purchase: Purchase { cost, cancelled },
            at: NOON_TODAY - days_ago * DAY,
        };
        let points = |window| {
            let b = stats_points(
                vec![earned(100, 0), earned(20, 29), earned(7, 30), earned(3, -1)],
                vec![
                    spent(40, false, 29),
                    spent(50, true, 0),
                    spent(5, false, 30),
                ],
                window,
                today(),
            );
            (b.earned, b.spent, b.net)
        };
        assert_eq!(points(StatsWindow::Last30Days), (120, 40, 80));
        assert_eq!(points(StatsWindow::AllTime), (130, 45, 85));
    }

    // Properties

    fn arb_answer() -> impl Strategy<Value = StatsAnswer> {
        let id = || prop::sample::select(vec!["BE", "DE", "FR", "NE", "NG", "JP"]);
        (
            (id(), 0..KINDS.len(), "[abc]", 1..5u32, 0..70i64),
            (any::<bool>(), any::<bool>(), prop::option::of(id())),
            (any::<bool>(), any::<Option<bool>>(), any::<Option<bool>>()),
        )
            .prop_map(
                |(
                    (country, kind, round, attempt, days_ago),
                    (right, so_close, picked),
                    (four, colours, outline),
                )| StatsAnswer {
                    kind: KINDS[kind],
                    so_close,
                    picked_country_id: picked.map(String::from),
                    picked_from_four: four,
                    colours_shown: colours,
                    outline_shown: outline,
                    ..answer(country, &round, attempt, right, days_ago)
                },
            )
    }

    /// Answers no two of which share a time.
    fn arb_answers() -> impl Strategy<Value = Vec<StatsAnswer>> {
        prop::collection::vec(arb_answer(), 0..60).prop_map(|mut answers| {
            for (i, a) in (0i64..).zip(&mut answers) {
                a.answered_at += i;
            }
            answers
        })
    }

    fn arb_window() -> impl Strategy<Value = StatsWindow> {
        prop::sample::select(vec![StatsWindow::AllTime, StatsWindow::Last30Days])
    }

    fn scores(s: &KidStats) -> Vec<StatsTally> {
        let mut all = vec![
            s.first_try.tally,
            s.after_practice.tally,
            s.trend.before,
            s.trend.recent,
        ];
        for c in &s.countries {
            all.extend([c.first_try.tally, c.after_practice.tally]);
            for k in &c.kinds {
                all.extend([k.first_try, k.after_practice]);
            }
        }
        all
    }

    proptest! {
        #[test]
        fn never_panics(
            mut answers in prop::collection::vec(arb_answer(), 0..30),
            wild in prop::collection::vec((any::<u32>(), any::<i64>()), 30),
            points in prop::collection::vec((any::<i64>(), any::<i64>(), any::<bool>()), 0..10),
            window in arb_window(),
            today in any::<i32>(),
        ) {
            for (a, (attempt, at)) in answers.iter_mut().zip(wild) {
                a.attempt_number = attempt % 3;
                a.answered_at = at;
            }
            kid_stats(answers.clone(), places(&PLACE), window, today);
            stats_latest_region(answers, vec![vec!["FR".into()]]);
            stats_points(
                points.iter().map(|&(points, at, _)| EarnedPoints { points, at }).collect(),
                points
                    .iter()
                    .map(|&(cost, at, cancelled)| SpentPoints {
                        purchase: Purchase { cost, cancelled },
                        at,
                    })
                    .collect(),
                window,
                today,
            );
        }

        #[test]
        fn answer_order_never_changes_the_result(
            (answers, shuffled) in arb_answers()
                .prop_flat_map(|a| (Just(a.clone()), Just(a).prop_shuffle())),
            window in arb_window(),
        ) {
            prop_assert_eq!(windowed(answers, window), windowed(shuffled, window));
        }

        #[test]
        fn the_numbers_hang_together(answers in arb_answers(), window in arb_window()) {
            let s = windowed(answers, window);
            for t in scores(&s) {
                prop_assert!(t.right + t.so_close <= t.answered);
                prop_assert!(t.percent <= 100);
            }
            prop_assert_eq!(s.first_try.tally.answered, s.after_practice.tally.answered);
            for c in &s.countries {
                prop_assert_eq!(c.first_try.tally.answered, c.after_practice.tally.answered);
            }
            let n = s.learning.counts;
            let questions: usize = s.countries.iter().map(|c| c.kinds.len()).sum();
            let counted = n.knew_it + n.picked_up + n.still_learning + n.wobbly + n.missed_once;
            prop_assert_eq!(counted as usize, questions);
            for q in &s.learning.quick {
                prop_assert!(!s.learning.slow.contains(q));
            }
        }

        #[test]
        fn a_retake_never_changes_first_tries(
            answers in arb_answers(),
            retake in arb_answer(),
            window in arb_window(),
        ) {
            let before = windowed(answers.clone(), window);
            let mut more = answers;
            // After every other try, as a retake is.
            more.push(StatsAnswer {
                attempt_number: retake.attempt_number + 4,
                ..retake
            });
            let after = windowed(more, window);
            prop_assert_eq!(before.first_try, after.first_try);
            prop_assert_eq!(before.trend, after.trend);
            for (b, a) in before.countries.iter().zip(&after.countries) {
                prop_assert_eq!(b.first_try, a.first_try);
            }
        }
    }
}
