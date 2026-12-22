//! The rewards shop's rules (requirements §3.5): a kid's balance, what they
//! can afford, and what a parent may set up as a reward.

/// Cheapest a reward may be, in points: nothing is free.
pub const REWARD_COST_MIN: i64 = 1;
/// Dearest a reward may be, in points.
pub const REWARD_COST_MAX: i64 = 10_000;
/// Longest a reward's name may be, in letters: long enough for "Pick the
/// movie on Friday", short enough to fit a card. `u32` to cross to Swift.
pub const REWARD_NAME_MAX_LETTERS: u32 = 40;

/// A kid's points.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct RewardBalance {
    /// Everything their answers earned.
    pub earned: i64,
    /// What they've bought and not had undone.
    pub spent: i64,
    /// The real balance, `earned - spent`. It can go below zero (§5.3): a
    /// parent marking a drawn flag wrong after its points were spent takes
    /// earned below spent, and later points pay that back first. Parents
    /// see this.
    pub net: i64,
    /// What the kid sees and can spend: `net`, never below zero.
    pub available: i64,
}

/// One purchase, as the balance needs it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Purchase {
    pub cost: i64,
    /// Undone by a parent: its points went back.
    pub cancelled: bool,
}

/// A reward as a parent may save it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct RewardForm {
    pub name: String,
    pub cost: i64,
}

/// Every point these awards earned: a negative award (only possible in
/// damaged data) counts as 0, and the sum saturates rather than overflows.
/// The shop's `earned` and the personal board's "points ever" both use
/// this, so they can't drift apart.
pub(crate) fn earned_total(awarded: impl IntoIterator<Item = i64>) -> i64 {
    awarded
        .into_iter()
        .fold(0i64, |sum, p| sum.saturating_add(p.max(0)))
}

/// The balance from what each answer was awarded and what was bought.
/// An answer can't take points away (a negative award, only possible in
/// damaged data, counts as 0); an undone purchase costs nothing. Sums
/// saturate rather than overflow.
#[uniffi::export]
pub fn reward_balance(awarded: Vec<i64>, purchases: Vec<Purchase>) -> RewardBalance {
    let earned = earned_total(awarded);
    let spent = purchases
        .iter()
        .filter(|p| !p.cancelled)
        .fold(0i64, |sum, p| sum.saturating_add(p.cost.max(0)));
    reward_balance_of(earned, spent)
}

/// The balance for totals already added up.
#[uniffi::export]
pub fn reward_balance_of(earned: i64, spent: i64) -> RewardBalance {
    let net = earned.saturating_sub(spent);
    RewardBalance {
        earned,
        spent,
        net,
        available: net.max(0),
    }
}

/// Whether a kid with `balance` can buy something costing `cost`: it must
/// cost something, and no more than what they can spend.
#[uniffi::export]
pub fn reward_affordable(balance: RewardBalance, cost: i64) -> bool {
    cost > 0 && cost <= balance.available
}

/// The reward a parent typed, ready to save, or `None` if Save should stay
/// off: the name trimmed of whitespace, not empty and at most
/// [`REWARD_NAME_MAX_LETTERS`] letters; the cost in range. Letters are
/// counted as a reader sees them (grapheme clusters, as Swift counts), so
/// "🧑‍🍳" or "🇫🇷" is one letter.
#[uniffi::export]
pub fn reward_form(name: String, cost: i64) -> Option<RewardForm> {
    use unicode_segmentation::UnicodeSegmentation;
    let name = name.trim();
    let letters = name.graphemes(true).count();
    let fits = letters > 0 && letters <= REWARD_NAME_MAX_LETTERS as usize;
    (fits && (REWARD_COST_MIN..=REWARD_COST_MAX).contains(&cost)).then(|| RewardForm {
        name: name.to_string(),
        cost,
    })
}

/// [`reward_form`] for the cost as typed in a text field: plain digits only
/// (whitespace around them is fine, as for the name), so "", "12a", "-5",
/// "+5" or "1,000" can't be saved.
#[uniffi::export]
pub fn reward_form_typed(name: String, cost_text: String) -> Option<RewardForm> {
    let digits = cost_text.trim();
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    reward_form(name, digits.parse().ok()?)
}

/// The limits the parent's form shows (and [`reward_form`] checks).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct RewardLimits {
    pub cost_min: i64,
    pub cost_max: i64,
    pub name_max_letters: u32,
}

/// The limits the parent's form shows (and [`reward_form`] checks).
#[uniffi::export]
pub fn reward_limits() -> RewardLimits {
    RewardLimits {
        cost_min: REWARD_COST_MIN,
        cost_max: REWARD_COST_MAX,
        name_max_letters: REWARD_NAME_MAX_LETTERS,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    fn bought(cost: i64) -> Purchase {
        Purchase {
            cost,
            cancelled: false,
        }
    }

    #[test]
    fn earned_less_spent_and_undone_purchases_cost_nothing() {
        let b = reward_balance(
            vec![10, 15, 0],
            vec![
                bought(5),
                Purchase {
                    cost: 20,
                    cancelled: true,
                },
            ],
        );
        assert_eq!(
            b,
            RewardBalance {
                earned: 25,
                spent: 5,
                net: 20,
                available: 20
            }
        );
    }

    #[test]
    fn a_debt_shows_to_parents_but_the_kid_sees_zero() {
        let b = reward_balance_of(10, 25);
        assert_eq!((b.net, b.available), (-15, 0));
        // Later points pay it back first.
        assert_eq!(reward_balance_of(40, 25).available, 15);
    }

    #[test]
    fn a_negative_award_never_takes_points_away() {
        assert_eq!(reward_balance(vec![-50, 10], vec![]).earned, 10);
        assert_eq!(reward_balance(vec![], vec![bought(-5)]).spent, 0);
    }

    #[test]
    fn huge_totals_saturate_instead_of_overflowing() {
        let b = reward_balance(vec![i64::MAX, i64::MAX], vec![]);
        assert_eq!(b.earned, i64::MAX);
        let b = reward_balance(vec![], vec![bought(i64::MAX), bought(i64::MAX)]);
        assert_eq!((b.spent, b.net, b.available), (i64::MAX, -i64::MAX, 0));
        assert_eq!(reward_balance_of(i64::MIN, i64::MAX).net, i64::MIN);
    }

    #[test]
    fn affordable_needs_a_real_cost_within_what_is_available() {
        // Boundaries the proptest only hits by luck.
        let b = reward_balance_of(20, 0);
        assert!(reward_affordable(b, 20) && !reward_affordable(b, 21));
        assert!(!reward_affordable(b, 0) && !reward_affordable(b, -1));
        assert!(!reward_affordable(reward_balance_of(0, 0), 0));
    }

    #[test]
    fn the_form_trims_the_name_and_checks_its_length_and_the_cost() {
        assert_eq!(
            reward_form("  Ice cream \n".into(), 1),
            Some(RewardForm {
                name: "Ice cream".into(),
                cost: 1
            })
        );
        assert_eq!(reward_form("   ".into(), 10), None);
        assert_eq!(reward_form("Ice cream".into(), 0), None);
        assert_eq!(reward_form("Ice cream".into(), REWARD_COST_MAX + 1), None);
        assert!(reward_form("Trip".into(), REWARD_COST_MAX).is_some());
        assert!(reward_form("a".repeat(40), 5).is_some());
        assert_eq!(reward_form("a".repeat(41), 5), None);
        assert!(
            reward_form("é".repeat(40), 5).is_some(),
            "letters, not bytes"
        );
    }

    #[test]
    fn emoji_and_accents_count_as_one_letter_each() {
        // A family (5 scalars), a flag (2), a chef (3), "é" decomposed (2).
        for one in ["👨‍👩‍👧", "🇫🇷", "🧑‍🍳", "e\u{301}"] {
            assert!(reward_form(one.repeat(40), 5).is_some(), "{one} ×40");
            assert_eq!(reward_form(one.repeat(41), 5), None, "{one} ×41");
        }
    }

    #[test]
    fn the_typed_cost_must_be_plain_digits() {
        for (typed, cost) in [
            ("25", 25),
            (" 25\t", 25),
            ("25\n", 25),
            ("\u{a0}25", 25), // a no-break space, as Swift's trim allowed
            ("007", 7),
            ("10000", 10_000),
        ] {
            assert_eq!(
                reward_form_typed("Ice cream".into(), typed.into()).map(|f| f.cost),
                Some(cost),
                "{typed:?}"
            );
        }
        for bad in [
            "",
            " ",
            "12a",
            "-5",
            "+5",
            "1,000",
            "1.5",
            "٣",
            "0",
            "10001",
            "2 5",
            "99999999999999999999",
        ] {
            assert_eq!(
                reward_form_typed("Ice cream".into(), bad.into()),
                None,
                "{bad:?} shouldn't save"
            );
        }
    }

    #[test]
    fn the_limits_the_form_shows_are_the_ones_it_checks() {
        let limits = reward_limits();
        assert_eq!(
            (limits.cost_min, limits.cost_max),
            (REWARD_COST_MIN, REWARD_COST_MAX)
        );
        assert_eq!(limits.name_max_letters, REWARD_NAME_MAX_LETTERS);
        assert!(reward_form("x".into(), limits.cost_min).is_some());
        assert!(reward_form("x".into(), limits.cost_max + 1).is_none());
    }

    proptest! {
        #[test]
        fn the_balance_is_the_sums_and_available_is_never_negative(
            awarded in prop::collection::vec(-100i64..1_000, 0..50),
            purchases in prop::collection::vec((0i64..500, any::<bool>()), 0..30),
        ) {
            let purchases: Vec<Purchase> = purchases.into_iter().map(|(cost, cancelled)| Purchase { cost, cancelled }).collect();
            let b = reward_balance(awarded.clone(), purchases.clone());
            let earned: i64 = awarded.iter().map(|p| (*p).max(0)).sum();
            let spent: i64 = purchases.iter().filter(|p| !p.cancelled).map(|p| p.cost).sum();
            prop_assert_eq!(b, RewardBalance { earned, spent, net: earned - spent, available: (earned - spent).max(0) });
        }

        #[test]
        fn affordable_exactly_from_one_to_available(earned in 0i64..5_000, spent in 0i64..6_000, cost in -10i64..6_000) {
            let b = reward_balance_of(earned, spent);
            prop_assert_eq!(reward_affordable(b, cost), cost >= 1 && cost <= b.available);
        }

        #[test]
        fn buying_whatever_is_affordable_never_overspends(
            steps in prop::collection::vec((0i64..60, 1i64..80, any::<bool>()), 1..80),
        ) {
            // Earn some, try to buy; sometimes undo the last purchase.
            let (mut awarded, mut purchases) = (Vec::new(), Vec::<Purchase>::new());
            for (earn, cost, undo) in steps {
                awarded.push(earn);
                let before = reward_balance(awarded.clone(), purchases.clone());
                if reward_affordable(before, cost) {
                    purchases.push(bought(cost));
                    let after = reward_balance(awarded.clone(), purchases.clone());
                    prop_assert!(after.spent <= after.earned);
                    prop_assert_eq!(after.available, before.available - cost);
                }
                if undo && let Some(last) = purchases.last_mut() {
                    last.cancelled = true;
                }
            }
        }

        #[test]
        fn the_form_accepts_exactly_trimmed_short_names_and_costs_in_range(
            name in "[ \t]{0,2}[a-zé ]{0,45}[ \t]{0,2}",
            cost in -5i64..10_010,
        ) {
            let trimmed = name.trim();
            let ok = !trimmed.is_empty() && trimmed.chars().count() <= 40 && (1..=10_000).contains(&cost);
            let form = reward_form(name.clone(), cost);
            prop_assert_eq!(form.is_some(), ok);
            if let Some(form) = form {
                prop_assert_eq!(form.name, trimmed);
                prop_assert_eq!(form.cost, cost);
            }
            prop_assert_eq!(reward_form_typed(name.clone(), cost.to_string()).is_some(), ok && cost >= 0);
        }
    }
}
