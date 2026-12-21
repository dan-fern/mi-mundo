//! Parent PIN lockout (requirements §3.1).
//!
//! After a few wrong PIN guesses in a row the PIN pad locks for a while, and
//! the wait grows with more wrong guesses. Swift counts the guesses and keeps
//! the lock time; this module only decides how long a lock lasts.

/// Lock lengths in seconds: (first failure count of the step, seconds).
/// Must be ascending in both columns (checked by a test). Counts at or above
/// the last step's start keep its length (the cap).
const STEPS: [(u32, f64); 3] = [(3, 30.0), (5, 120.0), (7, 600.0)];

/// Wrong guesses in a row before the pad first locks: the first step's start.
pub const LOCKOUT_THRESHOLD: u32 = STEPS[0].0;

/// How long to lock after this many wrong guesses in a row, in seconds.
/// `None` below [`LOCKOUT_THRESHOLD`]. Never longer than ten minutes, so a
/// huge count (Swift clamps negatives to 0) is harmless.
#[uniffi::export]
pub fn pin_lockout_seconds(failures: u32) -> Option<f64> {
    STEPS
        .iter()
        .rev()
        .find(|(from, _)| failures >= *from)
        .map(|(_, seconds)| *seconds)
}

/// How many more wrong guesses, after this many in a row, before the pad
/// locks: the last of them locks it. Always at least 1, since once the
/// pad has locked, the next wrong guess locks it again. What the PIN pad
/// tells a parent after a wrong guess (UX review A1).
#[uniffi::export]
pub fn pin_tries_left(failures: u32) -> u32 {
    LOCKOUT_THRESHOLD.saturating_sub(failures).max(1)
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    #[test]
    fn no_lock_below_the_threshold() {
        for failures in 0..LOCKOUT_THRESHOLD {
            assert_eq!(pin_lockout_seconds(failures), None, "{failures}");
        }
    }

    #[test]
    fn every_step_of_the_schedule() {
        let expected = [
            (3, 30.0),
            (4, 30.0),
            (5, 120.0),
            (6, 120.0),
            (7, 600.0),
            (8, 600.0),
            (50, 600.0),
            (u32::MAX, 600.0),
        ];
        for (failures, seconds) in expected {
            assert_eq!(pin_lockout_seconds(failures), Some(seconds), "{failures}");
        }
    }

    #[test]
    fn the_threshold_is_the_first_step_and_where_locking_starts() {
        assert_eq!(LOCKOUT_THRESHOLD, 3);
        assert_eq!(pin_lockout_seconds(LOCKOUT_THRESHOLD - 1), None);
        assert!(pin_lockout_seconds(LOCKOUT_THRESHOLD).is_some());
    }

    #[test]
    fn the_steps_are_ascending_and_locks_grow() {
        assert!(STEPS.windows(2).all(|p| p[0].0 < p[1].0 && p[0].1 < p[1].1));
    }

    #[test]
    fn tries_left_count_down_to_the_first_lock_then_stay_at_one() {
        assert_eq!(pin_tries_left(0), 3);
        assert_eq!(pin_tries_left(1), 2);
        assert_eq!(pin_tries_left(2), 1);
        assert_eq!(pin_tries_left(3), 1);
        assert_eq!(pin_tries_left(u32::MAX), 1);
    }

    proptest! {
        /// Making the wrong guesses left always reaches a lock, and one
        /// fewer never does (below the threshold).
        #[test]
        fn the_tries_left_end_exactly_at_a_lock(failures in prop_oneof![0u32..12, any::<u32>()]) {
            let left = pin_tries_left(failures);
            prop_assert!(left >= 1);
            prop_assert!(pin_lockout_seconds(failures.saturating_add(left)).is_some());
            if failures < LOCKOUT_THRESHOLD {
                prop_assert!(pin_lockout_seconds(failures + left - 1).is_none());
            }
        }

        #[test]
        fn locks_never_shrink_start_at_the_threshold_and_stay_bounded(
            // Small counts too, so the 2->3, 4->5 and 6->7 steps get compared.
            a in prop_oneof![0u32..12, any::<u32>()],
            b in prop_oneof![0u32..12, any::<u32>()],
        ) {
            let (lo, hi) = (a.min(b), a.max(b));
            let at = |n: u32| pin_lockout_seconds(n);
            if lo < LOCKOUT_THRESHOLD {
                prop_assert_eq!(at(lo), None);
            } else {
                prop_assert!(at(lo).unwrap() <= at(hi).unwrap());
            }
            if let Some(s) = at(hi) {
                prop_assert!((30.0..=600.0).contains(&s));
            }
            prop_assert_eq!(at(hi).is_some(), hi >= LOCKOUT_THRESHOLD);
        }
    }
}
