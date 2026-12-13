# Journeys puzzles

`journeys.csv` holds 14,461 puzzles from the Lichess open puzzle database, for the drills inside Journeys. The Puzzles screen keeps its own set in the Review module.

- Source: https://database.lichess.org/#puzzles, the file `lichess_db_puzzle.csv.zst`, served with a last-modified date of 2026-12-01. All 6,217,718 rows were read on 2026-12-12.
- License: Creative Commons CC0, as the Lichess database page states.
- Written by `scripts/journeys-puzzles.py`, with a fixed seed. Chase chose this size on 2026-12-12 (option A, 40 per band).

## What was kept

The same six columns and quality rules as the Puzzles set, with the floor lowered to 400 for beginners:

- rating from 400 to 2399
- rating deviation of 110 or less, popularity of 80 or more, 100 plays or more
- no opening tag, and not the theme `equality`

For each of the 19 journey themes and each band of 100 rating points, up to 40 puzzles carrying that theme were sampled. A puzzle with two journey themes appears once.

| Theme | Puzzles | Theme | Puzzles |
|---|---|---|---|
| hangingPiece | 1,005 | backRankMate | 1,053 |
| trappedPiece | 726 | smotheredMate | 641 |
| fork | 1,462 | anastasiaMate | 688 |
| pin | 1,224 | arabianMate | 783 |
| skewer | 865 | hookMate | 768 |
| discoveredAttack | 1,144 | cornerMate | 759 |
| doubleCheck | 948 | pawnEndgame | 1,099 |
| mateIn1 | 2,518 | promotion | 1,492 |
| mateIn2 | 3,137 | advancedPawn | 2,368 |
| rookEndgame | 1,400 | | |
