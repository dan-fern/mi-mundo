//! Which flag drawings are waiting for a grown-up to look (parent home's
//! "Waiting for you", requirements §5.3).

/// One flag drawing, as far as "has a grown-up looked?" cares.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct DrawingSeen {
    pub artist_id: String,
    /// Seconds from any fixed start, the same one as `last_looked`.
    pub drawn_at: f64,
    /// A parent has given their own verdict.
    pub has_verdict: bool,
}

/// The drawings no grown-up has looked at yet.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct NewDrawings {
    pub count: u32,
    /// Who drew them, each once, in the order of `kid_ids`.
    pub artist_ids: Vec<String>,
}

/// A drawing is new if one of `kid_ids` (the kids not archived) drew it
/// after a grown-up last opened the drawings on this iPad, and no parent
/// has given it a verdict.
#[uniffi::export]
pub fn new_drawings(
    drawings: Vec<DrawingSeen>,
    kid_ids: Vec<String>,
    last_looked: f64,
) -> NewDrawings {
    let new: Vec<&DrawingSeen> = drawings
        .iter()
        .filter(|d| !d.has_verdict && d.drawn_at > last_looked && kid_ids.contains(&d.artist_id))
        .collect();
    NewDrawings {
        count: u32::try_from(new.len()).unwrap_or(u32::MAX),
        artist_ids: kid_ids
            .into_iter()
            .filter(|kid| new.iter().any(|d| d.artist_id == *kid))
            .collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn drawing(artist: &str, drawn_at: f64, has_verdict: bool) -> DrawingSeen {
        DrawingSeen {
            artist_id: artist.into(),
            drawn_at,
            has_verdict,
        }
    }

    fn kids(ids: &[&str]) -> Vec<String> {
        ids.iter().map(|&id| id.into()).collect()
    }

    fn new(drawings: Vec<DrawingSeen>) -> NewDrawings {
        new_drawings(drawings, kids(&["kit", "mia"]), 100.0)
    }

    #[test]
    fn only_drawings_made_after_the_last_look_are_new() {
        assert_eq!(new(vec![drawing("kit", 101.0, false)]).count, 1);
        assert_eq!(new(vec![drawing("kit", 100.0, false)]).count, 0);
        assert_eq!(new(vec![drawing("kit", 99.0, false)]).count, 0);
    }

    #[test]
    fn a_drawing_with_a_verdict_has_been_looked_at() {
        assert_eq!(new(vec![drawing("kit", 101.0, true)]).count, 0);
    }

    #[test]
    fn a_grown_up_or_an_archived_kid_is_not_waited_for() {
        let found = new(vec![drawing("pat", 101.0, false)]);
        assert_eq!((found.count, found.artist_ids), (0, Vec::new()));
    }

    #[test]
    fn every_drawing_counts_and_each_artist_is_named_once_in_the_kids_order() {
        let found = new(vec![
            drawing("mia", 103.0, false),
            drawing("kit", 102.0, false),
            drawing("mia", 101.0, false),
        ]);
        assert_eq!(found.count, 3);
        assert_eq!(found.artist_ids, kids(&["kit", "mia"]));
    }

    #[test]
    fn a_kid_with_nothing_new_is_not_named() {
        let found = new(vec![
            drawing("mia", 101.0, false),
            drawing("kit", 1.0, false),
        ]);
        assert_eq!(found.artist_ids, kids(&["mia"]));
    }
}
