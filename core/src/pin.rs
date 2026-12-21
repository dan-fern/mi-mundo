//! Parent PIN lockout (requirements §3.1).
//!
//! After a few wrong PIN guesses in a row the PIN pad locks for a while, and
//! the wait grows with more wrong guesses. Swift counts the guesses and keeps
//! the lock time; this module only decides how long a lock lasts.

/// Wrong guesses in a row before the pad first locks.
pub const LOCKOUT_THRESHOLD: u32 = 3;

/// Lock lengths in seconds: (first failure count of the step, seconds).
/// Counts at or above the last step's start keep its length (the cap).
const STEPS: [(u32, f64); 3] = [(3, 30.0), (5, 120.0), (7, 600.0)];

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

/// Wrong guesses in a row before the pad first locks, for the UI to show.
#[uniffi::export]
pub fn pin_lockout_threshold() -> u32 {
    LOCKOUT_THRESHOLD
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    #[test]
    fn no_lock_below_the_threshold() {
        for failures in 0..3 {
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
    fn the_threshold_is_where_locking_starts() {
        let t = pin_lockout_threshold();
        assert_eq!(t, 3);
        assert_eq!(pin_lockout_seconds(t - 1), None);
        assert!(pin_lockout_seconds(t).is_some());
    }

    proptest! {
        #[test]
        fn locks_never_shrink_start_at_the_threshold_and_stay_bounded(
            a in any::<u32>(),
            b in any::<u32>(),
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
