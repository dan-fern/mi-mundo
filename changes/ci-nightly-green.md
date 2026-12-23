### Changed

- Nightly mutation tests now leave out code that only the map-data build tools
  run (CI already compares the files they write byte for byte), and new unit
  tests cover what the first full run showed untested: map hit testing and
  geometry, the world outline, the personal board's tie-breaks and unfinished
  "Me vs. grown-ups" sittings.

### Fixed

- A CI job that GitHub never gave a runner (and cancelled after 15 minutes) is
  now asked for again, up to two times.
