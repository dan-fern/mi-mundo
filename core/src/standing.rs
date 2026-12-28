//! A quiz as it now stands (requirements §3.2): a whole try, plus every
//! "Try the missed ones" since. A missed-ones try asks only what hasn't been
//! got right yet, so its end screen and map show each question at its best
//! since the last whole try.
//!
//! Owner's decisions (28 Dec 2026):
//! - The end screen shows the whole quiz as it now stands, with stars to
//!   match; the points shown are only what the latest try won.
//! - A "so close" flag is asked again too. If it comes out worse, the
//!   better result is kept.
//!
//! Points, first tries (the board, kid vs. grown-ups) and parent stats don't
//! read any of this.

use std::collections::HashMap;

/// One answer in a try at a quiz.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TryAnswer {
    /// Which try it was in, counted from 1 each time the quiz comes up.
    pub try_number: u32,
    /// The question's name, as in the list given to [`quiz_standing`].
    pub question: String,
    /// The share of a right answer it earned (100 right, 75 or 50 so close,
    /// 0 to learn).
    pub credit_percent: u32,
}

/// What a question stands at after being asked again: the better result.
/// `before` is `None` if it had no answer yet.
#[uniffi::export]
pub fn standing_credit(before: Option<u32>, now: u32) -> u32 {
    before.unwrap_or(0).max(now)
}

/// Where each of `questions` stands, in the same order: `None` if it hasn't
/// been answered since the last whole try began.
///
/// `whole_tries` are the numbers of the tries that asked the whole quiz. The
/// latest one starts afresh, so what came before it no longer counts.
#[uniffi::export]
pub fn quiz_standing(
    questions: Vec<String>,
    whole_tries: Vec<u32>,
    answers: Vec<TryAnswer>,
) -> Vec<Option<u32>> {
    let since = whole_tries.into_iter().max().unwrap_or(0);
    let mut credits: HashMap<&str, u32> = HashMap::new();
    for answer in answers.iter().filter(|a| a.try_number >= since) {
        let before = credits.get(answer.question.as_str()).copied();
        let now = standing_credit(before, answer.credit_percent);
        credits.insert(&answer.question, now);
    }
    questions
        .iter()
        .map(|q| credits.get(q.as_str()).copied())
        .collect()
}

/// Whether "Try the missed ones" asks a question again: anything not fully
/// right, so a "so close" flag too.
#[uniffi::export]
pub fn is_missed(credit_percent: Option<u32>) -> bool {
    credit_percent.is_none_or(|credit| credit < 100)
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    fn answer(try_number: u32, question: &str, credit_percent: u32) -> TryAnswer {
        TryAnswer {
            try_number,
            question: question.into(),
            credit_percent,
        }
    }

    fn names(questions: &[&str]) -> Vec<String> {
        questions.iter().map(|q| q.to_string()).collect()
    }

    #[test]
    fn missed_ones_got_right_join_what_was_right_before() {
        let standing = quiz_standing(
            names(&["name", "capital", "flag"]),
            vec![1],
            vec![
                answer(1, "name", 100),
                answer(1, "capital", 0),
                answer(1, "flag", 75),
                answer(2, "capital", 100),
                answer(2, "flag", 100),
            ],
        );
        assert_eq!(standing, vec![Some(100), Some(100), Some(100)]);
    }

    #[test]
    fn a_so_close_flag_that_comes_out_worse_keeps_the_better_result() {
        for (first, second, stands) in [(75, 50, 75), (75, 0, 75), (50, 75, 75), (0, 50, 50)] {
            let answers = vec![answer(1, "flag", first), answer(2, "flag", second)];
            let standing = quiz_standing(names(&["flag"]), vec![1], answers);
            assert_eq!(standing, vec![Some(stands)], "{first} then {second}");
        }
    }

    #[test]
    fn a_whole_try_starts_afresh() {
        let answers = vec![
            answer(1, "name", 100),
            answer(1, "flag", 75),
            answer(2, "flag", 100),
            answer(3, "name", 0),
            answer(3, "flag", 50),
            answer(4, "name", 100),
        ];
        let standing = quiz_standing(names(&["name", "flag"]), vec![1, 3], answers);
        assert_eq!(standing, vec![Some(100), Some(50)]);
    }

    #[test]
    fn unanswered_and_unknown_questions() {
        let standing = quiz_standing(
            names(&["flag", "name"]),
            vec![1],
            vec![answer(1, "name", 0), answer(1, "gone", 100)],
        );
        assert_eq!(standing, vec![None, Some(0)]);
        assert_eq!(quiz_standing(vec![], vec![], vec![]), vec![]);
        // No whole try on record: everything counts.
        let answers = vec![answer(1, "name", 50)];
        let standing = quiz_standing(names(&["name"]), vec![], answers);
        assert_eq!(standing, vec![Some(50)]);
    }

    #[test]
    fn everything_not_fully_right_is_missed() {
        assert!(is_missed(None));
        assert!(is_missed(Some(0)));
        assert!(is_missed(Some(50)));
        assert!(is_missed(Some(99)));
        assert!(!is_missed(Some(100)));
        assert!(!is_missed(Some(101)));
    }

    proptest! {
        #[test]
        fn another_missed_ones_try_never_makes_it_worse(
            first in prop::collection::vec(0u32..=100, 1..12),
            again in prop::collection::vec((0usize..12, 0u32..=100), 0..12),
        ) {
            let questions: Vec<String> = (0..first.len()).map(|i| i.to_string()).collect();
            let mut answers: Vec<TryAnswer> =
                first.iter().enumerate().map(|(i, c)| answer(1, &i.to_string(), *c)).collect();
            let before = quiz_standing(questions.clone(), vec![1], answers.clone());
            prop_assert_eq!(&before, &first.iter().map(|c| Some(*c)).collect::<Vec<_>>());
            answers.extend(again.iter().map(|(i, c)| answer(2, &i.to_string(), *c)));
            let mut backwards = answers.clone();
            backwards.reverse();
            let after = quiz_standing(questions.clone(), vec![1], answers);
            for (b, a) in before.iter().zip(&after) {
                prop_assert!(a >= b);
            }
            prop_assert_eq!(&after, &quiz_standing(questions, vec![1], backwards));
        }

        #[test]
        fn the_order_of_answers_does_not_matter(
            (answers, shuffled) in prop::collection::vec((1u32..5, 0usize..4, 0u32..=100), 0..24)
                .prop_flat_map(|a| (Just(a.clone()), Just(a).prop_shuffle())),
            whole_tries in prop::collection::vec(1u32..5, 0..4),
        ) {
            let questions = names(&["name", "capital", "flag", "map"]);
            let standing = |list: &[(u32, usize, u32)]| {
                let answers = list.iter().map(|&(t, q, c)| answer(t, &questions[q], c)).collect();
                quiz_standing(questions.clone(), whole_tries.clone(), answers)
            };
            let since = whole_tries.iter().copied().max().unwrap_or(0);
            let best: Vec<Option<u32>> = (0..questions.len())
                .map(|q| answers.iter().filter(|a| a.1 == q && a.0 >= since).map(|a| a.2).max())
                .collect();
            prop_assert_eq!(standing(&answers), best.clone());
            prop_assert_eq!(standing(&shuffled), best);
        }
    }
}
