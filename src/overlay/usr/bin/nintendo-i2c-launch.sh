#!/bin/sh
set -eu

pids=""

cleanup() {
  for p in $pids; do
    kill "$p" 2>/dev/null || true
  done
  wait 2>/dev/null || true
  exit 0
}

trap cleanup INT TERM

for dev in 1c2ac00.i2c 1c2b400.i2c; do
  for busdir in /sys/bus/platform/devices/"$dev"/i2c-*; do
    [ -d "$busdir" ] || continue
    bus="${busdir##*/i2c-}"
    /usr/bin/i2c-classic-controller -h -y "$bus" &
    pids="$pids $!"
  done
done

if [ -z "$pids" ]; then
  echo "No Allwinner controller I2C buses found (1c2ac00.i2c / 1c2b400.i2c)" >&2
  exit 1
fi

wait
