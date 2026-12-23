//! How answers went, in the words a kid sees (requirements §3.2; UX review
//! D3 and D10): each answer is right, so close or one to learn, and each
//! finished country of a quiz gets one result for the map.
//!
//! This only sorts answers into groups for showing. Points and stars are
//! [`crate::scoring`] and [`crate::quiz::quiz_stars`], and stay as they are:
//! a "so close" answer still isn't counted as right for the stars.

/// One answer, by the share of its points it earned (its credit, in
/// percent: 100 for a right answer, 75 for a mirror-image flag, 50 for a
/// flag in the right colours, 0 otherwise).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum AnswerOutcome {
    /// Full credit.
    Right,
    /// Part of the credit (a drawn flag that was nearly right).
    SoClose,
    /// No credit: the right answer was shown, to learn for next time.
    ToLearn,
}

/// Which group an answer with this credit belongs to.
#[uniffi::export]
pub fn answer_outcome(credit_percent: u32) -> AnswerOutcome {
    if credit_percent >= 100 {
        AnswerOutcome::Right
    } else if credit_percent > 0 {
        AnswerOutcome::SoClose
    } else {
        AnswerOutcome::ToLearn
    }
}

/// How many answers fell in each group: "1 right · 1 so close · 1 to learn".
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, uniffi::Record)]
pub struct ResultTally {
    pub right: u32,
    pub so_close: u32,
    pub to_learn: u32,
}

/// Counts a sitting's answers, by their credits.
#[uniffi::export]
pub fn result_tally(credit_percents: Vec<u32>) -> ResultTally {
    let mut tally = ResultTally::default();
    for credit in credit_percents {
        let slot = match answer_outcome(credit) {
            AnswerOutcome::Right => &mut tally.right,
            AnswerOutcome::SoClose => &mut tally.so_close,
            AnswerOutcome::ToLearn => &mut tally.to_learn,
        };
        *slot = slot.saturating_add(1);
    }
    tally
}

/// A finished country on the quiz map: one mark for all its answers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum CountryResult {
    /// Every answer right.
    AllRight,
    /// Nothing missed, but at least one answer only nearly right.
    SoClose,
    /// At least one missed, and half or more right or nearly right.
    SomeRight,
    /// Under half right or nearly right, but at least one.
    ToLearn,
    /// Nothing right or nearly right (or nothing answered).
    AllWrong,
}

/// The map mark for a country whose answers earned these credits.
#[uniffi::export]
pub fn country_result(credit_percents: Vec<u32>) -> CountryResult {
    let tally = result_tally(credit_percents);
    let earned = tally.right + tally.so_close;
    if earned == 0 {
        CountryResult::AllWrong
    } else if tally.to_learn > earned {
        CountryResult::ToLearn
    } else if tally.to_learn > 0 {
        CountryResult::SomeRight
    } else if tally.so_close > 0 {
        CountryResult::SoClose
    } else {
        CountryResult::AllRight
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    #[test]
    fn full_credit_is_right_part_is_so_close_none_is_to_learn() {
        assert_eq!(answer_outcome(100), AnswerOutcome::Right);
        assert_eq!(answer_outcome(150), AnswerOutcome::Right);
        assert_eq!(answer_outcome(75), AnswerOutcome::SoClose);
        assert_eq!(answer_outcome(50), AnswerOutcome::SoClose);
        assert_eq!(answer_outcome(1), AnswerOutcome::SoClose);
        assert_eq!(answer_outcome(0), AnswerOutcome::ToLearn);
    }

    #[test]
    fn a_name_right_a_capital_missed_and_a_mirror_flag() {
        // The France sitting from the UX review: "1 right · 1 so close · 1 to learn".
        let tally = result_tally(vec![100, 0, 75]);
        assert_eq!(
            tally,
            ResultTally {
                right: 1,
                so_close: 1,
                to_learn: 1
            }
        );
        assert_eq!(result_tally(vec![]), ResultTally::default());
    }

    #[test]
    fn every_country_result() {
        assert_eq!(country_result(vec![100, 100, 100]), CountryResult::AllRight);
        assert_eq!(country_result(vec![100]), CountryResult::AllRight);
        assert_eq!(country_result(vec![100, 100, 75]), CountryResult::SoClose);
        assert_eq!(country_result(vec![50]), CountryResult::SoClose);
        // Something missed: half or more right or nearly is "some right".
        assert_eq!(country_result(vec![100, 0, 75]), CountryResult::SomeRight);
        assert_eq!(country_result(vec![100, 100, 0]), CountryResult::SomeRight);
        assert_eq!(country_result(vec![0, 50]), CountryResult::SomeRight);
        assert_eq!(country_result(vec![100, 0]), CountryResult::SomeRight);
        assert_eq!(
            country_result(vec![100, 75, 0, 0]),
            CountryResult::SomeRight
        );
        // Under half, but something.
        assert_eq!(country_result(vec![100, 0, 0]), CountryResult::ToLearn);
        assert_eq!(country_result(vec![0, 0, 50]), CountryResult::ToLearn);
        assert_eq!(country_result(vec![100, 0, 0, 0]), CountryResult::ToLearn);
        // Nothing at all.
        assert_eq!(country_result(vec![0, 0, 0]), CountryResult::AllWrong);
        assert_eq!(country_result(vec![0]), CountryResult::AllWrong);
        assert_eq!(country_result(vec![]), CountryResult::AllWrong);
    }

    proptest! {
        #[test]
        fn the_tally_counts_every_answer_once(credits in proptest::collection::vec(0u32..=120, 0..40)) {
            let t = result_tally(credits.clone());
            prop_assert_eq!((t.right + t.so_close + t.to_learn) as usize, credits.len());
            prop_assert_eq!(t.right as usize, credits.iter().filter(|c| **c >= 100).count());
        }

        #[test]
        fn a_country_is_all_right_exactly_when_every_answer_is(credits in proptest::collection::vec(0u32..=100, 1..4)) {
            let all = credits.iter().all(|c| *c >= 100);
            prop_assert_eq!(country_result(credits.clone()) == CountryResult::AllRight, all);
            let none = credits.iter().all(|c| *c == 0);
            prop_assert_eq!(country_result(credits.clone()) == CountryResult::AllWrong, none);
            let earned = credits.iter().filter(|c| **c > 0).count();
            let under_half = earned > 0 && earned * 2 < credits.len();
            prop_assert_eq!(country_result(credits) == CountryResult::ToLearn, under_half);
        }
    }
}
