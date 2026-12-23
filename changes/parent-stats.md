### Added
- Parent stats (requirements §5.2). Tapping a kid in parent home opens
  their page: a map and list of how well they know each country in a region,
  continent or everywhere, over all time or the last 30 days, from first
  tries or after practice. Learning follows each name, capital and flag
  through its repeat tries (knew it, picked it up, still learning, wobbly,
  missed once), lists what's picked up quickly and what takes longest, and
  says whether it stuck when it came back on a later day. Also countries
  mixed up at least twice, help used on flags, a 30-day trend, the streak,
  and points earned and spent. Every rule is the Rust core's `kid_stats`
  (core/src/stats.rs).
- Flag answers now record whether the tracing outline and the colour hint
  were shown (schema V8). Older answers say "not recorded".

### Changed
- Edit and Archive moved from the kid's row to the bottom of their page,
  and Archive asks first.

### Fixed
- The colour hint is remembered when a kid leaves a flag question on the map
  and comes back, so it still costs its quarter of the points.
