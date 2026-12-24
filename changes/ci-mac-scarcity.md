### Added
- A `full-ui` label: a PR with it runs every UI test in its own CI run, so no second hand-started run is needed.

### Changed
- CI jobs that got no Mac are retried once straight away, then by an hourly sweep, up to six attempts within a day.
