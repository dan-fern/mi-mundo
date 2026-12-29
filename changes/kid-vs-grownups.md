### Added
- Kid vs. grown-ups (requirements §3.8). When a grown-up has played the
  same quiz (the same time it came up), the kid's end screen after their
  first try shows "You 42 · Dad 38" as score chips with "8 of 10 right",
  and a "Me vs. grown-ups" tile joins the personal board with the latest
  such quiz and how many quizzes the kid beat a grown-up on. Beating a
  grown-up gets a short burst of stars and "You beat Dad!" (a still trophy
  with Reduce Motion); a tie gets "You tied with Dad!"; behind says "Mom is
  3 points ahead. Try to beat them next quiz!". Nothing shows when no
  grown-up played, which is the usual case. First tries only; beat means more
  points; part credit isn't right. Every comparison is the Rust core's
  `kid_vs_grownups` and `versus_board` (core/src/versus.rs). Only the
  kid's and the non-archived grown-ups' sittings are read. A grown-up's
  own end screen says their first try is the score the kids try to beat
  and their points don't go to the shop.

### Changed
- The quiz end screen's "See my map" and "Done" stay in view when the
  results have to scroll.
- Reopening a quiz sitting with nothing answered yet records the quiz as
  it is now, so a parent's edit in between counts.
