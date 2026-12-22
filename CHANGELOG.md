# Changelog

All notable changes to Mi Mundo are recorded here. PRs don't edit this file:
each adds a fragment in [changes/](changes/README.md) describing what changed
and why, and `scripts/collect-changes.sh` moves them under **Unreleased**. When
a build goes onto the iPad as a named version, the Unreleased entries move
under that version.

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versions: [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed
- Portrait layouts (UX review C1, E1). The kid's map now opens, and its
  globe button returns, at a "home" view: in portrait the world fills the
  height below the top bar instead of a thin band across the middle, so
  countries are about three times bigger (pan sideways; zoom out for all
  of it). Landscape is unchanged. The rule is the core's `camera_home`.
  Turning the iPad at the home view moves to the new home view. The flag
  drawing pad puts the canvas full width above the tools in portrait
  (it was about 570 pt wide beside them, with half the screen empty).
- UX review "must" items. Points won in a quiz (sparkles, "+21 this
  quiz") and points to spend (the bag, "53 to spend") look and read
  differently, and neither uses the star of the star rating (D2). The
  results map says how each country went: all right, so close, some
  right or to learn, in deep colours that don't clash with the yellow of
  the country being asked or the pale land, each with its own badge, and
  a key under the top bar (D3; Rust's `country_result`). The end screen
  says "1 right · 1 so close · 1 to learn" (Rust's `result_tally`), words
  the worth line so it doesn't promise full points, and has "See my map"
  (D10). Stars and the 90%/60% thresholds are unchanged; there's no
  "Try the missed ones" yet, as nothing retakes only the missed
  questions. A wrong PIN says so with the tries left before a wait (Rust's
  new `pin_tries_left`), and Cancel works during a lockout (A1, A2).
  Parent home has a Grown-ups section: add another grown-up with their
  own PIN, edit your own name and avatar, change your PIN (A3, A4). A
  quick second tap on "Next question" no longer lands on "Pick it from
  four instead", which now ignores taps for 0.6 s after it appears.
- The parent PIN's lockout schedule (30 s after 3 wrong guesses, 2 min after
  5, 10 min after 7) now lives in the Rust core with unit tests, a proptest
  and mutation testing, as the architecture standard asks. Same answers as
  before; Swift keeps the hashing, counting and storage.

### Added
- The world map works with VoiceOver, Switch Control and Voice Control
  (open since PR #8). Each country on screen is an element with its name
  (or, in a quiz, "Country 2 of 5" so answers stay hidden) and its state:
  to do, answered, chosen. Activating one does what a tap does. The map
  itself says "World map, 12 countries to find" and is adjustable (swipe up
  or down to zoom), with actions to look left, right, up and down and to
  go back to the start (the globe button, renamed from "Show the whole
  world": in portrait the start view fills the height instead). Which countries are listed (visible and big enough,
  or still to find), their touch-sized frames and reading order are the
  Rust core's `listed_countries`. Secret quiz countries keep their number
  for the whole quiz; the list is built only while VoiceOver or Switch
  Control is on. The slow UI test for it runs nightly.
- Rewards shop (§3.5): parents add rewards (name, picture, cost in points)
  under Parent home → Rewards; kids spend points from a points button in
  their top bar and see what's waiting for a grown-up. Parents mark each
  one given, or undo it to give the points back. A kid's points are
  everything their answers earned less what they've spent; a kid never
  sees below zero, parents see the real figure (§5.3). Schema v7 adds
  rewards and redemptions (lightweight migration; new v6 fixture).
  Deleting a kid forever also deletes their redemptions and their flag
  drawings (drawings were left behind before).
- Review of PRs #13–#15 (six reviewers): quiz questions can't be re-rolled
  by tapping away and back; wrong answers skip countries already answered,
  measure distance across the ±180° line and from capitals, and never
  offer a capital that is also right (Jerusalem); a wrong name answer
  shows where the picked country is; kind spoken and announced verdicts,
  VoiceOver focus on each question; yellow (not red) highlight for the
  country being asked; ✓ and ? marks so results don't rely on colour;
  darker orange and green for contrast; Reduce Motion respected; speaker
  buttons moved away from the answers; taps aimed at tiny targets; the
  quiz fits the main landmass (France without Réunion); the top bar fits
  an iPad mini in portrait. Rules: removing the last quiz wraps to the
  first; a clock set ahead and corrected no longer freezes the queue; a
  kid's sitting keeps today's quiz locked for its whole run (a parent's
  doesn't); answers after 10 pm count for the new day; deleting a kid
  recounts who tried today's quiz; quizzes with nothing to ask can't be
  saved or played. Data: schema v4 saves what was offered and picked and
  when, and snapshots the quiz per sitting; a store that can't be opened
  is reported to parents. Content: Pretoria, Mbabane, Malabo and Tarawa;
  Iran in the Middle East, Cyprus in Southern Europe; "West Africa
  (west/east)"; "Bahamas" and "Gambia".
- Playable quizzes (requirements §3.2): kids open today's quiz from their
  top bar, parents from parent home. The map zooms to the quiz's
  countries; tap one (or "Find one for me") and answer its name and
  capital by picking from four, with every choice readable aloud. One try
  per question, then the right answer is shown. Answered countries are
  tinted and named, and their rivers, lakes and landmarks appear. A quiz
  left part-way carries on later; the end screen shows stars, the score
  and points. Second and third tries the same day earn half and a quarter.
- Sittings and answers are saved (schema version 3), each answer with what
  it was worth. A kid's first answer lets the queue move on the next day;
  starting a quiz locks it against edits for the day.
- Rust core: answer choices drawn from the nearest countries
  (`quiz_choices`) and star ratings (`quiz_stars`), with 9 tests.
- Parents can open the explore map from parent home.
- Quiz editor: "Choose on the map" to tap countries in and out (the
  parent's map shows country names; chosen ones are tinted), and
  "Use a whole region" now offers 23 quiz-sized regions of at most 14
  countries (Caribbean, Central America, Balkans, Arabian Peninsula, …),
  grouped by continent.
- Family quiz queue for parents (requirements §5.4): add up to 20 quizzes,
  each a whole region or a hand-picked set of countries with name and
  capital questions and their point values; edit, reorder and remove them;
  see which is today's and which is next. The rule for when today's quiz
  moves on (10 pm Eastern, only if a kid tried it) is in the Rust core
  with 19 tests. Quizzes can't be played yet; that is the next PR.
- Saved data moves to schema version 2 (new quiz tables; existing
  profiles and attendance are kept).
- Country facts mark the 197 independent countries, so "a whole region"
  doesn't include small territories.
- About 100 more Rust tests (163 in all): property tests for the
  projection, geometry, map file formats, scoring, game days and
  attendance; damaged-file tests for World.bin and Features.bin; checks of
  the real bundled map, features and country facts (every capital and
  landmark in the right country, no overlaps, famous places present); and
  tests for the map generators, now library code (`core/src/datagen/`)
  behind the `mapgen` feature. CI runs them with `--features mapgen`.
  They caught Lake Zaysan stored twice, and capital or landmark points that
  the 1:50m borders put in the wrong country (Jerusalem, Marigot, Vatican
  City), all fixed.
- Physical features on the map (requirements §3.1): rivers, lakes,
  deserts, mountain ranges and peaks from Natural Earth, with names that
  appear as you zoom in (bigger features first), placed so they don't
  overlap. Built by a new Rust `featuregen` into `Features.bin`, with tests
  against known places and a CI reproducibility check.
- Landmarks: up to three famous places per country, pinned on the map from
  zoom 4 and listed on the card. UNESCO sites ranked by Wikipedia coverage,
  hand-picked lists for ~55 countries, and heavy topics (memorials, camps,
  prisons) never picked automatically.
- Country card: read-aloud button and a one-to-five-people population
  picture, for kids who can't read yet (PR #8 review).
- A star marks the capital (each capital, for countries with several) of the
  selected country; the card's Capital row uses the same star. Capital
  locations come from a new committed Wikidata snapshot
  (`tools/wikidata-capitals.json`, `tools/fetch-capitals.py`), and the build
  fails if a capital has no location or lies outside its country.
- From the PR #9 review:
  - Lake, desert and range labels now always sit inside their shape. The
    label maths had lost precision, and concave lakes now use their deepest
    point. A test checks every label.
  - English river and range names (Amazon, Euphrates, Apennines…), with
    delta channels, non-deserts and minor US peaks dropped and Fuji, the
    Matterhorn and other famous peaks added.
  - Landmarks: no automatic picks that sit in another country, repeat a
    site or are named after the capital. Hand-picked lists for Ireland,
    Panama, Vatican City, North Macedonia, Hungary, Sudan, Malaysia and
    Singapore. Capital fixes for Cyprus, Mexico and Yemen.
  - In quiz mode, names that name a country not yet guessed (the Niger,
    Lake Chad) stay hidden, and so does the capital star.
  - Read-aloud works with the silent switch on, uses the device language,
    pauses between sentences, stops when the app goes to the background,
    and has a bigger button away from Close. The star and pin on the card
    match the map's, and the population picture uses true powers of ten.
  - Smoother map: one shared label halo instead of one per label, steadier
    label placement, only the visible part of each river drawn, and
    nothing placed under the zoom buttons or the card.
  - Generated map files use pure-Rust maths (`libm`) so they rebuild
    byte-for-byte on any machine; featuregen fails on missing data
    instead of guessing; Wikidata fetches retry.
- Quiz label mode (requirements §3.2): feature and landmark names stay
  hidden until the country they sit in is guessed; the quiz PR switches it
  on.
- Explore map in the kid home (requirements §3.1): Equal Earth projection,
  pan, pinch and double-tap zoom, coarse outlines zoomed out and detailed
  ones zoomed in, no country labels so quiz answers stay hidden. Tap a
  country for a card with its flag, capital, population and languages.
  Projection, map format and tap-testing live in the Rust core with tests
  against real places, so the map can't silently drift.
- Data pipeline (`tools/`): Natural Earth outlines, Wikidata facts (with
  hand overrides) and flag-icons flags, built into committed bundle files;
  `THIRD_PARTY_NOTICES.md` credits the sources.
- Each kid's map position is remembered while the app runs, and "Switch
  player" asks first, so a stray tap doesn't lose a kid's place (PR #4
  review).
- From the PR #8 review: zoom-in / zoom-out / whole-world buttons; select
  on the first tap (no double-tap delay); the card opens on the side away
  from the country; a high-contrast highlight with a ring for tiny islands;
  smooth animated zooms; the world can't be dragged off screen; the map
  fits below the real height of the top bar; a Credits screen in parent
  mode (flag-icons MIT notice, "Made with Natural Earth").
- Places with no permanent residents (Antarctica, South Georgia, French
  Southern Lands, British Indian Ocean Territory) show no People row,
  instead of counting visiting researchers or base staff.
- Border policy (requirements §4): Crimea is drawn as part of Ukraine;
  Western Sahara's Moroccan-administered part stays Morocco; Israel and
  Palestine both list Jerusalem; Taiwan's capital is Taipei.
- Country facts: a committed, dated Wikidata snapshot; best-rank
  populations; ~110 hand fixes (capitals, language order, stale
  populations) applied offline; download checksums; CI checks the
  committed map data matches the tools.
- Pastel globe-in-a-graduation-cap app icon, drawn as an SVG in
  `apple/MiMundo/Design/` (original artwork, so no licensing questions).
- GitHub Actions CI on every PR and push to `main` (fmt, clippy, Rust tests,
  fresh-clone build, iPad simulator build), so a PR can't break the build
  without anyone noticing — there's no second human reviewer.
- Xcode rebuilds the Rust core before each build when `core/` has changed,
  and fails the build with the Rust error if it can't, so pressing Run never
  silently uses stale Rust. `build-core.sh` gains `--if-stale`,
  `--no-project` and `--check`. The stamp records the build's start time and
  profile, `--check` also catches a debug/release mismatch, and the script
  can't exit silently on a missing input (PR #3 review).
- "Who's playing?" launch screen with parent (PIN) and kid profiles,
  first-run parent setup, a kid-management parent home, and a placeholder
  kid home — the entry point every later feature hangs off.
- Attendance logging when a kid picks their profile, with the gauge next to
  their name and a day streak. Game days start at 10 pm US Eastern; that
  rule, the 7-day window and streaks live in the Rust core with tests so
  they can't drift between screens.
- Parent PIN lockout (30 s / 2 min / 10 min, kept across restarts) and
  "Forgot PIN?" via the iPad's Touch ID or passcode, so kids can't guess
  their way into parent mode and a forgotten PIN doesn't strand the parent.
- Kids can be edited, archived (hidden, progress kept, restorable) and only
  then deleted forever, so removing a kid is never an accident.
- Session records (who, game day, start, end) for every player, so the
  parent stats have history from day one.
- Versioned SwiftData schema (V1) with a migration plan, so later model
  changes don't lose data on the iPad.

### Changed
- The rules now live in the Rust core, as docs/ARCHITECTURE.md sets out
  ("Rust decides; Swift shows, stores and talks to iPadOS"). Moved from
  Swift, with unit and property tests in Rust: picking a question's wrong
  answers (nearest countries, look-alike flags, the Jerusalem rule) and
  its seed; the rewards balance, what a kid can afford and the reward
  form's checks; how far the map pans and zooms, fitting a quiz's
  countries and picking a tiny target near a tap; and the shapes of the
  flag outline layouts and which region a tap paints. Nothing a kid or
  parent sees changes, except that a reward's name now counts an emoji as
  one letter (as before) everywhere, and a cost typed with a no-break
  space still saves. Fewer calls into the core while the map draws or is
  dragged, and a question no longer looks up every flag picture unless it
  is a flag question. CI now runs the Rust checks in their own Linux job,
  next to the iPad app job (~10 min for a PR); the slow checks (mutation
  tests of the whole core in 4 shards, 1024-case property tests, all UI
  tests, coverage) run nightly.
- A new game day now starts at 11 pm US Eastern (was 10 pm), for
  attendance, streaks and the quiz queue.
- City-states named like their capital (Singapore, Monaco) are asked for
  their capital again; the review had skipped them.
- Explore map: landmark pins now show only for the selected country (like
  its capital star), at any zoom, so the map isn't cluttered. A landmark
  in the capital (the Colosseum in Rome) sits just beside the star. A
  landmark shared by two countries (Victoria Falls) shows for either.
- Requirements v0.4: multiple parent (admin) accounts; kids can compare
  their quiz scores with their parents' on the same quiz (the family's only
  competition); one family quiz queue of up to 20 quizzes that serves the
  same quiz to everyone, moves on each day only if at least one kid
  attempted it (kids who didn't get no entry), wraps
  around with attempts reset, so practice can be set up ahead of time.
- Parent mode locks the moment the app leaves the screen; kids keep a
  10-minute grace period. Requirements v0.3 records these decisions.
- Build details moved off the parent home into a collapsed "Diagnostics".
- Attendance gauge shows empty segments as outlines and pulses its flame
  when full, so heat doesn't rely on color alone.

### Removed
- The scoring demo screen (`ContentView`), replaced by the launch flow.

### Fixed
- Freehand flags of many thin stripes (Greece, the US, Uruguay, Malaysia,
  Liberia) passed with a rough guess: plain blue and white halves for
  Greece matched three quarters of it, enough to pass with one more
  cell. For a flag of six or more stripes running one way, the drawing now
  needs at least half as many colour changes across them, up to five
  stripes' worth (Greece's 9 stripes need 5 drawn; the US's 13 need 5
  too); fewer stripes still earn the colours credit. Measured on the real
  flags, the rule is on for only seven: Greece, Liberia, Malaysia, Uganda,
  Uruguay, the US and Zimbabwe (a Swift test pins the list). Flags with a
  Union Jack, a cross, rays or an emblem, and flags of up to five stripes,
  are graded as before. The rule lives in the Rust core
  (`grade_freehand`).
- The day streak and attendance gauge could keep showing yesterday's
  values on a screen left open across 10 pm Eastern, or when coming back
  to the app the next day. They now update when the game day changes.
- `game_day_label` / `game_day` can no longer panic on extreme input (that
  would crash the app). Day numbers are pinned by tests.
- Only US time zones are compiled in, cutting ~1.1 MB from the app.
- Failed saves roll back and log instead of failing silently.
- PIN pad Cancel/Delete have full-size tap targets.

### Added (earlier)
- Project scaffold — Rust core exported to Swift via UniFFI, a Swift package
  wrapping it, and an iPad-only SwiftUI app generated by XcodeGen — so game
  rules live in one tested place and the Xcode project stays reviewable.
- Retake scoring (full, ½, ¼, then 0; multiple choice halves; at least 1
  point for any correct answer on attempts 1–3) and the attendance gauge, so
  a kid is never shortchanged to 0 by rounding small point values.
- `--release` switch for `scripts/build-core.sh`, defaulting to a debug build
  (~15 s instead of ~2½ min) to keep day-to-day iteration fast.
- Pinned Rust toolchain and per-developer signing file
  (`Config/Local.xcconfig`) so builds match across machines and a real-iPad
  team ID survives project regeneration.

### Changed
- Requirements v0.2 records the scoring, attendance-day (10 pm ET), profile
  picker and override decisions from the PR #1 review.

### Fixed
- UniFFI's CLI is now only built for the Mac-side generator, shrinking the
  iPad library from ~81 MB to ~20 MB.
- Multi-window is off, so two windows can't hold conflicting quiz state.
- Child-facing text scales with the iPad's text-size setting.
- Build script fails clearly when a required tool is missing instead of
  reporting success.

### Added (planning)
- Requirements doc, README, MIT license, `.gitignore` and this changelog, to
  capture what we're building before writing code.
