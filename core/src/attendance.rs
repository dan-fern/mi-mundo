//! Attendance gauge and day streak (requirements §3.6, §3.7).
//!
//! Visits are game-day numbers from [`crate::days::game_day`], logged when a
//! child picks their profile. Duplicates and unsorted input are fine.

use std::collections::BTreeSet;

/// Highest level the gauge shows.
pub const ATTENDANCE_MAX: u32 = 5;

/// Length of the attendance window, including today.
pub const ATTENDANCE_WINDOW_DAYS: i32 = 7;

/// Highest gauge level, exported so the Swift gauge doesn't hard-code it
/// (UniFFI can't export constants directly).
#[uniffi::export]
pub fn attendance_max() -> u32 {
    ATTENDANCE_MAX
}

/// Gauge level from the number of distinct days the child played in the
/// last 7 days. Capped at [`ATTENDANCE_MAX`], the fullest and "hottest" level.
#[uniffi::export]
pub fn attendance_level(days_opened_last_7: u32) -> u32 {
    days_opened_last_7.min(ATTENDANCE_MAX)
}

/// Distinct days played in the 7-day window ending on `today` (today and the
/// 6 days before it). Visits after `today` are ignored.
#[uniffi::export]
pub fn days_played_last_7(visit_days: Vec<i32>, today: i32) -> u32 {
    let first = today.saturating_sub(ATTENDANCE_WINDOW_DAYS - 1);
    visit_days
        .into_iter()
        .filter(|day| (first..=today).contains(day))
        .collect::<BTreeSet<_>>()
        .len() as u32
}

/// Gauge level straight from the visit log.
#[uniffi::export]
pub fn attendance_level_for(visit_days: Vec<i32>, today: i32) -> u32 {
    attendance_level(days_played_last_7(visit_days, today))
}

/// Game days a child may miss in a row without losing their streak
/// (owner's decision, Dec 2026; UX review question 5). The gauge's 5-of-7
/// cap says rest days are fine, so a streak forgives up to two of them.
pub const STREAK_REST_DAYS: i32 = 2;

/// The streak's runs: distinct days played up to `today`, grouped so that
/// no more than [`STREAK_REST_DAYS`] days are missed in a row inside a run.
/// Returns how many days each run played, and the last day of the newest.
fn streak_runs(visit_days: Vec<i32>, today: i32) -> (Vec<u32>, Option<i32>) {
    let days: BTreeSet<i32> = visit_days.into_iter().filter(|d| *d <= today).collect();
    let mut runs: Vec<u32> = Vec::new();
    let mut previous: Option<i32> = None;
    for day in days {
        let continues = previous
            .is_some_and(|p| i64::from(day) - i64::from(p) <= i64::from(STREAK_REST_DAYS) + 1);
        match runs.last_mut() {
            Some(count) if continues => *count += 1,
            _ => runs.push(1),
        }
        previous = Some(day);
    }
    (runs, previous)
}

/// Days played in the current streak. Up to [`STREAK_REST_DAYS`] missed
/// game days in a row don't break it; the streak counts the days played,
/// not the rest days between them. Today hasn't been missed until it ends,
/// so a child who last played 3 days ago (2 rest days, and today still
/// open) keeps their streak.
#[uniffi::export]
pub fn day_streak(visit_days: Vec<i32>, today: i32) -> u32 {
    let (runs, last) = streak_runs(visit_days, today);
    match last {
        Some(last) if i64::from(today) - i64::from(last) <= i64::from(STREAK_REST_DAYS) + 1 => {
            runs.last().copied().unwrap_or(0)
        }
        _ => 0,
    }
}

/// The longest streak ever, by the same rule as [`day_streak`] (and never
/// less than it): "Best: 12" next to "Now: 3" on the personal board.
#[uniffi::export]
pub fn best_day_streak(visit_days: Vec<i32>, today: i32) -> u32 {
    let (runs, _) = streak_runs(visit_days, today);
    runs.into_iter().max().unwrap_or(0)
}

/// Everything a screen needs about one child's attendance, in one FFI call.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct AttendanceSummary {
    /// Gauge level, 0 to `max_level`.
    pub level: u32,
    pub max_level: u32,
    pub days_played_last_7: u32,
    pub streak: u32,
}

#[uniffi::export]
pub fn attendance_summary(visit_days: Vec<i32>, today: i32) -> AttendanceSummary {
    let streak = day_streak(visit_days.clone(), today);
    let days_played_last_7 = days_played_last_7(visit_days, today);
    AttendanceSummary {
        level: attendance_level(days_played_last_7),
        max_level: ATTENDANCE_MAX,
        days_played_last_7,
        streak,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    const TODAY: i32 = 20_000;

    #[test]
    fn caps_at_max() {
        assert_eq!(attendance_level(0), 0);
        assert_eq!(attendance_level(3), 3);
        assert_eq!(attendance_level(5), 5);
        assert_eq!(attendance_level(7), 5);
        assert_eq!(attendance_level(u32::MAX), ATTENDANCE_MAX);
    }

    #[test]
    fn exported_max_matches_const() {
        assert_eq!(attendance_max(), ATTENDANCE_MAX);
    }

    #[test]
    fn window_is_today_plus_previous_six_days() {
        let days = vec![TODAY, TODAY - 6, TODAY - 7, TODAY + 1];
        assert_eq!(days_played_last_7(days, TODAY), 2);
    }

    #[test]
    fn duplicates_and_order_do_not_matter() {
        let days = vec![TODAY - 2, TODAY, TODAY - 2, TODAY, TODAY - 1];
        assert_eq!(days_played_last_7(days, TODAY), 3);
    }

    #[test]
    fn level_for_caps_a_full_week_at_five() {
        let week: Vec<i32> = (TODAY - 6..=TODAY).collect();
        assert_eq!(days_played_last_7(week.clone(), TODAY), 7);
        assert_eq!(attendance_level_for(week, TODAY), 5);
        assert_eq!(attendance_level_for(vec![], TODAY), 0);
    }

    #[test]
    fn streak_counts_back_from_today() {
        assert_eq!(day_streak(vec![TODAY, TODAY - 1, TODAY - 2], TODAY), 3);
        // One rest day in between: both days count, the rest day doesn't.
        assert_eq!(day_streak(vec![TODAY, TODAY - 2], TODAY), 2);
    }

    #[test]
    fn streak_survives_two_rest_days_and_today() {
        assert_eq!(day_streak(vec![TODAY - 1, TODAY - 2], TODAY), 2);
        assert_eq!(day_streak(vec![TODAY - 2, TODAY - 3], TODAY), 2);
        // Last played 3 days ago: 2 rest days, and today isn't over yet.
        assert_eq!(day_streak(vec![TODAY - 3, TODAY - 4], TODAY), 2);
        // 4 days ago: 3 rest days, so it's gone.
        assert_eq!(day_streak(vec![TODAY - 4, TODAY - 5], TODAY), 0);
    }

    #[test]
    fn streak_ignores_future_and_empty() {
        assert_eq!(day_streak(vec![], TODAY), 0);
        assert_eq!(day_streak(vec![TODAY + 1], TODAY), 0);
    }

    #[test]
    fn summary_combines_everything() {
        let days = vec![TODAY, TODAY - 1, TODAY - 2, TODAY - 4, TODAY - 5, TODAY - 6];
        assert_eq!(
            attendance_summary(days, TODAY),
            AttendanceSummary {
                level: 5,
                max_level: 5,
                days_played_last_7: 6,
                // TODAY - 3 is a forgiven rest day.
                streak: 6,
            }
        );
    }

    #[test]
    fn extreme_day_numbers_do_not_overflow() {
        assert_eq!(days_played_last_7(vec![i32::MIN], i32::MIN), 1);
        assert_eq!(day_streak(vec![i32::MIN], i32::MIN), 1);
    }

    #[test]
    fn three_missed_days_in_a_row_break_the_streak() {
        // Two missed days (TODAY-2, TODAY-3) are forgiven...
        assert_eq!(
            day_streak(vec![TODAY, TODAY - 1, TODAY - 4, TODAY - 5], TODAY),
            4
        );
        // ...three (TODAY-2..=TODAY-4) are not.
        assert_eq!(
            day_streak(vec![TODAY, TODAY - 1, TODAY - 5, TODAY - 6], TODAY),
            2
        );
    }

    #[test]
    fn best_streak_is_the_longest_run_and_at_least_now() {
        assert_eq!(best_day_streak(vec![], TODAY), 0);
        let old_run: Vec<i32> = (TODAY - 40..TODAY - 30).collect();
        let mut days = old_run.clone();
        days.extend([TODAY, TODAY - 1]);
        assert_eq!(day_streak(days.clone(), TODAY), 2);
        assert_eq!(best_day_streak(days, TODAY), 10);
        // A run that ended long ago is still the best, though "now" is 0.
        assert_eq!(day_streak(old_run.clone(), TODAY), 0);
        assert_eq!(best_day_streak(old_run, TODAY), 10);
        // Days after today don't count yet.
        assert_eq!(best_day_streak(vec![TODAY + 1, TODAY + 2], TODAY), 0);
    }

    proptest! {
        #[test]
        fn days_played_is_at_most_seven_and_the_distinct_visits(
            visits in prop::collection::vec(19_990i32..20_010, 0..40),
        ) {
            let distinct = visits.iter().collect::<BTreeSet<_>>().len() as u32;
            let played = days_played_last_7(visits, TODAY);
            prop_assert!(played <= 7 && played <= distinct);
        }

        #[test]
        fn summary_agrees_with_the_single_functions(
            visits in prop::collection::vec(19_980i32..20_010, 0..40),
        ) {
            let s = attendance_summary(visits.clone(), TODAY);
            prop_assert_eq!(s.streak, day_streak(visits.clone(), TODAY));
            prop_assert_eq!(s.days_played_last_7, days_played_last_7(visits.clone(), TODAY));
            prop_assert_eq!(s.level, attendance_level_for(visits, TODAY));
            prop_assert!(s.level <= s.max_level);
        }

        #[test]
        fn order_and_duplicates_never_change_the_streak(
            visits in prop::collection::vec(19_980i32..20_010, 0..40),
        ) {
            let mut shuffled = visits.clone();
            shuffled.reverse();
            shuffled.extend(visits.iter().take(5));
            prop_assert_eq!(day_streak(shuffled, TODAY), day_streak(visits, TODAY));
        }
    }

    #[test]
    fn a_year_long_streak_counts_every_day() {
        let year: Vec<i32> = (TODAY - 364..=TODAY).collect();
        assert_eq!(day_streak(year.clone(), TODAY), 365);
        // Missing one day in the middle is forgiven; it just doesn't count.
        let gap: Vec<i32> = year.iter().copied().filter(|&d| d != TODAY - 100).collect();
        assert_eq!(day_streak(gap, TODAY), 364);
        // Missing three in a row cuts it back to the days since.
        let long_gap: Vec<i32> = year
            .into_iter()
            .filter(|&d| !(TODAY - 102..=TODAY - 100).contains(&d))
            .collect();
        assert_eq!(day_streak(long_gap, TODAY), 100);
    }

    proptest! {
        #[test]
        fn the_level_is_days_played_capped(visits in proptest::collection::vec(TODAY - 20..TODAY + 5, 0..40)) {
            // Counted independently of days_played_last_7; 5 is the gauge's top.
            let played = visits
                .iter()
                .copied()
                .filter(|d| (TODAY - 6..=TODAY).contains(d))
                .collect::<BTreeSet<_>>()
                .len() as u32;
            prop_assert_eq!(attendance_level_for(visits, TODAY), played.min(5));
        }

        #[test]
        fn the_streak_matches_counting_back_with_rest_days(visits in proptest::collection::vec(TODAY - 30..TODAY + 5, 0..60)) {
            let streak = day_streak(visits.clone(), TODAY);
            let best = best_day_streak(visits.clone(), TODAY);
            let played: BTreeSet<i32> = visits.iter().copied().filter(|d| *d <= TODAY).collect();
            prop_assert!(streak <= best);
            prop_assert!(best as usize <= played.len());
            // Walk back from today one day at a time, counting played days
            // and stopping after 3 missed in a row (today can't be missed yet).
            let mut expected = 0u32;
            let mut missed = 0;
            for day in (TODAY - 40..=TODAY).rev() {
                if played.contains(&day) {
                    expected += 1;
                    missed = 0;
                } else if day != TODAY {
                    missed += 1;
                    if missed > STREAK_REST_DAYS {
                        break;
                    }
                }
            }
            prop_assert_eq!(streak, expected);
        }
    }
}
