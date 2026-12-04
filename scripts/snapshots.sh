#!/bin/bash
# Draws every state at 1512x944 and 1920x1080, scale 2, into prototype/out/app. Add --day for the Day palette, which writes a -day suffix.
set -euo pipefail
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$root"
swift build >/dev/null
bin="$(swift build --show-bin-path)/Bedford"
out="${BEDFORD_OUT:-$root/prototype/out/app}"
extra=("$@")
suffix=""
for flag in ${extra[@]+"${extra[@]}"}; do [ "$flag" = "--day" ] && suffix="-day"; done
for state in overview overview-watch overview-puzzles game placed sent trying realtime-low ended review review-evaluated review-analysed review-refused watch new-game palette settings signed-out calm moves-hidden full-screen turned settings-notify puzzle chat opponent-gone opponent archive engine-game watch-shelf travel-half ask-draw ask-leave back-to-now challenge-armed overview-empty palette-closed puzzle-missed; do
    for size in 1512x944 1920x1080; do
        "$bin" --snapshot "$out/${state}-${size%%x*}${suffix}.png" --size "$size" --scale 2 --state "$state" ${extra[@]+"${extra[@]}"} >/dev/null
    done
done
sample="$(ls "$root"/Sources/Review/Resources/Library/*.pgn | head -1)"
for state in review-pgn review-pgn-refused; do
    for size in 1512x944 1920x1080; do
        "$bin" --snapshot "$out/${state}-${size%%x*}${suffix}.png" --size "$size" --scale 2 --state "$state" --pgn "$sample" ${extra[@]+"${extra[@]}"} >/dev/null
    done
done
echo "Wrote snapshots to $out"
