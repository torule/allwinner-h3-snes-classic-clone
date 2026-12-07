#!/bin/sh
OUT=/storage/logfiles/boot_diag.txt
mkdir -p /storage/logfiles
{
  echo "=== CMDLINE ==="
  cat /proc/cmdline
  echo "=== MEMORY ==="
  free -m
  echo "=== DEVICES DEFERRED ==="
  cat /sys/kernel/debug/devices_deferred 2>/dev/null || true
  echo "=== REGULATORS ==="
  for d in /sys/class/regulator/regulator.*; do
    [ -d "$d" ] && echo "$d: name=$(cat "$d/name" 2>/dev/null) uV=$(cat "$d/microvolts" 2>/dev/null) state=$(cat "$d/state" 2>/dev/null)"
  done
  echo "=== I2C BUSES & DEVICES ==="
  ls -la /sys/bus/i2c/devices/ 2>/dev/null || true
  for d in /sys/bus/i2c/devices/*; do
    [ -e "$d/name" ] && echo "$d: name=$(cat "$d/name" 2>/dev/null) modalias=$(cat "$d/modalias" 2>/dev/null) driver=$(readlink -f "$d/driver" 2>/dev/null || echo none)"
  done
  echo "=== 1f02400.i2c DRIVER ==="
  ls -la /sys/bus/platform/devices/1f02400.i2c/ /sys/bus/platform/devices/1f02400.i2c/driver 2>&1 || true
  echo "=== CLOCK SUMMARY (CPU/PLL/GPU/DRAM) ==="
  grep -E "pll|cpux|axi|ahb|apb|dram|gpu|mbus" /sys/kernel/debug/clk/clk_summary 2>/dev/null || true
  echo "=== CPUFREQ ==="
  for f in /sys/devices/system/cpu/cpu*/cpufreq/*; do
    [ -r "$f" ] && echo "$f: $(cat "$f" 2>/dev/null)"
  done
  echo "=== THERMAL ==="
  for f in /sys/class/thermal/thermal_zone*/temp; do
    [ -r "$f" ] && echo "$f: $(cat "$f" 2>/dev/null)"
  done
  echo "=== JOURNAL ==="
  journalctl -b --no-pager 2>/dev/null | tail -n 100 || true
  echo "=== DMESG (FILTERED) ==="
  dmesg | grep -v "Fixed dependency cycle"
} > "$OUT" 2>&1
sync
