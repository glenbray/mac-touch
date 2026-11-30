#!/bin/bash
set -euo pipefail
root="$(dirname "$(cd "$(dirname "$0")" && pwd -P)")"
out="${1:-/Users/glen/Documents/projects/firstmate/data/mac-touch-v1/gesture-session.jsonl}"
if [[ -e "$out" ]]; then echo "Refusing to overwrite $out" >&2; exit 1; fi
swift build --package-path "$root" --product touch-recorder >/dev/null
"$root/.build/debug/touch-recorder" "$out" 120 ${2:+"$2"} &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
# Wait for a successful device open before starting the timed prompts.
for _ in {1..100}; do
    [[ -s "$out" ]] && break
    if ! kill -0 "$pid" 2>/dev/null; then wait "$pid"; exit 1; fi
    sleep 0.1
done
if [[ ! -s "$out" ]]; then echo "Recorder did not start within 10 seconds." >&2; exit 1; fi
say_prompt() { printf '\n%s\n' "$1"; }
say_prompt '0–10 seconds: tap individual points around the screen.'; sleep 10
say_prompt '10–20 seconds: double-tap several points.'; sleep 10
say_prompt '20–35 seconds: touch, hold and drag in several directions.'; sleep 15
say_prompt '35–50 seconds: scroll up, down and sideways with two fingers.'; sleep 15
say_prompt '50–65 seconds: pinch two fingers together and apart.'; sleep 15
say_prompt '65–80 seconds: rotate two fingers clockwise and anticlockwise.'; sleep 15
say_prompt '80–95 seconds: long press several points, then two-finger tap.'; sleep 15
say_prompt '95–105 seconds: touch and move three fingers.'; sleep 10
say_prompt '105–115 seconds: rest your palm on the screen, then lift it.'; sleep 10
say_prompt '115–120 seconds: leave the screen untouched.'
wait "$pid"
trap - EXIT
