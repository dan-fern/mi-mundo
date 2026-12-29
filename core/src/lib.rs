//! Mi Mundo core: game rules shared with the SwiftUI app.
//!
//! Everything marked `#[uniffi::export]` is callable from Swift.

pub mod attendance;
pub mod board;
pub mod choices;
#[cfg(feature = "mapgen")]
pub mod datagen;
pub mod days;
pub mod flag_shapes;
pub mod flags;
pub mod freehand;
pub mod map;
pub mod pin;
pub mod practice;
pub mod queue;
pub mod quiz;
pub mod random_quiz;
pub mod results;
pub mod review;
pub mod rewards;
pub mod scoring;
pub mod standing;
pub mod stats;
pub mod versus;

pub use attendance::{
    AttendanceSummary, attendance_level, attendance_level_for, attendance_summary, best_day_streak,
    day_streak, days_played_last_7,
};
pub use board::{
    BoardAnswer, BoardImprovement, BoardLevel, BoardStreak, BoardStrength, PersonalBoard,
    personal_board,
};
pub use choices::{
    AskedAbout, ChoiceCountry, ChoiceOwner, QuestionChoices, askable_kinds, flag_look_alikes,
    question_choices, question_seed,
};
pub use days::{game_day, game_day_label};
pub use flag_shapes::{FlagRegion, FlagShape, flag_layout_shapes, flag_region_at};
pub use flags::{
    FlagOutlineGrade, flag_colours_match, flag_layout_choices, flag_layout_regions, flag_palette,
    grade_flag_outline,
};
pub use freehand::{
    DrawCredit, FreehandGrade, classify_pixels, draw_credit_percent, flag_stripe_changes,
    grade_freehand, stripe_flag_min_changes,
};
pub use pin::{pin_lockout_seconds, pin_tries_left};
pub use practice::{
    AlreadyQueued, PracticeCountry, PracticeSuggestion, QueuedQuiz, practice_suggestions,
};
pub use queue::{
    QueueState, QueueStep, queue_from_today, queue_initial_state, queue_max, queue_play_next,
    queue_set_today, queue_step, queue_today,
};
pub use quiz::{credit_stars, quiz_stars};
pub use random_quiz::{QuizCandidate, RandomQuiz, RandomQuizScope, random_quiz, shuffled_queue};
pub use results::{
    AnswerOutcome, CountryResult, ResultTally, answer_outcome, country_result, result_tally,
};
pub use review::{DrawingSeen, NewDrawings, new_drawings};
pub use rewards::{
    Purchase, RewardBalance, RewardForm, RewardLimits, reward_affordable, reward_balance,
    reward_balance_of, reward_form, reward_form_typed, reward_limits,
};
pub use scoring::{
    attempt_worth_quarters, points_for_attempt, points_with_credit, points_with_help,
};
pub use standing::{TryAnswer, is_missed, quiz_standing, standing_credit};
pub use stats::{
    CountryStats, EarnedPoints, FlagHelp, HelpUse, KidStats, KindStats, Learning, LearningCounts,
    LearningQuestion, Mastery, MixUp, QuestionRound, RoundLabel, SpentPoints, StatsAnswer,
    StatsCountry, StatsScore, StatsTally, StatsWindow, Stick, Trend, TrendDirection, TryMark,
    kid_stats, stats_latest_region, stats_points,
};
pub use versus::{
    VersusAnswer, VersusBoard, VersusGrownUp, VersusMood, VersusOutcome, VersusPlayer, VersusQuiz,
    VersusScore, VersusSitting, kid_vs_grownups, versus_board,
};

uniffi::setup_scaffolding!();

/// Version of the Rust core, shown in the app so we can tell builds apart.
#[uniffi::export]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_core_version_is_three_numbers() {
        let version = crate::core_version();
        let parts: Vec<&str> = version.split('.').collect();
        assert!(
            parts.len() == 3 && parts.iter().all(|p| p.parse::<u32>().is_ok()),
            "{version:?}"
        );
    }
}
