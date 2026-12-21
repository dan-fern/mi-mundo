# Architecture: what goes where

Mi Mundo is a SwiftUI app with a Rust core (`core/`), joined by UniFFI.
One rule decides where code goes:

> **Rust decides. Swift shows, stores, and talks to iPadOS.**

## Rust: the rules

Anything that **decides an outcome** or **works out a number someone sees as
a result** goes in the Rust core:

- scoring and credit (§3.4), grading drawn flags (§3.3)
- what a question offers (the four answers, look-alike flags, the Jerusalem
  rule) and what a quiz asks
- the quiz queue, game days, attendance and streaks (§3.7, §5.4)
- the rewards balance and what may be bought (§3.5)
- geometry that decides something: which country a tap hit, how far a
  camera may zoom or pan, which flag region a point is in
- summaries and statistics: the personal board (§3.6), kid vs. grown-ups
  (§3.8), parent stats (§5.2)

Rust code is plain functions over plain values (numbers, strings, lists,
small records). It never sees SwiftData, SwiftUI or CoreGraphics types,
which keeps it testable with `cargo test`, property tests (`proptest`) and
mutation testing (`cargo mutants`, see `core/.cargo/mutants.toml`).

## Swift: the app

- **Showing:** views, layout, animation, accessibility, wording.
- **Storing:** SwiftData models, schema versions and migrations, fixtures.
- **iPadOS:** gestures, drawing and rasterising with CoreGraphics, speech,
  Face ID, PIN hashing (CryptoKit), files and bundles.

Swift fetches what a rule needs, passes it to Rust as plain values, and
saves or shows what comes back. A thin Swift wrapper that turns app types
into Rust records (and back) is fine and expected; the decision itself
isn't made there. A wrapper's doc comment names the Rust function it calls
(`reward_form`, `camera_clamped`…), so a reader can find the rule.

Text rules count letters as a reader sees them (grapheme clusters, via
`unicode-segmentation`), the way Swift's `String.count` does: an emoji or
a flag is one letter. Limits shown in the app (a name's length, the zoom
range, the cost range) come from Rust, never a second copy in Swift.

## Still in Swift, to move

Rules written before this standard that still live in Swift. Move each
when that area is next changed, not for its own sake:

- PIN lockout timing (`PIN.lockout(afterFailures:)`).
- What a parent's verdict on a drawn flag does to its credit
  (`FlagDrawing.setVerdict`).

## Checking a change

- Does this code decide something, or compute a result someone sees? Put it
  in Rust, with tests there. Swift tests then only check the wiring.
- Is it about how something looks, is stored, or talks to the system? Swift.
- Not sure? Prefer Rust if it can be written without any Apple type.

Don't move code to Rust just to move it: wording, formatting for display
("about 68 million people"), and anything built on an Apple API stays in
Swift.
