# Bedford puzzles

`puzzles.csv` holds 1,949 puzzles from the Lichess open puzzle database.

- Source: https://database.lichess.org/#puzzles, the file `lichess_db_puzzle.csv.zst`. Its header gives the snapshot as 2026-11-01.
- Read: 2026-11-29. Only the first 400,000 bytes of the file were read, which hold 6,897 whole rows. The full file was never downloaded.
- License: Creative Commons CC0, as the Lichess database page states. Lichess made the puzzles from games played on lichess.org.

## What was kept

Six of the eleven columns: `PuzzleId`, `FEN`, `Moves`, `Rating`, `RatingDeviation`, `Themes`. No puzzle was written or changed by hand.

A row was kept when all of these held:

- rating from 800 to 2399
- rating deviation of 110 or less, popularity of 80 or more, 100 plays or more
- no opening tag, so no puzzle starts in a named opening
- not the theme `equality`

From what passed, up to 125 rows were drawn from each band of 100 rating points, with a fixed seed. The two highest bands hold fewer: 117 and 82.

## How to read a row

`FEN` is the position before the opponent's move. `Moves` is in UCI: first the opponent's move, then the solver's moves and the opponent's replies in turn. The solver plays the side that is not to move in `FEN`.

`PuzzleBundleTests` replays every row with Bedford's rules library: the position parses and every move of the line is legal.
