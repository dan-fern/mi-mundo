### Fixed
- With large text, the buttons at the bottom of a question ("Check my answer", "Next question", "Done", "Start drawing") could be below the edge of the card, or off the screen after turning the iPad, so a kid might not know they were there. They now always stay in view. The question and answers scroll above them, and fade out while there is more below.
- If the verdict doesn't fit, the card moves down to it by itself, and after a wrong flag it shows the right one there.

### Changed
- CI ends a UI test that takes longer than four minutes, so a stuck one fails the job by name instead of using up its time.
- The first-run UI test waits for the "Add" button to stop moving before tapping it.
