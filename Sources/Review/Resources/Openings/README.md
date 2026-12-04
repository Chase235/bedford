# Opening names

The five files `a.tsv` to `e.tsv` are the lichess-org/chess-openings data set, unchanged.

- Source: https://github.com/lichess-org/chess-openings
- Commit: 48a8c0e733facfdc9a3723fe882e51ec28014074 (2026-11-20)
- License: CC0 1.0 Public Domain Dedication. The data set's README says: "As a collection of facts, this data set is in the public domain."
- Shape: three tab-separated columns, `eco`, `name` and `pgn`. 3,865 rows.

`index.tsv` is made from those five files and is what the app reads. Each row is the position a line ends on, then `eco` and `name`. Playing out every line takes about a minute, so it is done once here and not at launch. Make it again after the five files change:

    BEDFORD_WRITE_OPENINGS=1 swift test --filter "OpeningBookTests/writeIndex"

The test "The index agrees with the data set's own lines" checks a sample of rows on every run.

Bedford reads the index in `Sources/Review/Openings.swift`. A name is looked up with a viewing permit, so it is never shown on a game in progress.
