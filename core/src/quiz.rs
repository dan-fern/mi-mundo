//! Playing a quiz (requirements §3.2): rating a finished sitting, and the
//! generator that shuffles and draws ([`crate::choices`] picks the buttons).

/// Stars for a finished sitting, from how many answers were right: three
/// for 90% or more, two for 60% or more, one for anything right, none
/// otherwise (or for an empty quiz). Strict: part credit isn't right. The
/// parent stats' mastery uses this; what a kid sees is [`credit_stars`].
#[uniffi::export]
pub fn quiz_stars(correct: u32, total: u32) -> u32 {
    Share::of_right(correct, total).stars()
}

/// The stars a kid sees for a quiz of `total` questions whose answers
/// earned these credits, in percent: as [`quiz_stars`], but a "so close"
/// flag counts by its share, ¾ or ½ of a right answer (owner's decision,
/// 28 Dec 2026).
#[uniffi::export]
pub fn credit_stars(credit_percents: Vec<u32>, total: u32) -> u32 {
    let mut share = Share::default();
    for credit in credit_percents {
        share.add(credit);
    }
    share.answered = total;
    share.stars()
}

/// How much of some answers was right, a "so close" one counting by its
/// share. The one place that rule is, for the end screen and the board.
/// Whole numbers only, so exactly 90% is 90%.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub(crate) struct Share {
    /// The answers' credits added up, in percent of one right answer.
    pub(crate) credit: u64,
    pub(crate) answered: u32,
}

impl Share {
    fn of_right(right: u32, answered: u32) -> Self {
        Share {
            credit: u64::from(right) * 100,
            answered,
        }
    }

    /// Counts one more answer; a credit above 100 counts as 100.
    pub(crate) fn add(&mut self, credit_percent: u32) {
        self.credit = self
            .credit
            .saturating_add(u64::from(credit_percent.min(100)));
        self.answered = self.answered.saturating_add(1);
    }

    pub(crate) fn stars(self) -> u32 {
        if self.credit == 0 || self.answered == 0 {
            return 0;
        }
        // The credit is already in percent of one answer.
        let at_least = |percent: u64| self.credit >= u64::from(self.answered) * percent;
        if at_least(90) {
            3
        } else if at_least(60) {
            2
        } else {
            1
        }
    }
}

/// Small, well-known generator (SplitMix64): the same on every device, so
/// tests can pin results. Not for anything secret.
pub(crate) struct SplitMix64(pub(crate) u64);

impl SplitMix64 {
    pub(crate) fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    /// A number in `0..n` (`n` > 0). The tiny bias of `%` doesn't matter
    /// for shuffling four buttons.
    pub(crate) fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    #[test]
    fn the_generator_is_pinned() {
        // Reference output of SplitMix64 for seed 0: if it changes, every
        // iPad's buttons would change too.
        assert_eq!(SplitMix64(0).next(), 0xE220_A839_7B1D_CDAF);
    }

    #[test]
    fn stars_follow_the_share_of_right_answers() {
        assert_eq!(quiz_stars(0, 0), 0);
        assert_eq!(quiz_stars(0, 10), 0);
        assert_eq!(quiz_stars(1, 10), 1);
        assert_eq!(quiz_stars(5, 10), 1);
        assert_eq!(quiz_stars(6, 10), 2);
        assert_eq!(quiz_stars(8, 10), 2);
        assert_eq!(quiz_stars(9, 10), 3);
        assert_eq!(quiz_stars(10, 10), 3);
        assert_eq!(quiz_stars(24, 24), 3);
        assert_eq!(quiz_stars(99, 10), 3, "more right than asked is capped");
        assert_eq!(quiz_stars(u32::MAX, u32::MAX), 3);
    }

    #[test]
    fn stars_change_exactly_at_ninety_and_sixty_percent() {
        assert_eq!(quiz_stars(90, 100), 3);
        assert_eq!(quiz_stars(89, 100), 2);
        assert_eq!(quiz_stars(60, 100), 2);
        assert_eq!(quiz_stars(59, 100), 1);
        assert_eq!(quiz_stars(1, 1000), 1);
        // Not a multiple of ten: 81.8%, 90.9%, 54.5% and 63.6%.
        assert_eq!(quiz_stars(9, 11), 2);
        assert_eq!(quiz_stars(10, 11), 3);
        assert_eq!(quiz_stars(6, 11), 1);
        assert_eq!(quiz_stars(7, 11), 2);
    }

    #[test]
    fn so_close_counts_by_its_share() {
        // 8 right, a mirror image and a miss: 87.5%.
        let mut credits = vec![100; 8];
        credits.extend([75, 0]);
        assert_eq!(credit_stars(credits, 10), 2);
        // 2 right and a mirror image: 91.7%; the right colours: 83%.
        assert_eq!(credit_stars(vec![100, 100, 75], 3), 3);
        assert_eq!(credit_stars(vec![100, 100, 50], 3), 2);
        // Only a so-close flag is still something.
        assert_eq!(credit_stars(vec![50, 0, 0], 3), 1);
        assert_eq!(credit_stars(vec![0, 0], 2), 0);
        assert_eq!(credit_stars(vec![], 0), 0);
    }

    #[test]
    fn credit_stars_change_exactly_at_90_and_60_percent() {
        // 4 right and a ½ flag out of 5 is exactly 90%; a point less isn't.
        assert_eq!(credit_stars(vec![100, 100, 100, 100, 50], 5), 3);
        assert_eq!(credit_stars(vec![100, 100, 100, 100, 49], 5), 2);
        // 2 right and two ½ flags out of 5 is exactly 60%.
        assert_eq!(credit_stars(vec![100, 100, 50, 0, 0], 5), 1);
        assert_eq!(credit_stars(vec![100, 100, 50, 50, 0], 5), 2);
        assert_eq!(credit_stars(vec![100, 100, 50, 49, 0], 5), 1);
    }

    #[test]
    fn unanswered_questions_and_too_much_credit() {
        assert_eq!(credit_stars(vec![100], 2), 1);
        assert_eq!(credit_stars(vec![250, 0], 2), 1, "above 100 counts as 100");
        assert_eq!(credit_stars(vec![100, 100], 1), 3);
        assert_eq!(credit_stars(vec![100], 0), 0);
    }

    proptest! {
        /// Without part credit, the kid's stars are the strict ones.
        #[test]
        fn all_or_nothing_answers_get_the_strict_stars(answers in prop::collection::vec(any::<bool>(), 0..40)) {
            let right = answers.iter().filter(|r| **r).count() as u32;
            let total = answers.len() as u32;
            let credits = answers.iter().map(|r| if *r { 100 } else { 0 }).collect();
            prop_assert_eq!(credit_stars(credits, total), quiz_stars(right, total));
        }

        #[test]
        fn stars_never_go_down_with_more_right_answers(total in 1u32..500, a in 0u32..500, b in 0u32..500) {
            let (low, high) = (a.min(b), a.max(b));
            prop_assert!(quiz_stars(low, total) <= quiz_stars(high, total));
            prop_assert!(quiz_stars(high, total) <= 3);
        }
    }
}
