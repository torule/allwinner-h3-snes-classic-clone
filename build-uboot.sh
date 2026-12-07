#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UPSTREAM_TAR="$ROOT_DIR/downloads/u-boot-2025.07.tar.gz"
PATCH_FILE="$ROOT_DIR/src/u-boot-fel-ums.patch"

MODE="sd"
if [ "${1:-}" = "--mode" ] && [ -n "${2:-}" ]; then
  MODE="$2"
elif [ "$#" -gt 0 ]; then
  echo "Usage: $0 [--mode sd|fel]" >&2
  exit 1
fi

case "$MODE" in
  sd)
    OUT_BIN="$ROOT_DIR/u-boot-snes-classic.bin"
    ;;
  fel)
    OUT_BIN="$ROOT_DIR/u-boot-fel-ums-snes-classic.bin"
    ;;
  *)
    echo "Invalid mode: $MODE (expected 'sd' or 'fel')" >&2
    exit 1
    ;;
esac

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/uboot-snes-classic.XXXXXX")"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

for tool in arm-linux-gnueabihf-gcc bison flex make patch python3 tar; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "Missing required tool: $tool (install with: sudo apt-get install -y bison flex libssl-dev)" >&2
    exit 1
  }
done

[ -f "$UPSTREAM_TAR" ] || { echo "Missing upstream U-Boot archive: $UPSTREAM_TAR (see README.md to fetch upstream files)" >&2; exit 1; }
[ -f "$PATCH_FILE" ] || { echo "Missing U-Boot patch: $PATCH_FILE" >&2; exit 1; }

SRC_DIR="$WORK_DIR/u-boot-2025.07"
BUILD_DIR="$WORK_DIR/build"

echo "[1/4] Extracting U-Boot 2025.07 and applying board patch..."
tar -xzf "$UPSTREAM_TAR" -C "$WORK_DIR"
patch -d "$SRC_DIR" -p1 < "$PATCH_FILE"

echo "[2/4] Configuring orangepi_pc_plus_defconfig ($MODE mode)..."
mkdir -p "$BUILD_DIR"
make -C "$SRC_DIR" O="$BUILD_DIR" ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- orangepi_pc_plus_defconfig

"$SRC_DIR/scripts/config" --file "$BUILD_DIR/.config" \
  --enable CMD_USB_MASS_STORAGE \
  --enable USB_GADGET \
  --enable USB_GADGET_DOWNLOAD \
  --enable USB_MUSB_GADGET \
  --disable USB_MUSB_HOST \
  --disable DM_USB_GADGET \
  --disable SY8106A_POWER \
  --disable SPL_I2C \
  --disable SUN8I_EMAC \
  --disable USB_EHCI_HCD \
  --disable USB_OHCI_HCD \
  --disable USB_KEYBOARD \
  --disable VIDEO \
  --disable TOOLS_MKEFICAPSULE \
  --set-val MMC_SUNXI_SLOT_EXTRA -1

if [ "$MODE" = "fel" ]; then
  "$SRC_DIR/scripts/config" --file "$BUILD_DIR/.config" \
    --set-val BOOTDELAY 0 \
    --set-str BOOTCOMMAND "ums 0 mmc 0"
else
  # Check front-panel RESET button (PA16, active-low) at power-on; enter UMS if held, else boot normally.
  "$SRC_DIR/scripts/config" --file "$BUILD_DIR/.config" \
    --enable CMD_GPIO \
    --enable USE_PREBOOT \
    --set-str PREBOOT "if gpio input PA16; then ums 0 mmc 0; fi"
fi

make -C "$SRC_DIR" O="$BUILD_DIR" ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- olddefconfig

echo "[3/4] Building U-Boot and SPL..."
make -C "$SRC_DIR" O="$BUILD_DIR" ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- \
  PYTHON_ENABLE=n -j"$(nproc)" u-boot-dtb.img spl/sunxi-spl.bin

echo "[4/4] Assembling $OUT_BIN..."
python3 -c '
import sys
spl_path, ub_path, out_path = sys.argv[1:4]
spl = open(spl_path, "rb").read()
ub = open(ub_path, "rb").read()
assert len(spl) <= 0x8000, f"SPL size {len(spl)} exceeds 32 KiB pad"
pad = 0x8000 - len(spl)
open(out_path, "wb").write(spl + (b"\xff" * pad) + ub)
' "$BUILD_DIR/spl/sunxi-spl.bin" "$BUILD_DIR/u-boot-dtb.img" "$OUT_BIN"

echo "Done: $OUT_BIN ($(stat -c%s "$OUT_BIN") bytes)"
