### Changed

- The full iPad CI run is shorter: the simulator boots while the app builds,
  the three drawing-pad UI tests are one, and the language UI test stops once
  the parent's choice is saved (the large-text portrait test answers the
  question). Pull requests now also check that a quiz survives turning the
  iPad.
- New UI test: a parent creates a quiz and the kid is asked about it.

### Fixed

- A passing server error while downloading the map sources is retried instead
  of failing CI.
