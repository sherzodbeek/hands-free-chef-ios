#!/usr/bin/env bash
# Starts the kitchen simulator: the Mosquitto broker (TLS, port 8883), a Bonjour
# advertisement so the iPhone app finds it automatically, and the simulated devices with their
# dashboard (http://localhost:8080). Ctrl-C stops everything.
#
# Extra arguments go to simulator.py, e.g. ./run.sh --delay-ms 100
set -euo pipefail

cd "$(dirname "$0")"
[[ -f runtime/mosquitto.conf ]] || { echo "Run ./simulator/setup.sh first." >&2; exit 1; }

MOSQUITTO="$(command -v mosquitto || true)"
[[ -z "$MOSQUITTO" && -x /opt/homebrew/sbin/mosquitto ]] && MOSQUITTO=/opt/homebrew/sbin/mosquitto
[[ -z "$MOSQUITTO" && -x /usr/local/sbin/mosquitto ]] && MOSQUITTO=/usr/local/sbin/mosquitto
[[ -n "$MOSQUITTO" ]] || { echo "Mosquitto not found. Run: brew install mosquitto" >&2; exit 1; }

cleanup() {
  trap - EXIT INT TERM
  kill $(jobs -p) 2>/dev/null || true
  wait 2>/dev/null || true
}
trap cleanup EXIT INT TERM

"$MOSQUITTO" -c runtime/mosquitto.conf &
sleep 0.5
kill -0 $! 2>/dev/null || { echo "The broker did not start (is port 8883 already in use?)." >&2; exit 1; }

# Bonjour: the app browses for _mqtt._tcp on the local network.
dns-sd -R "HandsFree Kitchen Hub" _mqtt._tcp local 8883 >/dev/null &

.venv/bin/python simulator.py "$@"
