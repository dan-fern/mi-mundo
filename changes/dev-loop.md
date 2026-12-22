### Added
- `scripts/check.sh` runs a pull request's CI checks locally, and fails on
  Swift expressions that are slow to type-check (CI's older Xcode gives up
  on them). Debug builds now warn about those.
- Changelog entries go in `changes/`, one file per PR, so PRs stop
  conflicting on `CHANGELOG.md`.
