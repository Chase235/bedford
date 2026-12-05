<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/wordmark-dark.svg">
    <img src="docs/wordmark-light.svg" alt="Bedford" width="222">
  </picture>
</p>

<p align="center">Bedford is a Mac app for correspondence chess on Lichess, the open-source chess server.</p>

<p align="center">
  <a href="https://github.com/Chase235/bedford/releases/latest/download/Bedford.dmg"><b>Download for Mac</b></a>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://chasegobble.com/bedford-app">Website</a>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://github.com/Chase235/bedford/releases/latest">Release notes</a>
</p>

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/kasparov-topalov-still.webp">
  <img src="docs/kasparov-topalov.webp" alt="Bedford playing Kasparov v Topalov, 1999. The rook takes on d4, and each check lights the squares from the checking piece to the king.">
</picture>

<p align="center"><sub>Kasparov v Topalov, 1999, in Watch. 86 classic games come with the app.</sub></p>

## Every game on one page

Each game in progress is a small board, with the time left and whose move it is. Cmd-J opens the next one that needs yours. Turn on the menu bar icon in Settings, and the games waiting for you are there without opening the window.

<img src="docs/games.webp" alt="The Games page, with a challenge to answer, four games on your move and four waiting on the opponent.">

## Place a move, then send it

In a correspondence game you place your move on the board first. Return sends it and Escape takes it back. Before you send, keep moving pieces for both sides to try the line.

<img src="docs/move.webp" alt="A correspondence game with the queen placed on d2, and the Send and Take back move buttons under the board.">

## Focus Mode

Cmd-Return puts the board alone on the full screen. Send and Take back come up when you place a move, and Escape brings everything back.

<img src="docs/focus.webp" alt="Focus Mode, with only the board, a placed move, and the Send and Take back move buttons under it.">

## Puzzles without an account

There are 1,949, from the open Lichess set, and each is picked near your puzzle rating. They work offline.

<img src="docs/puzzles.webp" alt="A puzzle on the lime board, with the first right move played.">

## Review, with the mistakes marked

Analyse reads a finished game, marks the mistakes and gives each side's accuracy. It needs Stockfish on your Mac, so run `brew install stockfish` and reopen Bedford.

<img src="docs/review.webp" alt="A finished game in Review, with two blunders marked in the move list.">

## Four boards

Green, lime, slate, and sand and blue. Give each game its own, or set one for all of them in Settings.

<img src="docs/boards.webp" alt="The same position on the green, lime, slate, and sand and blue boards.">

## Get Bedford

Bedford runs on a Mac with Apple silicon and macOS 26 or later. [Download Bedford.dmg](https://github.com/Chase235/bedford/releases/latest/download/Bedford.dmg) (9.2 MB, notarized by Apple) and sign in with your Lichess account. Puzzles, Watch and games on your own Mac work without it.

This is an early build for friends. [Let me know](https://github.com/Chase235/bedford/issues) what breaks, and what feels off in the design or in play.

## Fair play

Bedford does not evaluate the game you are playing, and it never uses the Bot API. Review and Watch close while you play a real-time game. During a correspondence game they close for any game that comes within a move of your position.

## What Bedford reads and sends

Bedford talks to three services. Lichess holds your games, PostHog counts how the app is used, and GitHub holds its updates.

From Lichess, Bedford reads your account, your games and challenges, and the public pages of an opponent you open with Cmd-I. It sends the moves, offers, challenges and chat you make, and the positions you ask it to evaluate. The Lichess sign-in token stays in the Mac's Keychain and goes nowhere but lichess.org.

To PostHog, Bedford sends the screen that is open, a game you start or finish, a puzzle solved or missed, a setting changed, the steps of a sign-in, a move refused, three clicks on one spot within a second, and crashes. It sends the words of any notice the app shows, which can name an opponent. With these go your Mac's model, macOS version, screen size, language and time zone. All of it goes to Bedford's own PostHog project on PostHog's US servers. Bedford never sends your email, your Lichess token, chat text, or a position or move from a game in progress. Set Share usage with Bedford to Off in Settings and it sends nothing.

Once a day, Bedford asks GitHub whether a newer version is out. The request carries Bedford's version and nothing else.

## Build it yourself

You need Xcode 26 or later.

```
git clone https://github.com/Chase235/bedford.git
cd bedford
scripts/build-app.sh
open build/Bedford.app
```

`swift test` runs the tests. A build you make reports usage to the same PostHog project as the download, until you turn off Share usage with Bedford.

Bedford is written in Swift, with AppKit and Core Animation. These are good places to start reading:

- [Motion](Sources/Design/Motion.swift), the springs and durations the pieces move by
- [Board themes](Sources/Design/BoardTheme.swift), the colors of the four boards
- [Pieces](Sources/Board/Pieces), drawn in code
- [Sound](Sources/Board/Sound), synthesized in code
- [Fair play](Sources/FairPlay), the lock that closes Review and Watch

## License

Bedford is open source under the [GNU General Public License, version 3](LICENSE). You may run, study, share and change it. Any copy you share, changed or not, goes out under the same license with its source.

The chess rules come from [ChessCore](Vendor/ChessCore/NOTICE) and the icons from [Phosphor](Vendor/Phosphor/LICENSE), both under the MIT license. The puzzles and the opening names are Lichess's, under CC0. The source of each game in Watch is in its [notice](Sources/Review/Resources/Library/NOTICE).

Bedford plays through the public Lichess API and is not affiliated with Lichess.
