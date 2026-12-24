### Fixed
- With large text, the button at the bottom of a question ("Check my answer", "Next question", "Done") could be below the edge of the card, so a kid might not know it was there. It now always stays in view and the question and answers scroll above it. If the verdict doesn't fit, the card moves down to it by itself.

### Changed
- CI ends a UI test that takes longer than four minutes and tries it again, instead of waiting for the job to run out of time.
- The first-run UI test waits for the "Add" button to stop moving before tapping it.
