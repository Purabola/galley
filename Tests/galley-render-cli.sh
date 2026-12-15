#!/bin/zsh
# CLI checks for the galley-render V2 artist tools: every new flag once on --scene test, then the bad cases.
set -u

cd "$(dirname "$0")/.."
BIN="./.build/release/galley-render"
if [ ! -x "$BIN" ]; then
    echo "missing $BIN (run: swift build -c release)" >&2
    exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/galley-render-cli.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

failures=0

ok() {
    echo "ok   $1"
}

bad() {
    echo "FAIL $1"
    failures=$((failures + 1))
}

# run <name> <expected exit> <output path or empty> -- <args...>
run() {
    local name="$1" want="$2" outfile="$3"
    shift 4
    "$BIN" "$@" >"$TMP/out.txt" 2>"$TMP/err.txt"
    local got=$?
    if [ "$got" -ne "$want" ]; then
        bad "$name: exit $got (want $want) $(tail -1 "$TMP/err.txt")"
        return
    fi
    if [ -n "$outfile" ] && [ ! -s "$outfile" ]; then
        bad "$name: missing or empty output $outfile"
        return
    fi
    ok "$name"
}

# run_text <name> <needle> -- <args...>
run_text() {
    local name="$1" needle="$2"
    shift 3
    "$BIN" "$@" >"$TMP/out.txt" 2>"$TMP/err.txt"
    local got=$?
    if [ "$got" -ne 0 ]; then
        bad "$name: exit $got (want 0)"
        return
    fi
    if ! grep -q "$needle" "$TMP/out.txt"; then
        bad "$name: output has no '$needle'"
        return
    fi
    ok "$name"
}

# --- every new flag once on --scene test ---

run "--seed" 0 "$TMP/seed.png" -- --scene test --seed 42 --out "$TMP/seed.png"
run "--hour" 0 "$TMP/hour.png" -- --scene test --hour 21.5 --out "$TMP/hour.png"
run "--detail" 0 "$TMP/detail.png" -- --scene test --detail 10 --out "$TMP/detail.png"

run "--set drift" 0 "$TMP/set-drift.png" -- --scene test --set drift=4 --out "$TMP/set-drift.png"
run "--set <species>.on" 0 "$TMP/set-on.png" -- --scene test --set probe.on=true --out "$TMP/set-on.png"
run "--set <species>.count" 0 "$TMP/set-count.png" -- --scene test --set probe.count=3 --out "$TMP/set-count.png"
run "--set <species>.size" 0 "$TMP/set-size.png" -- --scene test --set probe.size=0.5 --out "$TMP/set-size.png"
run "--set <species>.spread" 0 "$TMP/set-spread.png" -- --scene test --set probe.spread=0.25 --out "$TMP/set-spread.png"
run "--set <species>.<knob>" 0 "$TMP/set-knob.png" -- --scene test --set probe.speed=0.5 --out "$TMP/set-knob.png"
run "--only" 0 "$TMP/only.png" -- --scene test --only probe --out "$TMP/only.png"
run "--turnaround" 0 "$TMP/turnaround.png" -- --turnaround probe --time 2 --out "$TMP/turnaround.png"

run "--shots" 0 "$TMP/shots.png" -- --scene test --shots 1,2,4 --out "$TMP/shots.png"

"$BIN" --scene test --frames 4 --fps 12 --out "$TMP/seq" >"$TMP/out.txt" 2>"$TMP/err.txt"
got=$?
if [ "$got" -ne 0 ]; then
    bad "--frames --fps: exit $got (want 0)"
elif [ ! -s "$TMP/seq/frame-000.png" ] || [ ! -s "$TMP/seq/frame-003.png" ]; then
    bad "--frames --fps: missing frame PNGs in $TMP/seq"
else
    ok "--frames --fps"
fi

run "--frames starts at --time" 0 "$TMP/seq-time/frame-002.png" -- --scene test --time 3 --frames 3 --fps 12 --out "$TMP/seq-time"

# --- pre-rendered Blender pass frames (committed fixture in Tests/Fixtures/passes) ---

run "--passes" 0 "$TMP/passes.png" -- --passes Tests/Fixtures/passes --cell 10 --out "$TMP/passes.png"
run "--passes --frame" 0 "$TMP/passes-frame.png" -- --passes Tests/Fixtures/passes --frame 1 --cell 10 --out "$TMP/passes-frame.png"
run "--passes --pass-light diffdir" 0 "$TMP/passes-diffdir.png" -- --passes Tests/Fixtures/passes --pass-light diffdir --cell 10 --out "$TMP/passes-diffdir.png"

"$BIN" --passes Tests/Fixtures/passes --frames-out "$TMP/passes-seq" --cell 10 >"$TMP/out.txt" 2>"$TMP/err.txt"
got=$?
if [ "$got" -ne 0 ]; then
    bad "--passes --frames-out: exit $got (want 0)"
elif [ ! -s "$TMP/passes-seq/frame-0001.png" ]; then
    bad "--passes --frames-out: missing frame PNGs in $TMP/passes-seq"
else
    ok "--passes --frames-out"
fi

# malformed pass folders for the bad cases
mkdir -p "$TMP/pass-bad-json" "$TMP/pass-bad-header" "$TMP/pass-bad-size" "$TMP/pass-empty"
printf '{' > "$TMP/pass-bad-json/0001.json"
printf '{"width":4,"height":4,"passes":{}}' > "$TMP/pass-bad-header/0001.json"
cp Tests/Fixtures/passes/* "$TMP/pass-bad-size/"
: > "$TMP/pass-bad-size/0001.depth.f32"

run "--mesh" 0 "$TMP/mesh.png" -- --scene test --mesh --out "$TMP/mesh.png"
run "--depth" 0 "$TMP/depth.png" -- --scene test --depth --out "$TMP/depth.png"
run_text "--metrics fill" "fill " -- --scene test --metrics
run_text "--metrics chars" "chars " -- --scene test --metrics
run_text "--metrics species" "species probe count" -- --scene test --metrics
run_text "--metrics material" "material " -- --scene test --metrics
run_text "--ascii (V2)" "[:;.#]" -- --scene test --ascii --cols 80 --rows 20

# --- bad cases: each must exit 2 ---

run "bad --set probe.count=99" 2 "" -- --scene test --set probe.count=99
run "bad --set nosuch.on=true" 2 "" -- --scene test --set nosuch.on=true
run "bad --shots x" 2 "" -- --scene test --shots x
run "bad --mesh on --scene reef" 2 "" -- --scene reef --mesh
run "bad --depth on --scene reef" 2 "" -- --scene reef --depth
run "bad --metrics on --scene reef" 2 "" -- --scene reef --metrics
run "bad --set probe.size=abc" 2 "" -- --scene test --set probe.size=abc
run "bad --set probe.speed=9" 2 "" -- --scene test --set probe.speed=9
run "bad --set probe.bogus=1" 2 "" -- --scene test --set probe.bogus=1
run "bad --set drift=0.2" 2 "" -- --scene test --set drift=0.2
run "bad --hour 25" 2 "" -- --scene test --hour 25
run "bad --seed abc" 2 "" -- --scene test --seed abc
run "bad --turnaround nosuch" 2 "" -- --turnaround nosuch
run "bad --passes missing dir" 2 "" -- --passes "$TMP/pass-nosuch" --out "$TMP/x.png"
run "bad --passes bad json" 2 "" -- --passes "$TMP/pass-bad-json" --out "$TMP/x.png"
run "bad --passes bad header" 2 "" -- --passes "$TMP/pass-bad-header" --out "$TMP/x.png"
run "bad --passes size mismatch" 2 "" -- --passes "$TMP/pass-bad-size" --out "$TMP/x.png"
run "bad --passes empty dir" 2 "" -- --passes "$TMP/pass-empty" --out "$TMP/x.png"
run "bad --passes --frame 99" 2 "" -- --passes Tests/Fixtures/passes --frame 99 --out "$TMP/x.png"
run "bad --passes --frame abc" 2 "" -- --passes Tests/Fixtures/passes --frame abc --out "$TMP/x.png"
run "bad --passes --pass-light bogus" 2 "" -- --passes Tests/Fixtures/passes --pass-light bogus --out "$TMP/x.png"
run "bad --passes --frame with --frames-out" 2 "" -- --passes Tests/Fixtures/passes --frame 1 --frames-out "$TMP/pass-conflict"
run "bad --frame without --passes" 2 "" -- --frame 1

if [ "$failures" -ne 0 ]; then
    echo "$failures check(s) failed"
    exit 1
fi
echo "all galley-render CLI checks passed"
