//! Kid vs. grown-ups (requirements §3.8): a kid's first try at a quiz
//! next to each grown-up's first try at the same quiz, the same time it
//! came up in the queue.
//!
//! Owner's decisions (Dec 2026):
//! - **First tries only:** each player's sitting number 1 in the same run
//!   of the quiz (attempts restart at 1 each time it comes up, §3.4). A
//!   retake never counts, for either side, and an unfinished first try
//!   isn't an entry yet (one with every question answered is finished).
//! - **Hidden unless a grown-up played.** Grown-ups are assumed not to
//!   play, so a grown-up with no finished first try at that run is left
//!   out (never "0" or "not played yet"), and with none there's nothing
//!   to show at all.
//! - **Same questions:** a grown-up's first try counts only if it asked
//!   the same questions for the same points as the kid's: the same
//!   countries, as many questions, the same kinds of question (name,
//!   capital, language, flag: read from the answers, since a finished sitting has
//!   one per question) and the same perfect score. A parent can edit
//!   today's quiz until a kid answers, so a grown-up could have played an
//!   older version.
//! - **Beat** means more first-try points. A tie is a tie (a warm word,
//!   no big celebration). "% right" is shown too but doesn't decide.
//!   Part credit ("so close", a ¾ mirror flag) earns its points but isn't
//!   right, as for the stars and the board.
//! - Grown-ups are listed in a fixed order (oldest profile first), not
//!   ranked; the kid always comes first.
//!
//! Only the kid's own sittings and the grown-ups' are read: any other
//! player's (a sibling's) are ignored, since kids never see each other's
//! scores. Swift fetches only those too.
//!
//! Parents' points stay out of balances, attendance and kids' stats on
//! the Swift side (`Rewards.balance`, `Attendance.logVisit`, the board's
//! per-kid fetch); nothing here feeds them.

use std::cmp::Ordering;
use std::collections::{BTreeMap, BTreeSet};

use crate::rewards::earned_total;

/// A grown-up who may have played, as Swift reads their profile.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct VersusPlayer {
    pub id: String,
    pub name: String,
    /// When the profile was made, in Unix seconds: the display order.
    pub joined_at: i64,
}

/// One quiz sitting (a `QuizAttempt`), the kid's or a grown-up's.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct VersusSitting {
    pub id: String,
    pub player_id: String,
    pub quiz_id: String,
    /// The queue's run number: which time the quiz came up.
    pub run: i64,
    /// 1 for the first sitting in this run, 2 for the retake, …
    pub number: u32,
    /// When it started, in Unix seconds.
    pub started_at: i64,
    /// Every question has been answered.
    pub finished: bool,
    /// Questions it asked, as the quiz was when it started.
    pub question_count: u32,
    /// Countries it asked about, as the quiz was when it started.
    pub country_ids: Vec<String>,
    /// What a perfect first try was worth, as the quiz was when it started
    /// (catches an edit to the points).
    pub perfect_points: i64,
}

/// One answer in a sitting.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct VersusAnswer {
    pub sitting_id: String,
    /// The kind of question ("name", "capital", "language", "flag"); only compared,
    /// never interpreted.
    pub kind: String,
    /// Right as stored (a parent's verdict on a drawn flag included). Part
    /// credit isn't right; it only shows in `points`.
    pub right: bool,
    /// Points awarded (a negative value, only in damaged data, counts as 0).
    pub points: i64,
}

/// How one first try went.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct VersusScore {
    pub points: i64,
    pub right: u32,
    pub questions: u32,
    /// `right` out of `questions`, rounded down; 0 with no questions.
    pub percent_right: u32,
}

/// Who came out ahead between the kid and one grown-up, by points.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum VersusOutcome {
    KidAhead,
    Tied,
    GrownUpAhead,
}

/// One grown-up's first try, next to the kid's.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct VersusGrownUp {
    pub id: String,
    pub name: String,
    pub score: VersusScore,
    pub outcome: VersusOutcome,
    /// How many points apart they are (0 for a tie; never negative).
    pub gap: i64,
}

/// What the end screen celebrates, from the kid's best result.
#[derive(Debug, Clone, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum VersusMood {
    /// Beat at least one grown-up: the celebration.
    BeatAGrownUp,
    /// Beat nobody but tied at least one.
    Tied,
    /// Every grown-up who played is ahead: point forwards, no "you lost".
    /// `nearest_ahead` is the id of the grown-up ahead by the fewest points
    /// ("Mom is 3 points ahead"), the first listed if several are as close.
    Behind { nearest_ahead: String },
}

/// The kid and the grown-ups who played one run of one quiz.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct VersusQuiz {
    pub quiz_id: String,
    pub run: i64,
    pub kid: VersusScore,
    /// Only grown-ups with a matching first try; never empty. Oldest
    /// profile first.
    pub grown_ups: Vec<VersusGrownUp>,
    pub mood: VersusMood,
}

/// The board's "Me vs. grown-ups" tile.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct VersusBoard {
    /// The latest quiz (by the kid's first try) where a grown-up played
    /// too. None: the tile is hidden.
    pub latest: Option<VersusQuiz>,
    /// Quizzes (each run counted once) where the kid beat at least one
    /// grown-up. 0: the line is hidden.
    pub quizzes_won: u32,
}

/// The kid's first try at `quiz_id`'s run `run`, next to each grown-up's.
/// None unless the kid has finished their first try and at least one
/// grown-up has a matching one: the end screen then shows nothing.
#[uniffi::export]
pub fn kid_vs_grownups(
    kid_id: String,
    quiz_id: String,
    run: i64,
    grown_ups: Vec<VersusPlayer>,
    sittings: Vec<VersusSitting>,
    answers: Vec<VersusAnswer>,
) -> Option<VersusQuiz> {
    let table = Table::new(&kid_id, &grown_ups, &sittings, &answers);
    table.compare(&quiz_id, run)
}

/// The board's tile: the latest quiz the kid and a grown-up both played,
/// and how many quizzes the kid beat a grown-up on.
#[uniffi::export]
pub fn versus_board(
    kid_id: String,
    grown_ups: Vec<VersusPlayer>,
    sittings: Vec<VersusSitting>,
    answers: Vec<VersusAnswer>,
) -> VersusBoard {
    let table = Table::new(&kid_id, &grown_ups, &sittings, &answers);
    // Each run the kid completed a first try at, latest first.
    let mut kid_runs: Vec<&VersusSitting> = table
        .first_tries
        .iter()
        .filter(|((player, _, _), _)| *player == kid_id.as_str())
        .map(|(_, sitting)| *sitting)
        .filter(|s| table.is_complete(s))
        .collect();
    kid_runs.sort_by(|a, b| {
        b.started_at
            .cmp(&a.started_at)
            .then_with(|| b.quiz_id.cmp(&a.quiz_id))
            .then_with(|| b.run.cmp(&a.run))
    });
    let compared: Vec<VersusQuiz> = kid_runs
        .iter()
        .filter_map(|s| table.compare(&s.quiz_id, s.run))
        .collect();
    let quizzes_won = compared
        .iter()
        .filter(|q| q.mood == VersusMood::BeatAGrownUp)
        .count();
    VersusBoard {
        latest: compared.into_iter().next(),
        quizzes_won: u32::try_from(quizzes_won).unwrap_or(u32::MAX),
    }
}

/// The kid's and the grown-ups' first tries, indexed, with their answers.
struct Table<'a> {
    kid_id: &'a str,
    /// Grown-ups in display order, without duplicates or the kid.
    grown_ups: Vec<&'a VersusPlayer>,
    /// Each player's first sitting per (quiz, run): sitting number 1, the
    /// earliest started if damaged data holds two.
    first_tries: BTreeMap<(&'a str, &'a str, i64), &'a VersusSitting>,
    /// Answers by sitting id.
    answers: BTreeMap<&'a str, Vec<&'a VersusAnswer>>,
}

impl<'a> Table<'a> {
    fn new(
        kid_id: &'a str,
        grown_ups: &'a [VersusPlayer],
        sittings: &'a [VersusSitting],
        answers: &'a [VersusAnswer],
    ) -> Self {
        let mut seen = BTreeSet::new();
        let mut players: Vec<&VersusPlayer> = grown_ups.iter().filter(|p| p.id != kid_id).collect();
        players.sort_by(|a, b| a.joined_at.cmp(&b.joined_at).then_with(|| a.id.cmp(&b.id)));
        players.retain(|p| seen.insert(p.id.as_str()));

        let wanted: BTreeSet<&str> = players
            .iter()
            .map(|p| p.id.as_str())
            .chain([kid_id])
            .collect();
        let mut first_tries: BTreeMap<(&str, &str, i64), &VersusSitting> = BTreeMap::new();
        for s in sittings
            .iter()
            .filter(|s| s.number == 1 && wanted.contains(s.player_id.as_str()))
        {
            first_tries
                .entry((s.player_id.as_str(), s.quiz_id.as_str(), s.run))
                .and_modify(|kept| {
                    if earlier(s, kept) == Ordering::Less {
                        *kept = s;
                    }
                })
                .or_insert(s);
        }
        let first_ids: BTreeSet<&str> = first_tries.values().map(|s| s.id.as_str()).collect();
        let mut by_sitting: BTreeMap<&str, Vec<&VersusAnswer>> = BTreeMap::new();
        for a in answers
            .iter()
            .filter(|a| first_ids.contains(a.sitting_id.as_str()))
        {
            by_sitting.entry(a.sitting_id.as_str()).or_default().push(a);
        }
        Table {
            kid_id,
            grown_ups: players,
            first_tries,
            answers: by_sitting,
        }
    }

    fn finished_first_try(
        &self,
        player: &str,
        quiz_id: &str,
        run: i64,
    ) -> Option<&'a VersusSitting> {
        self.first_tries
            .get(&(player, quiz_id, run))
            .copied()
            .filter(|s| self.is_complete(s))
    }

    /// Marked finished, or every question answered: leaving with the
    /// close button after the last answer (before "Next") doesn't mark a
    /// sitting finished until the quiz is opened again, which may never
    /// happen once the queue moves on.
    fn is_complete(&self, sitting: &VersusSitting) -> bool {
        let answered = self.answers.get(sitting.id.as_str()).map_or(0, Vec::len);
        sitting.finished
            || (sitting.question_count > 0
                && u32::try_from(answered).unwrap_or(u32::MAX) >= sitting.question_count)
    }

    fn score(&self, sitting: &VersusSitting) -> VersusScore {
        let answers = self
            .answers
            .get(sitting.id.as_str())
            .map(Vec::as_slice)
            .unwrap_or_default();
        let questions = sitting.question_count;
        let right = u32::try_from(answers.iter().filter(|a| a.right).count())
            .unwrap_or(u32::MAX)
            .min(questions);
        let percent_right = if questions == 0 {
            0
        } else {
            // At most 100, since right <= questions.
            u32::try_from(u64::from(right) * 100 / u64::from(questions)).unwrap_or(100)
        };
        VersusScore {
            points: earned_total(answers.iter().map(|a| a.points)),
            right,
            questions,
            percent_right,
        }
    }

    /// The kinds of question a sitting asked, from its answers.
    fn kinds(&self, sitting: &VersusSitting) -> BTreeSet<&'a str> {
        self.answers
            .get(sitting.id.as_str())
            .into_iter()
            .flatten()
            .map(|a| a.kind.as_str())
            .collect()
    }

    fn compare(&self, quiz_id: &str, run: i64) -> Option<VersusQuiz> {
        let kid_try = self.finished_first_try(self.kid_id, quiz_id, run)?;
        let kid = self.score(kid_try);
        let kid_countries = country_set(kid_try);
        let kid_kinds = self.kinds(kid_try);
        let grown_ups: Vec<VersusGrownUp> = self
            .grown_ups
            .iter()
            .filter_map(|p| {
                let theirs = self.finished_first_try(&p.id, quiz_id, run)?;
                let same_questions = theirs.question_count == kid_try.question_count
                    && theirs.perfect_points == kid_try.perfect_points
                    && country_set(theirs) == kid_countries
                    && self.kinds(theirs) == kid_kinds;
                if !same_questions {
                    return None;
                }
                let score = self.score(theirs);
                let outcome = match kid.points.cmp(&score.points) {
                    Ordering::Greater => VersusOutcome::KidAhead,
                    Ordering::Equal => VersusOutcome::Tied,
                    Ordering::Less => VersusOutcome::GrownUpAhead,
                };
                Some(VersusGrownUp {
                    id: p.id.clone(),
                    name: p.name.clone(),
                    score,
                    outcome,
                    // Both are at least 0, so the difference fits.
                    gap: (kid.points - score.points).abs(),
                })
            })
            .collect();
        if grown_ups.is_empty() {
            return None;
        }
        let has = |o: VersusOutcome| grown_ups.iter().any(|g| g.outcome == o);
        let mood = if has(VersusOutcome::KidAhead) {
            VersusMood::BeatAGrownUp
        } else if has(VersusOutcome::Tied) {
            VersusMood::Tied
        } else {
            // min_by_key keeps the first of equals: the first listed.
            let nearest = grown_ups.iter().min_by_key(|g| g.gap)?;
            VersusMood::Behind {
                nearest_ahead: nearest.id.clone(),
            }
        };
        Some(VersusQuiz {
            quiz_id: quiz_id.to_string(),
            run,
            kid,
            grown_ups,
            mood,
        })
    }
}

/// Earlier start first, then by id, so damaged data picks the same sitting
/// whatever order it arrives in.
fn earlier(a: &VersusSitting, b: &VersusSitting) -> Ordering {
    a.started_at
        .cmp(&b.started_at)
        .then_with(|| a.id.cmp(&b.id))
}

fn country_set(s: &VersusSitting) -> BTreeSet<&str> {
    s.country_ids.iter().map(String::as_str).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    const KID: &str = "kid";
    const SIBLING: &str = "sibling";
    const DAD: &str = "dad";
    const MOM: &str = "mom";
    const QUIZ: &str = "quiz";

    /// A sitting, how many answers were right (worth 10 each), and the
    /// points of a part-credit answer.
    type Play = (VersusSitting, u32, i64);
    /// Each sitting asks names and capitals.
    const KINDS: [&str; 2] = ["name", "capital"];

    fn grown_ups() -> Vec<VersusPlayer> {
        vec![
            VersusPlayer {
                id: MOM.into(),
                name: "Mom".into(),
                joined_at: 200,
            },
            VersusPlayer {
                id: DAD.into(),
                name: "Dad".into(),
                joined_at: 100,
            },
        ]
    }

    /// A finished sitting of a 4-question, 2-country quiz.
    fn sitting(player: &str, run: i64, number: u32, started_at: i64) -> VersusSitting {
        VersusSitting {
            id: format!("{player}-{run}-{number}-{started_at}"),
            player_id: player.into(),
            quiz_id: QUIZ.into(),
            run,
            number,
            started_at,
            finished: true,
            question_count: 4,
            country_ids: vec!["FRA".into(), "DEU".into()],
            perfect_points: 40,
        }
    }

    /// `right` right answers worth 10, then wrong ones, up to 4 answers;
    /// `extra` points go on a part-credit (not right) answer.
    fn answers(s: &VersusSitting, right: u32, extra: i64) -> Vec<VersusAnswer> {
        (0..4)
            .map(|i| VersusAnswer {
                sitting_id: s.id.clone(),
                kind: KINDS[usize::from(i % 2 == 1)].into(),
                right: i < right,
                points: if i < right {
                    10
                } else if i == 3 {
                    extra
                } else {
                    0
                },
            })
            .collect()
    }

    /// Sittings and answers from (sitting, right, extra) triples.
    /// An unfinished sitting was left part-way: its last question has no
    /// answer.
    fn data(plays: &[Play]) -> (Vec<VersusSitting>, Vec<VersusAnswer>) {
        let sittings = plays.iter().map(|(s, _, _)| s.clone()).collect();
        let answers = plays
            .iter()
            .flat_map(|(s, right, extra)| {
                let mut given = answers(s, *right, *extra);
                if !s.finished {
                    given.pop();
                }
                given
            })
            .collect();
        (sittings, answers)
    }

    /// Like `sitting`, but of another quiz.
    fn sitting_of(quiz: &str, player: &str, run: i64, started_at: i64) -> VersusSitting {
        let mut s = sitting(player, run, 1, started_at);
        s.id = format!("{quiz}-{}", s.id);
        s.quiz_id = quiz.into();
        s
    }

    fn board(plays: &[Play]) -> VersusBoard {
        let (sittings, answers) = data(plays);
        versus_board(KID.into(), grown_ups(), sittings, answers)
    }

    /// Gives every generated sitting its own id, as SwiftData does.
    fn unique(mut plays: Vec<Play>) -> Vec<Play> {
        for (i, (s, _, _)) in plays.iter_mut().enumerate() {
            s.id = format!("{i}-{}", s.id);
        }
        plays
    }

    fn compare(plays: &[Play], run: i64) -> Option<VersusQuiz> {
        let (sittings, answers) = data(plays);
        kid_vs_grownups(KID.into(), QUIZ.into(), run, grown_ups(), sittings, answers)
    }

    /// The grown-up named when the kid is behind; None otherwise.
    fn nearest(q: &VersusQuiz) -> Option<&str> {
        match &q.mood {
            VersusMood::Behind { nearest_ahead } => Some(nearest_ahead),
            _ => None,
        }
    }

    fn ids(q: &VersusQuiz) -> Vec<&str> {
        q.grown_ups.iter().map(|g| g.id.as_str()).collect()
    }

    #[test]
    fn nothing_to_show_when_no_grown_up_played() {
        // The happy path: grown-ups don't play.
        assert_eq!(compare(&[(sitting(KID, 1, 1, 10), 3, 0)], 1), None);
        let board = versus_board(
            KID.into(),
            grown_ups(),
            vec![sitting(KID, 1, 1, 10)],
            vec![],
        );
        assert_eq!(
            board,
            VersusBoard {
                latest: None,
                quizzes_won: 0
            }
        );
    }

    #[test]
    fn nothing_to_show_until_the_kid_has_finished_a_first_try() {
        let mut kid = sitting(KID, 1, 1, 10);
        kid.finished = false;
        assert_eq!(
            compare(&[(kid, 2, 0), (sitting(DAD, 1, 1, 5), 1, 0)], 1),
            None
        );
    }

    #[test]
    fn kid_beats_dad_and_trails_mom() {
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 3, 0),
                (sitting(DAD, 1, 1, 20), 2, 0),
                (sitting(MOM, 1, 1, 30), 4, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(
            q.kid,
            VersusScore {
                points: 30,
                right: 3,
                questions: 4,
                percent_right: 75
            }
        );
        // Oldest profile first, not ranked.
        assert_eq!(ids(&q), [DAD, MOM]);
        assert_eq!(q.grown_ups[0].outcome, VersusOutcome::KidAhead);
        assert_eq!(q.grown_ups[0].gap, 10);
        assert_eq!(q.grown_ups[1].outcome, VersusOutcome::GrownUpAhead);
        assert_eq!(q.grown_ups[1].score.percent_right, 100);
        assert_eq!(q.mood, VersusMood::BeatAGrownUp);
        assert_eq!(nearest(&q), None);
    }

    #[test]
    fn a_tie_is_not_a_win() {
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 2, 0),
                (sitting(DAD, 1, 1, 20), 2, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(q.grown_ups[0].outcome, VersusOutcome::Tied);
        assert_eq!(q.grown_ups[0].gap, 0);
        assert_eq!(q.mood, VersusMood::Tied);
    }

    #[test]
    fn behind_names_the_closest_grown_up() {
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 1, 0),
                (sitting(DAD, 1, 1, 20), 4, 0),
                (sitting(MOM, 1, 1, 30), 2, 3),
            ],
            1,
        )
        .unwrap();
        assert_eq!(nearest(&q), Some(MOM));
    }

    #[test]
    fn equally_close_grown_ups_name_the_first_listed() {
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 1, 0),
                (sitting(DAD, 1, 1, 20), 2, 0),
                (sitting(MOM, 1, 1, 30), 2, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(nearest(&q), Some(DAD));
    }

    #[test]
    fn part_credit_earns_points_but_is_not_right() {
        // The kid's 4th answer is a mirror-image flag: 7 points, not right.
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 2, 7),
                (sitting(DAD, 1, 1, 20), 2, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(
            q.kid,
            VersusScore {
                points: 27,
                right: 2,
                questions: 4,
                percent_right: 50
            }
        );
        assert_eq!(q.grown_ups[0].outcome, VersusOutcome::KidAhead);
    }

    #[test]
    fn points_decide_even_when_percent_disagrees() {
        // Dad got more right but with multiple choice; the kid has more points.
        let kid = sitting(KID, 1, 1, 10);
        let dad = sitting(DAD, 1, 1, 20);
        let mut a = answers(&kid, 2, 0);
        a.extend((0..4).map(|i| VersusAnswer {
            sitting_id: dad.id.clone(),
            kind: KINDS[i % 2].into(),
            right: i < 3,
            points: 4,
        }));
        let q =
            kid_vs_grownups(KID.into(), QUIZ.into(), 1, grown_ups(), vec![kid, dad], a).unwrap();
        assert!(q.kid.percent_right < q.grown_ups[0].score.percent_right);
        assert_eq!(q.grown_ups[0].outcome, VersusOutcome::KidAhead);
    }

    #[test]
    fn a_grown_ups_retake_does_not_count() {
        // Dad's first try was worse; his retake scored more. Only the first counts.
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 2, 0),
                (sitting(DAD, 1, 1, 20), 1, 0),
                (sitting(DAD, 1, 2, 30), 4, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(q.grown_ups[0].score.points, 10);
        assert_eq!(q.mood, VersusMood::BeatAGrownUp);
    }

    #[test]
    fn a_kids_retake_does_not_count() {
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 1, 0),
                (sitting(KID, 1, 2, 15), 4, 0),
                (sitting(DAD, 1, 1, 20), 2, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(q.kid.points, 10);
    }

    #[test]
    fn a_grown_up_with_only_a_retake_or_an_unfinished_first_try_is_left_out() {
        let mut dad = sitting(DAD, 1, 1, 20);
        dad.finished = false;
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 2, 0),
                (dad, 1, 0),
                (sitting(DAD, 1, 2, 30), 4, 0),
                (sitting(MOM, 1, 1, 40), 1, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(ids(&q), [MOM]);
    }

    #[test]
    fn a_grown_up_who_played_another_time_the_quiz_came_up_is_left_out() {
        // Dad played run 1; the kid played run 2.
        let plays = [
            (sitting(KID, 2, 1, 100), 2, 0),
            (sitting(DAD, 1, 1, 20), 4, 0),
        ];
        assert_eq!(compare(&plays, 2), None);
        assert_eq!(compare(&plays, 1), None);
    }

    #[test]
    fn a_grown_up_who_played_another_quiz_is_left_out() {
        let mut dad = sitting(DAD, 1, 1, 20);
        dad.quiz_id = "other".into();
        assert_eq!(
            compare(&[(sitting(KID, 1, 1, 10), 2, 0), (dad, 4, 0)], 1),
            None
        );
    }

    #[test]
    fn a_grown_up_who_played_before_the_quiz_was_edited_is_left_out() {
        let mut dad = sitting(DAD, 1, 1, 5);
        dad.country_ids = vec!["FRA".into(), "ESP".into()];
        let mut mom = sitting(MOM, 1, 1, 6);
        mom.question_count = 6;
        assert_eq!(
            compare(
                &[(sitting(KID, 1, 1, 10), 2, 0), (dad, 4, 0), (mom, 1, 0)],
                1
            ),
            None
        );
    }

    #[test]
    fn a_grown_up_who_was_asked_other_kinds_of_question_is_left_out() {
        // Same countries and count, but capitals were swapped for flags.
        let kid = sitting(KID, 1, 1, 10);
        let dad = sitting(DAD, 1, 1, 20);
        let mut a = answers(&kid, 2, 0);
        let mut theirs = answers(&dad, 1, 0);
        for answer in theirs.iter_mut().filter(|x| x.kind == "capital") {
            answer.kind = "flag".into();
        }
        a.append(&mut theirs);
        assert_eq!(
            kid_vs_grownups(KID.into(), QUIZ.into(), 1, grown_ups(), vec![kid, dad], a),
            None
        );
    }

    #[test]
    fn a_grown_up_who_played_for_other_points_is_left_out() {
        let mut dad = sitting(DAD, 1, 1, 20);
        dad.perfect_points = 60;
        assert_eq!(
            compare(&[(sitting(KID, 1, 1, 10), 2, 0), (dad, 4, 0)], 1),
            None
        );
    }

    #[test]
    fn country_order_does_not_matter() {
        let mut dad = sitting(DAD, 1, 1, 20);
        dad.country_ids.reverse();
        assert!(compare(&[(sitting(KID, 1, 1, 10), 2, 0), (dad, 4, 0)], 1).is_some());
    }

    #[test]
    fn a_siblings_sittings_are_never_read() {
        // Passing a sibling's play (by mistake) changes nothing.
        let plays = [
            (sitting(KID, 1, 1, 10), 2, 0),
            (sitting(SIBLING, 1, 1, 15), 4, 0),
        ];
        assert_eq!(compare(&plays, 1), None);
        let with_dad = [
            plays[0].clone(),
            plays[1].clone(),
            (sitting(DAD, 1, 1, 20), 1, 0),
        ];
        assert_eq!(ids(&compare(&with_dad, 1).unwrap()), [DAD]);
    }

    #[test]
    fn a_kid_listed_as_a_grown_up_is_ignored() {
        let mut players = grown_ups();
        players.push(VersusPlayer {
            id: KID.into(),
            name: "Me".into(),
            joined_at: 0,
        });
        players.push(VersusPlayer {
            id: DAD.into(),
            name: "Dad again".into(),
            joined_at: 300,
        });
        let (sittings, answers) = data(&[
            (sitting(KID, 1, 1, 10), 2, 0),
            (sitting(DAD, 1, 1, 20), 1, 0),
        ]);
        let q = kid_vs_grownups(KID.into(), QUIZ.into(), 1, players, sittings, answers).unwrap();
        assert_eq!(ids(&q), [DAD]);
        assert_eq!(q.grown_ups[0].name, "Dad");
    }

    #[test]
    fn two_first_tries_in_damaged_data_pick_the_earliest() {
        let (sittings, answers) = data(&[
            (sitting(KID, 1, 1, 10), 2, 0),
            (sitting(DAD, 1, 1, 30), 4, 0),
            (sitting(DAD, 1, 1, 20), 1, 0),
        ]);
        let q =
            kid_vs_grownups(KID.into(), QUIZ.into(), 1, grown_ups(), sittings, answers).unwrap();
        assert_eq!(q.grown_ups[0].score.points, 10);
    }

    #[test]
    fn negative_points_count_as_zero() {
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 0, -50),
                (sitting(DAD, 1, 1, 20), 0, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(q.kid.points, 0);
        assert_eq!(q.mood, VersusMood::Tied);
    }

    #[test]
    fn a_sitting_with_no_questions_is_zero_percent() {
        let mut kid = sitting(KID, 1, 1, 10);
        kid.question_count = 0;
        let mut dad = sitting(DAD, 1, 1, 20);
        dad.question_count = 0;
        let q = kid_vs_grownups(
            KID.into(),
            QUIZ.into(),
            1,
            grown_ups(),
            vec![kid, dad],
            vec![],
        )
        .unwrap();
        assert_eq!(q.kid.percent_right, 0);
    }

    #[test]
    fn the_board_shows_the_latest_quiz_a_grown_up_played_and_counts_wins() {
        let mut other = sitting(KID, 1, 1, 300);
        other.quiz_id = "other".into();
        let (sittings, answers) = data(&[
            // Run 1: kid beats Dad.
            (sitting(KID, 1, 1, 10), 3, 0),
            (sitting(DAD, 1, 1, 20), 1, 0),
            // Run 2: Mom wins.
            (sitting(KID, 2, 1, 100), 1, 0),
            (sitting(MOM, 2, 1, 110), 4, 0),
            // Run 3: kid beats both.
            (sitting(KID, 3, 1, 200), 4, 0),
            (sitting(DAD, 3, 1, 210), 1, 0),
            (sitting(MOM, 3, 1, 220), 2, 0),
            // A later quiz no grown-up played: doesn't hide the tile.
            (other, 4, 0),
        ]);
        let board = versus_board(KID.into(), grown_ups(), sittings, answers);
        assert_eq!(board.quizzes_won, 2);
        let latest = board.latest.unwrap();
        assert_eq!((latest.quiz_id.as_str(), latest.run), (QUIZ, 3));
        assert_eq!(ids(&latest), [DAD, MOM]);
    }

    #[test]
    fn the_board_matches_the_end_screen() {
        let plays = [
            (sitting(KID, 1, 1, 10), 3, 0),
            (sitting(DAD, 1, 1, 20), 1, 0),
        ];
        let (sittings, answers) = data(&plays);
        let board = versus_board(KID.into(), grown_ups(), sittings, answers);
        assert_eq!(board.latest, compare(&plays, 1));
    }

    #[test]
    fn a_retake_started_before_the_other_grown_ups_first_try_does_not_count() {
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 2, 0),
                (sitting(DAD, 1, 1, 20), 1, 0),
                (sitting(DAD, 1, 2, 25), 4, 0),
                (sitting(MOM, 1, 1, 30), 3, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(ids(&q), [DAD, MOM]);
        assert_eq!(q.grown_ups[0].score.points, 10);
        assert_eq!(q.grown_ups[0].score.right, 1);
        assert_eq!(q.grown_ups[1].score.points, 30);
        assert_eq!(q.mood, VersusMood::BeatAGrownUp);
    }

    #[test]
    fn a_first_try_with_every_question_answered_counts_as_finished() {
        // Closed after the last answer, before "Next": not marked finished.
        let mut kid = sitting(KID, 1, 1, 10);
        kid.finished = false;
        let mut dad = sitting(DAD, 1, 1, 20);
        dad.finished = false;
        let (sittings, mut answers) = data(&[(kid.clone(), 3, 0), (dad.clone(), 1, 0)]);
        // Put back each one's last answer.
        answers.extend([kid, dad].iter().map(|s| VersusAnswer {
            sitting_id: s.id.clone(),
            kind: KINDS[1].into(),
            right: false,
            points: 0,
        }));
        let q =
            kid_vs_grownups(KID.into(), QUIZ.into(), 1, grown_ups(), sittings, answers).unwrap();
        assert_eq!(q.mood, VersusMood::BeatAGrownUp);
    }

    #[test]
    fn a_kids_finished_retake_does_not_stand_in_for_an_unfinished_first_try() {
        let mut first = sitting(KID, 1, 1, 10);
        first.finished = false;
        let plays = [
            (first, 1, 0),
            (sitting(KID, 1, 2, 15), 4, 0),
            (sitting(DAD, 1, 1, 20), 2, 0),
        ];
        assert_eq!(compare(&plays, 1), None);
        assert_eq!(board(&plays).latest, None);
    }

    #[test]
    fn beating_one_grown_up_and_tying_the_other_is_still_a_win() {
        // Dad (listed first) is tied, Mom is beaten.
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 2, 0),
                (sitting(DAD, 1, 1, 20), 2, 0),
                (sitting(MOM, 1, 1, 30), 1, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(
            q.grown_ups
                .iter()
                .map(|g| (g.outcome, g.gap))
                .collect::<Vec<_>>(),
            [(VersusOutcome::Tied, 0), (VersusOutcome::KidAhead, 10)]
        );
        assert_eq!(q.mood, VersusMood::BeatAGrownUp);
        assert_eq!(nearest(&q), None);
    }

    #[test]
    fn tying_one_grown_up_and_trailing_the_other_is_a_tie() {
        let q = compare(
            &[
                (sitting(KID, 1, 1, 10), 2, 0),
                (sitting(DAD, 1, 1, 20), 4, 0),
                (sitting(MOM, 1, 1, 30), 2, 0),
            ],
            1,
        )
        .unwrap();
        assert_eq!(q.mood, VersusMood::Tied);
        assert_eq!(nearest(&q), None);
    }

    #[test]
    fn only_the_grown_up_who_played_the_same_run_is_compared() {
        let plays = [
            (sitting(DAD, 1, 1, 20), 4, 0),
            (sitting(KID, 2, 1, 100), 2, 0),
            (sitting(MOM, 2, 1, 110), 1, 0),
        ];
        assert_eq!(ids(&compare(&plays, 2).unwrap()), [MOM]);
        assert_eq!(compare(&plays, 1), None);
        assert_eq!(board(&plays).quizzes_won, 1);
    }

    #[test]
    fn nothing_to_show_with_no_grown_up_profiles() {
        let (sittings, answers) = data(&[
            (sitting(KID, 1, 1, 10), 3, 0),
            (sitting(DAD, 1, 1, 20), 1, 0),
        ]);
        assert_eq!(
            kid_vs_grownups(
                KID.into(),
                QUIZ.into(),
                1,
                vec![],
                sittings.clone(),
                answers.clone()
            ),
            None
        );
        let board = versus_board(KID.into(), vec![], sittings, answers);
        assert_eq!((board.latest, board.quizzes_won), (None, 0));
    }

    #[test]
    fn a_deleted_grown_ups_sittings_are_ignored() {
        let plays = [
            (sitting(KID, 1, 1, 10), 2, 0),
            (sitting("gone", 1, 1, 15), 4, 0),
        ];
        assert_eq!(compare(&plays, 1), None);
        assert_eq!(board(&plays).latest, None);
    }

    #[test]
    fn answers_for_an_unknown_sitting_are_ignored() {
        let (sittings, mut a) = data(&[
            (sitting(KID, 1, 1, 10), 2, 0),
            (sitting(DAD, 1, 1, 20), 2, 0),
        ]);
        a.extend(answers(&sitting("nobody", 1, 1, 0), 4, 0));
        let q = kid_vs_grownups(KID.into(), QUIZ.into(), 1, grown_ups(), sittings, a).unwrap();
        assert_eq!((q.kid.points, q.grown_ups[0].score.points), (20, 20));
        assert_eq!(q.mood, VersusMood::Tied);
    }

    #[test]
    fn a_first_try_with_no_answers_ties_at_zero() {
        let sittings = vec![sitting(KID, 1, 1, 10), sitting(DAD, 1, 1, 20)];
        let q = kid_vs_grownups(KID.into(), QUIZ.into(), 1, grown_ups(), sittings, vec![]).unwrap();
        assert_eq!((q.kid.points, q.grown_ups[0].score.points), (0, 0));
        assert_eq!(q.grown_ups[0].outcome, VersusOutcome::Tied);
        assert_eq!(q.grown_ups[0].gap, 0);
        assert_eq!(q.mood, VersusMood::Tied);
    }

    #[test]
    fn huge_points_saturate_and_the_gap_stays_right() {
        let kid = sitting(KID, 1, 1, 10);
        let dad = sitting(DAD, 1, 1, 20);
        let mom = sitting(MOM, 1, 1, 30);
        let answer = |s: &VersusSitting, points: i64| VersusAnswer {
            sitting_id: s.id.clone(),
            kind: KINDS[0].into(),
            right: true,
            points,
        };
        let a = vec![
            answer(&kid, i64::MAX),
            answer(&kid, i64::MAX),
            answer(&dad, i64::MIN),
            answer(&mom, i64::MAX),
        ];
        let q = kid_vs_grownups(
            KID.into(),
            QUIZ.into(),
            1,
            grown_ups(),
            vec![kid, dad, mom],
            a,
        )
        .unwrap();
        assert_eq!(q.kid.points, i64::MAX);
        assert_eq!(q.grown_ups[0].gap, i64::MAX);
        assert_eq!(q.grown_ups[0].outcome, VersusOutcome::KidAhead);
        assert_eq!(q.grown_ups[1].outcome, VersusOutcome::Tied);
    }

    #[test]
    fn percent_rounds_down_and_right_never_exceeds_the_questions() {
        let mut kid = sitting(KID, 1, 1, 10);
        kid.question_count = 3;
        let mut dad = sitting(DAD, 1, 1, 20);
        dad.question_count = 3;
        // Damaged data: Dad has four right answers to three questions.
        let q = compare(&[(kid, 2, 0), (dad, 4, 0)], 1).unwrap();
        assert_eq!((q.kid.right, q.kid.percent_right), (2, 66));
        let dad = q.grown_ups[0].score;
        assert_eq!((dad.right, dad.percent_right), (3, 100));
    }

    #[test]
    fn grown_ups_who_joined_together_are_listed_by_id() {
        let mut players = grown_ups();
        for p in &mut players {
            p.joined_at = 100;
        }
        let (sittings, answers) = data(&[
            (sitting(KID, 1, 1, 10), 1, 0),
            (sitting(MOM, 1, 1, 20), 2, 0),
            (sitting(DAD, 1, 1, 30), 2, 0),
        ]);
        let q = kid_vs_grownups(KID.into(), QUIZ.into(), 1, players, sittings, answers).unwrap();
        assert_eq!(ids(&q), [DAD, MOM]);
        assert_eq!(nearest(&q), Some(DAD));
    }

    #[test]
    fn a_quiz_with_two_beaten_grown_ups_counts_once() {
        let b = board(&[
            (sitting(KID, 1, 1, 10), 4, 0),
            (sitting(DAD, 1, 1, 20), 1, 0),
            (sitting(MOM, 1, 1, 30), 2, 0),
        ]);
        assert_eq!(b.quizzes_won, 1);
    }

    #[test]
    fn the_latest_quiz_goes_by_the_kids_start_not_the_grown_ups() {
        let b = board(&[
            (sitting(KID, 1, 1, 100), 2, 0),
            (sitting(DAD, 1, 1, 900), 1, 0),
            (sitting(KID, 2, 1, 200), 2, 0),
            (sitting(DAD, 2, 1, 50), 1, 0),
        ]);
        assert_eq!(b.latest.unwrap().run, 2);
    }

    #[test]
    fn quizzes_started_in_the_same_second_break_the_tie_by_quiz_then_run() {
        // "quiz" sorts after "other", so it wins the tie even at a lower run.
        let by_quiz = [
            (sitting_of("other", KID, 9, 10), 2, 0),
            (sitting_of("other", DAD, 9, 20), 1, 0),
            (sitting_of(QUIZ, KID, 1, 10), 2, 0),
            (sitting_of(QUIZ, DAD, 1, 20), 1, 0),
        ];
        let latest = board(&by_quiz).latest.unwrap();
        assert_eq!((latest.quiz_id.as_str(), latest.run), (QUIZ, 1));

        let by_run = [
            (sitting(KID, 2, 1, 10), 2, 0),
            (sitting(DAD, 2, 1, 20), 1, 0),
            (sitting(KID, 1, 1, 10), 2, 0),
            (sitting(DAD, 1, 1, 20), 1, 0),
        ];
        assert_eq!(board(&by_run).latest.unwrap().run, 2);
    }

    fn arb_player() -> impl Strategy<Value = &'static str> {
        prop_oneof![Just(KID), Just(SIBLING), Just(DAD), Just(MOM), Just("gone")]
    }

    fn arb_sitting() -> impl Strategy<Value = Play> {
        (
            arb_player(),
            0i64..3,
            1u32..4,
            0i64..50,
            any::<bool>(),
            prop_oneof![Just(4u32), Just(3)],
            0u32..5,
            -20i64..30,
            prop_oneof![Just(QUIZ), Just("other")],
        )
            .prop_map(
                |(player, run, number, start, finished, questions, right, extra, quiz)| {
                    let mut s = sitting(player, run, number, start);
                    s.finished = finished;
                    s.question_count = questions;
                    s.quiz_id = quiz.into();
                    (s, right.min(4), extra)
                },
            )
    }

    proptest! {
        #[test]
        fn results_keep_their_promises(plays in prop::collection::vec(arb_sitting(), 0..30)) {
            let (sittings, answers) = data(&unique(plays));
            for run in 0..3 {
                let Some(q) = kid_vs_grownups(
                    KID.into(), QUIZ.into(), run, grown_ups(), sittings.clone(), answers.clone(),
                ) else { continue };
                prop_assert!(!q.grown_ups.is_empty());
                // Only grown-ups, each once, oldest first.
                let got = ids(&q);
                let order: Vec<&str> = [DAD, MOM].into_iter().filter(|id| got.contains(id)).collect();
                prop_assert_eq!(&got, &order);
                for s in std::iter::once(&q.kid).chain(q.grown_ups.iter().map(|g| &g.score)) {
                    prop_assert!(s.right <= s.questions);
                    prop_assert!(s.percent_right <= 100);
                    prop_assert!(s.points >= 0);
                }
                for g in &q.grown_ups {
                    let expected = match q.kid.points.cmp(&g.score.points) {
                        Ordering::Greater => VersusOutcome::KidAhead,
                        Ordering::Equal => VersusOutcome::Tied,
                        Ordering::Less => VersusOutcome::GrownUpAhead,
                    };
                    prop_assert_eq!(g.outcome, expected);
                    prop_assert_eq!(g.gap, (q.kid.points - g.score.points).abs());
                }
            }
        }

        #[test]
        fn order_does_not_change_anything(plays in prop::collection::vec(arb_sitting(), 0..30)) {
            let (sittings, answers) = data(&unique(plays));
            let mut rs = sittings.clone();
            rs.reverse();
            let mut ra = answers.clone();
            ra.reverse();
            let mut rg = grown_ups();
            rg.reverse();
            prop_assert_eq!(
                versus_board(KID.into(), grown_ups(), sittings.clone(), answers.clone()),
                versus_board(KID.into(), rg.clone(), rs.clone(), ra.clone()),
            );
            for run in 0..3 {
                prop_assert_eq!(
                    kid_vs_grownups(KID.into(), QUIZ.into(), run, grown_ups(), sittings.clone(), answers.clone()),
                    kid_vs_grownups(KID.into(), QUIZ.into(), run, rg.clone(), rs.clone(), ra.clone()),
                );
            }
        }

        #[test]
        fn siblings_and_retakes_never_change_the_result(
            plays in prop::collection::vec(arb_sitting(), 0..30),
        ) {
            let plays = unique(plays);
            let (sittings, answers) = data(&plays);
            let kept: Vec<Play> = plays
                .iter()
                .filter(|(s, _, _)| s.player_id != SIBLING && s.number == 1)
                .cloned()
                .collect();
            let (ks, ka) = data(&kept);
            prop_assert_eq!(
                versus_board(KID.into(), grown_ups(), sittings, answers),
                versus_board(KID.into(), grown_ups(), ks, ka),
            );
        }

        #[test]
        fn the_board_agrees_with_every_end_screen(
            plays in prop::collection::vec(arb_sitting(), 0..30),
        ) {
            let (sittings, answers) = data(&unique(plays));
            let screen = |quiz: &str, run: i64| {
                kid_vs_grownups(
                    KID.into(), quiz.into(), run, grown_ups(), sittings.clone(), answers.clone(),
                )
            };
            let board = versus_board(KID.into(), grown_ups(), sittings.clone(), answers.clone());
            // When the kid's first try at a run started, earliest if doubled.
            let started = |quiz: &str, run: i64| {
                sittings
                    .iter()
                    .filter(|s| s.player_id == KID && s.number == 1)
                    .filter(|s| s.quiz_id == quiz && s.run == run)
                    .map(|s| s.started_at)
                    .min()
            };
            let mut shown = Vec::new();
            let mut won = 0;
            for quiz in [QUIZ, "other"] {
                for run in 0..3 {
                    let Some(q) = screen(quiz, run) else { continue };
                    won += u32::from(q.mood == VersusMood::BeatAGrownUp);
                    shown.push((started(quiz, run), quiz, run));
                }
            }
            prop_assert_eq!(board.quizzes_won, won);
            let latest = shown.into_iter().max().and_then(|(_, quiz, run)| screen(quiz, run));
            prop_assert_eq!(board.latest, latest);
        }

        #[test]
        fn a_grown_up_who_never_played_changes_nothing(
            plays in prop::collection::vec(arb_sitting(), 0..30),
            joined_at in 0i64..400,
        ) {
            let (sittings, answers) = data(&unique(plays));
            let mut more = grown_ups();
            more.push(VersusPlayer { id: "never".into(), name: "Gran".into(), joined_at });
            prop_assert_eq!(
                versus_board(KID.into(), grown_ups(), sittings.clone(), answers.clone()),
                versus_board(KID.into(), more.clone(), sittings.clone(), answers.clone()),
            );
            for run in 0..3 {
                prop_assert_eq!(
                    kid_vs_grownups(KID.into(), QUIZ.into(), run, grown_ups(), sittings.clone(), answers.clone()),
                    kid_vs_grownups(KID.into(), QUIZ.into(), run, more.clone(), sittings.clone(), answers.clone()),
                );
            }
        }

        #[test]
        fn swapping_places_mirrors_the_outcome(
            plays in prop::collection::vec(arb_sitting(), 0..30),
        ) {
            let (sittings, answers) = data(&unique(plays));
            let kid_as_grown_up = vec![VersusPlayer {
                id: KID.into(),
                name: "Kid".into(),
                joined_at: 0,
            }];
            for run in 0..3 {
                let Some(q) = kid_vs_grownups(
                    KID.into(), QUIZ.into(), run, grown_ups(), sittings.clone(), answers.clone(),
                ) else { continue };
                for g in &q.grown_ups {
                    let swapped = kid_vs_grownups(
                        g.id.clone(), QUIZ.into(), run, kid_as_grown_up.clone(),
                        sittings.clone(), answers.clone(),
                    ).unwrap();
                    prop_assert_eq!(swapped.kid, g.score);
                    let other = &swapped.grown_ups[0];
                    prop_assert_eq!(other.score, q.kid);
                    prop_assert_eq!(other.gap, g.gap);
                    let mirrored = match g.outcome {
                        VersusOutcome::KidAhead => VersusOutcome::GrownUpAhead,
                        VersusOutcome::Tied => VersusOutcome::Tied,
                        VersusOutcome::GrownUpAhead => VersusOutcome::KidAhead,
                    };
                    prop_assert_eq!(other.outcome, mirrored);
                }
            }
        }
    }

    #[test]
    fn a_sitting_with_no_questions_is_not_complete_unless_finished() {
        let mut kid = sitting(KID, 1, 1, 10);
        kid.finished = false;
        kid.question_count = 0;
        // Dad's asked none either, so only the kid's being unfinished can
        // hide the comparison.
        let mut dad = sitting(DAD, 1, 1, 20);
        dad.question_count = 0;
        assert_eq!(
            compare(&[(kid.clone(), 0, 0), (dad.clone(), 0, 0)], 1),
            None
        );
        kid.finished = true;
        assert!(compare(&[(kid, 0, 0), (dad, 0, 0)], 1).is_some());
    }
}
