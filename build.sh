#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UPSTREAM_GZ="$ROOT_DIR/downloads/Lakka-H3.arm-6.1-orangepi-pc-plus.img.gz"
UPSTREAM_DRIVER_C="$ROOT_DIR/downloads/rpi-nintendo-classic-controller/i2c-classic-controller.c"
DRIVER_PATCH="$ROOT_DIR/src/i2c-classic-controller.patch"
DT_OVERRIDE="$ROOT_DIR/src/sun8i-h3-snes-classic.dtsi"
UBOOT_BIN="$ROOT_DIR/u-boot-snes-classic.bin"
OUT_IMG="${OUT_IMG:-$ROOT_DIR/Lakka-H3-snes-classic.img}"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/lakka-build.XXXXXX")"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

for tool in arm-linux-gnueabihf-gcc dtc gzip install patch unsquashfs mksquashfs mcopy md5sum python3 dd; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing required tool: $tool" >&2; exit 1; }
done

[ -f "$UPSTREAM_GZ" ] || { echo "Missing upstream image: $UPSTREAM_GZ (see README.md to fetch upstream files)" >&2; exit 1; }
[ -f "$UPSTREAM_DRIVER_C" ] || { echo "Missing upstream driver source: $UPSTREAM_DRIVER_C (see README.md to fetch upstream files)" >&2; exit 1; }
[ -f "$DRIVER_PATCH" ] || { echo "Missing driver patch: $DRIVER_PATCH" >&2; exit 1; }
[ -f "$DT_OVERRIDE" ] || { echo "Missing Device Tree override: $DT_OVERRIDE" >&2; exit 1; }

if [ ! -f "$UBOOT_BIN" ]; then
  echo "[0/7] Building custom SD U-Boot ($UBOOT_BIN)..."
  "$ROOT_DIR/build-uboot.sh" --mode sd
fi

echo "[1/7] Patching and cross-compiling i2c-classic-controller..."
cp "$UPSTREAM_DRIVER_C" "$WORK_DIR/i2c-classic-controller.c"
patch -p1 -d "$WORK_DIR" < "$DRIVER_PATCH"
arm-linux-gnueabihf-gcc \
  -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard \
  -O2 -Wall -Wextra -static \
  -o "$WORK_DIR/i2c-classic-controller" \
  "$WORK_DIR/i2c-classic-controller.c"

echo "[2/7] Decompressing upstream Lakka image..."
gzip -dc "$UPSTREAM_GZ" > "$WORK_DIR/lakka.img"

PART1_OFFSET="$(python3 -c '
import struct, sys
mbr = open(sys.argv[1], "rb").read(512)
_, _, lba, _ = struct.unpack("<B3xB3xII", mbr[446:462])
print(lba * 512)
' "$WORK_DIR/lakka.img")"

echo "[3/7] Updating Device Tree (part1 offset=$PART1_OFFSET)..."
mcopy -i "$WORK_DIR/lakka.img@@$PART1_OFFSET" ::/sun8i-h3-orangepi-pc-plus.dtb "$WORK_DIR/orig.dtb"
dtc -q -I dtb -O dts -o "$WORK_DIR/orig.dts" "$WORK_DIR/orig.dtb"
cat "$WORK_DIR/orig.dts" "$DT_OVERRIDE" > "$WORK_DIR/combined.dts"
dtc -q -I dts -O dtb -o "$WORK_DIR/sun8i-h3-orangepi-pc-plus.dtb" "$WORK_DIR/combined.dts"

echo "[4/7] Extracting and modifying SYSTEM SquashFS..."
mcopy -i "$WORK_DIR/lakka.img@@$PART1_OFFSET" ::/SYSTEM "$WORK_DIR/SYSTEM.orig"
unsquashfs -d "$WORK_DIR/squashfs-root" "$WORK_DIR/SYSTEM.orig"

# Switch RetroArch default UI from XMB to lightweight RGUI (avoid GPU shader/asset overhead)
sed -i \
  -e 's/^menu_driver = "xmb"$/menu_driver = "rgui"/' \
  -e 's/^menu_thumbnails = "3"$/menu_thumbnails = "0"/' \
  "$WORK_DIR/squashfs-root/etc/retroarch.cfg"

# Disable unused network, file-sharing, and cron services on this offline 256 MB board
for svc in avahi-daemon.service connman.service connman-vpn.service cron.service iwd.service nmbd.service smbd.service wsdd2.service; do
  rm -f "$WORK_DIR/squashfs-root/usr/lib/systemd/system/multi-user.target.wants/$svc"
done

cp -a "$ROOT_DIR/src/overlay/"* "$WORK_DIR/squashfs-root/"
install -m 0755 "$WORK_DIR/i2c-classic-controller" "$WORK_DIR/squashfs-root/usr/bin/i2c-classic-controller"
chmod 0755 \
  "$WORK_DIR/squashfs-root/usr/bin/nintendo-i2c-launch.sh" \
  "$WORK_DIR/squashfs-root/usr/bin/retroarch-wait-drm.sh" \
  "$WORK_DIR/squashfs-root/usr/bin/boot-diag.sh"

mksquashfs "$WORK_DIR/squashfs-root" "$WORK_DIR/SYSTEM.new" \
  -comp lz4 -Xhc -b 131072 \
  -noappend -no-recovery -all-root -pseudo-override \
  -p "usr/bin/busybox m 4755 0 0" \
  -p "usr/lib/dbus/dbus-daemon-launch-helper m 4750 0 81"

MD5="$(md5sum "$WORK_DIR/SYSTEM.new" | awk '{print $1}')"
printf "%s  target/SYSTEM\n" "$MD5" > "$WORK_DIR/SYSTEM.md5"

echo "[5/7] Updating boot partition in image..."
mcopy -i "$WORK_DIR/lakka.img@@$PART1_OFFSET" ::/extlinux/extlinux.conf "$WORK_DIR/extlinux.conf"
if ! grep -q "cma=" "$WORK_DIR/extlinux.conf"; then
  sed -i '/^[[:space:]]*APPEND / s/$/ cma=48M/' "$WORK_DIR/extlinux.conf"
fi
mcopy -o -i "$WORK_DIR/lakka.img@@$PART1_OFFSET" "$WORK_DIR/extlinux.conf" ::/extlinux/extlinux.conf
mcopy -o -i "$WORK_DIR/lakka.img@@$PART1_OFFSET" "$WORK_DIR/sun8i-h3-orangepi-pc-plus.dtb" ::/sun8i-h3-orangepi-pc-plus.dtb
mcopy -o -i "$WORK_DIR/lakka.img@@$PART1_OFFSET" "$WORK_DIR/SYSTEM.new" ::/SYSTEM
mcopy -o -i "$WORK_DIR/lakka.img@@$PART1_OFFSET" "$WORK_DIR/SYSTEM.md5" ::/SYSTEM.md5

echo "[6/7] Installing custom U-Boot (PA16 reset -> USB Mass Storage)..."
UBOOT_SIZE="$(stat -c%s "$UBOOT_BIN")"
MAX_UBOOT_SIZE="$((PART1_OFFSET - 8192))"
if [ "$UBOOT_SIZE" -gt "$MAX_UBOOT_SIZE" ]; then
  echo "U-Boot binary ($UBOOT_SIZE bytes) exceeds pre-partition space ($MAX_UBOOT_SIZE bytes)" >&2
  exit 1
fi
dd if="$UBOOT_BIN" of="$WORK_DIR/lakka.img" bs=1024 seek=8 conv=notrunc status=none

echo "[7/7] Moving final image to $OUT_IMG..."
mv "$WORK_DIR/lakka.img" "$OUT_IMG"
echo "Done: $OUT_IMG"
