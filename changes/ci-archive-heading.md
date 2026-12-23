### Fixed
- CI on main: the parent archive UI test failed because CI's older Xcode shows the "Archived" heading in capitals. The test now matches either, and checks the Restore button too.

### Changed
- A failed CI run now prints each failed test's message and source line in the log.
- The nightly run is scheduled for 02:12 UTC instead of 06:17, so its results are in earlier (GitHub often starts it hours late).
