# Changelog fragments

Don't edit `CHANGELOG.md` in a PR (every PR doing so made them conflict).
Add one file here instead: `changes/<branch-or-topic>.md`.

Write it as it should appear under **Unreleased**: a `### Added`,
`### Changed`, `### Fixed` or `### Removed` heading, then `-` bullets saying
what changed and why. Use more headings if you need them.

`scripts/collect-changes.sh` moves the fragments into `CHANGELOG.md` and
deletes them. Run it on `main` when naming a version, not in a feature PR.
