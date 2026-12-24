//! Playing a quiz (requirements §3.2): rating a finished sitting, and the
//! generator that shuffles and draws ([`crate::choices`] picks the buttons).

/// Stars for a finished sitting, from how many answers were right: three
/// for 90% or more, two for 60% or more, one for anything right, none
/// otherwise (or for an empty quiz).
#[uniffi::export]
pub fn quiz_stars(correct: u32, total: u32) -> u32 {
    if total == 0 || correct == 0 {
        return 0;
    }
    let correct = u64::from(correct.min(total));
    let total = u64::from(total);
    if correct * 10 >= total * 9 {
        3
    } else if correct * 10 >= total * 6 {
        2
    } else {
        1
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

    proptest! {
        #[test]
        fn stars_never_go_down_with_more_right_answers(total in 1u32..500, a in 0u32..500, b in 0u32..500) {
            let (low, high) = (a.min(b), a.max(b));
            prop_assert!(quiz_stars(low, total) <= quiz_stars(high, total));
            prop_assert!(quiz_stars(high, total) <= 3);
        }
    }
}
