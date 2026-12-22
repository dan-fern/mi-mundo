### Added
- Personal board (requirements §3.6). A kid taps their avatar or name in
  the top bar to see their own points ever (a trophy, "+N this week"),
  their days and streak ("Streak: 3 days · Best: 12 days"), their best countries (with
  flags) and continents in stars, and "You got better at Africa!" with
  stars before and after. Every number and choice is the Rust core's
  `personal_board` (core/src/board.rs). Strength is first-try accuracy,
  where part credit isn't right; a country ranks after 3 answers and a
  continent after 6 from 2 countries. Most improved compares the last 30
  game days with the 30 before. A new kid sees friendly words, never
  zeros. Every tile can be read aloud. Only the kid's own answers are
  read, and the board has room for kid vs. grown-ups (§3.8) later.

### Changed
- The day streak forgives rest days: up to 2 missed game days in a row
  don't break it (`day_streak`; new `best_day_streak`). The kid's top bar
  says "4-day streak!" instead of "4 days in a row!", since rest days
  can now sit inside a streak.
