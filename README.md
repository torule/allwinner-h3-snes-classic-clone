# Lakka 6.1 for Allwinner H3 SNES Classic Clone

This repository builds a customized **Lakka 6.1 (Allwinner H3)** microSD image for an **Allwinner H3 SNES Classic clone** (256 MB DDR3 variant) with support for its onboard **I2C Nintendo Classic controller ports**, clean shutdown via the front **RESET** button, and USB Mass Storage access via U-Boot.

Because the Allwinner H3 BootROM prioritizes the internal microSD slot (`SDC0` / `mmc0`) before onboard raw NAND flash, Lakka boots entirely from microSD without modifying the stock firmware on NAND. Removing the microSD card restores stock behavior.

---

## Does This Apply to Your Device?

Several visually similar SNES Classic clone PCBs exist with different SoCs, RAM sizes, and controller wiring. Check the criteria below before building.

### Quick Compatibility Checklist

| Component | Expected Hardware |
|---|---|
| **SoC** | **Allwinner H3** (`sun8i-h3`, quad-core ARM Cortex-A7, Mali-400 MP2) |
| **RAM** | **256 MB DDR3** (512 MB H3 clones also boot; see [Optional Steps](#optional-steps)) |
| **Storage** | Internal **microSD slot** (`SDC0` / `mmc0`) + onboard **4 GB raw TSOP-48 NAND** (no eMMC, no onboard Wi-Fi or Ethernet) |
| **Controller Ports** | Front Nintendo/Wii Classic extension ports wired directly to **`TWI0`** (`PA11`/`PA12`, `1c2ac00.i2c`) and **`TWI2`** (`PE12`/`PE13`, `1c2b400.i2c`), responding at I2C address `0x52` |
| **Front Switches** | `POWER` slide switch hard-cuts 5 V input; `RESET` switch is wired active-low to GPIO **`PA16`** (not the SoC hardware reset pin) |
| **Internal Button** | **`UBOOT` / FEL** tactile switch on the PCB |
| **CPU PMIC** | No `SY8106A` I2C voltage regulator on `R_I2C` (`PL0`/`PL1`) |
| **Video / USB** | HDMI output + micro-USB **OTG** port |

### Non-Destructive Verification via USB FEL (Recommended First)

You can identify the SoC safely from a Linux host without modifying anything on the board:

1. Install `sunxi-tools` on your Linux PC:

   ```bash
   sudo apt-get update
   sudo apt-get install -y sunxi-tools
   ```

2. **(Linux USB autosuspend fix)** On Linux hosts, USB autosuspend can suspend the Allwinner FEL BootROM after ~2 seconds and cause `sunxi-fel` to fail with `ERROR: Allwinner USB FEL device not found!`. Add a udev rule in `/etc/udev/rules.d/sunxi.rules`:

   ```udev
   SUBSYSTEMS=="usb", ATTR{idVendor}=="1f3a", ATTR{idProduct}=="efe8", GROUP="plugdev", TEST=="power/control", ATTR{power/control}="on"
   ```

   Reload udev rules:

   ```bash
   sudo udevadm control --reload-rules
   ```

3. Connect the console's micro-USB port to your PC, hold the internal **`UBOOT` / FEL** button on the PCB, and slide `POWER` on.
4. Check `lsusb` for `1f3a:efe8` and run `sunxi-fel version`:

   ```bash
   lsusb | grep 1f3a:efe8
   sunxi-fel version
   ```

   A matching H3 board outputs:

   ```text
   AWUSBFEX soc=00001680(H3) 00000001 ver=0001 44 08 scratchpad=00007e00 00000000 00000000
   ```

### This Guide Does NOT Apply If

- You have a **genuine Nintendo SNES Classic Mini** (uses Allwinner R16 / `hakchi2`, not H3).
- Your clone uses a **Rockchip, Actions, or other non-H3 SoC** (will not enumerate as `1f3a:efe8` / `soc=00001680(H3)`).
- Your clone's front controller ports are wired as **internal USB HID gamepads** rather than I2C Classic Extension ports.

For detailed hardware probing findings (NAND IDs, GPIO pull-ups, I2C protocol readouts, and memory/GPU diagnostics), see [DEVICE_NOTES.md](DEVICE_NOTES.md).

---

## End-State Overview (Device-Specific Customizations)

Flashing the built image provides the following behavior out of the box:

- **Non-destructive microSD boot:** Boots Lakka 6.1 (`Linux 6.18.7`) from the internal microSD card while leaving the onboard raw NAND untouched.
- **Native dual I2C Classic controller support:** Patches and statically cross-compiles `i2c-classic-controller` (derived from `nutki/rpi-nintendo-classic-controller`) using Linux `<linux/i2c.h>` `I2C_SMBUS` ioctls directly, dynamic `uinput` device creation/destruction on hot-plug/disconnect, and clean `SIGINT`/`SIGTERM` handling. At boot, `nintendo-i2c-launch.sh` resolves the `/dev/i2c-*` bus numbers for `1c2ac00.i2c` and `1c2b400.i2c` and runs one `i2c-classic-controller -h -y <bus>` daemon per port, paired with udev joystick tagging and a bundled RetroArch autoconfig (`vendor=4617`, `product=29953`).
- **`RESET` button → clean Linux shutdown:** Because the physical `POWER` slide switch cuts 5 V directly, the Device Tree remaps `gpio-keys` to the front `RESET` switch (`PA16`, active-low) as `KEY_POWER` (`0x74`). Pressing `RESET` while Lakka is running triggers a clean `systemd-logind` (`HandlePowerKey=poweroff`) shutdown before you slide `POWER` off.
- **Hold `RESET` at power-on → USB Mass Storage mode:** Custom mainline U-Boot (`v2025.07`) runs a `PREBOOT` check (`if gpio input PA16; then ums 0 mmc 0; fi`). Holding `RESET` while turning `POWER` on exports the internal microSD card over the micro-USB OTG port (`1f3a:1010`, `UMS disk 0`), letting you copy ROMs, BIOS files, or logs without opening the console.
- **256 MB RAM & 1.008 GHz CPU optimizations:**
  - Sets `cma=48M` in `extlinux/extlinux.conf` (overriding the kernel's `320 MB` CMA default that starves RAM and triggers RetroArch `libgbm` `SIGSEGV` crashes on 256 MB units).
  - Replaces the absent `sy8106a@65` PMIC in the DTB with a fixed `1.20 V` `vdd-cpux` regulator so `cpufreq-dt` scales CPU frequency up to **1.008 GHz** instead of staying stuck at 408 MHz.
  - Loads `lima` early (`modules-load.d/lima.conf`), waits for `sun4i-drm` + `lima` DRM readiness before starting RetroArch, sets `LimitCORE=0`, switches RetroArch's default UI to lightweight **RGUI** (thumbnails disabled), repacks `SYSTEM` with **LZ4** compression (`-comp lz4 -Xhc -b 131072`), sets `vm.min_free_kbytes=4096`, caps volatile `systemd-journald` at `1M`, disables unused DTB peripherals (`mmc1`, `mmc2`, `emac`, `r_i2c`), masks unused background daemons (`avahi-daemon`, `connman`, `connman-vpn`, `cron`, `iwd`, `nmbd`, `smbd`, `wsdd2`), and logs boot diagnostics to `/storage/logfiles/boot_diag.txt`.
- **Emulation scope:** Well-suited for 8-bit/16-bit systems (NES, SNES via Snes9x cores, Genesis, GBA), 2D arcade, and most PS1 titles (`pcsx_rearmed`). Not suited for PS2 or heavy 3D systems.

---

## Repository Layout

Upstream archives/repositories and generated `.img`/`.bin` binaries are excluded via `.gitignore` and must be fetched or built locally.

- `.gitignore` — Excludes `downloads/` and generated image/binary/DTB artifacts.
- `README.md` — This guide.
- `DEVICE_NOTES.md` — Hardware findings gathered via `sunxi-fel` probing and Lakka runtime inspection.
- `build.sh` — Builds `Lakka-H3-snes-classic.img` from `downloads/`, `src/`, and `u-boot-snes-classic.bin`.
- `build-uboot.sh` — Builds custom mainline U-Boot `v2025.07` (`--mode sd` for `u-boot-snes-classic.bin`; `--mode fel` for `u-boot-fel-ums-snes-classic.bin`).
- `build-fel-ums.sh` — Convenience wrapper for `./build-uboot.sh --mode fel`.
- `src/i2c-classic-controller.patch` — Patch against `nutki/rpi-nintendo-classic-controller`'s `i2c-classic-controller.c` removing the `libi2c` dependency, adding hot-plug `uinput` create/destroy, and handling `SIGINT`/`SIGTERM`.
- `src/sun8i-h3-snes-classic.dtsi` — Symbolic Device Tree overrides applied to the upstream `sun8i-h3-orangepi-pc-plus.dtb` extracted from Lakka.
- `src/u-boot-fel-ums.patch` — Patch against U-Boot `v2025.07` implementing `board_usb_init()` for `sunxi-musb` gadget mode and configuring `usb_otg` (`dr_mode = "peripheral"`), while disabling unused peripherals.
- `src/overlay/` — Rootfs overlay added to Lakka's `SYSTEM` SquashFS:
  - `usr/bin/nintendo-i2c-launch.sh` — Resolves `/dev/i2c-*` bus numbers for `1c2ac00.i2c` and `1c2b400.i2c` and launches `i2c-classic-controller -h -y <bus>`.
  - `usr/bin/retroarch-wait-drm.sh` & `usr/lib/systemd/system/retroarch.service.d/wait-drm.conf` — Waits for `sun4i-drm` (`card*`) and `lima` (`renderD*`) before starting RetroArch and sets `LimitCORE=0`.
  - `usr/bin/boot-diag.sh` & `usr/lib/systemd/system/boot-diag.service` (enabled in `retroarch.target.wants`) — Captures boot, clock, regulator, I2C, and journal diagnostics to `/storage/logfiles/boot_diag.txt`.
  - `usr/lib/modules-load.d/lima.conf` — Loads the `lima` GPU kernel module early at boot.
  - `usr/lib/sysctl.d/memory.conf` — Sets `vm.min_free_kbytes=4096`.
  - `usr/lib/systemd/system/nintendo-i2c-controller.service` (enabled in `multi-user.target.wants`, `Before=retroarch.service`).
  - `usr/lib/udev/rules.d/99-nintendo-i2c-controller.rules` — Clears `ID_INPUT_KEY` and sets `ID_INPUT_JOYSTICK="1"`.
  - `etc/systemd/journald.conf.d/99-lowmem.conf` — Sets `RuntimeMaxUse=1M`.
  - `etc/systemd/system/*.service` (`/dev/null` masks) — Masks `avahi-daemon`, `connman`, `connman-vpn`, `cron`, `iwd`, `nmbd`, `smbd`, and `wsdd2`.
  - `etc/retroarch-joypad-autoconfig/udev/Nintendo_I2C_Controller.cfg` — RetroArch `udev` autoconfig (`vendor=4617`, `product=29953`).

---

## Building the Lakka Image

### 1. Prerequisites

On Debian / Ubuntu hosts (equivalent packages work on other Linux distributions):

```bash
sudo apt-get update
sudo apt-get install -y build-essential gcc-arm-linux-gnueabihf device-tree-compiler \
  squashfs-tools mtools bison flex libssl-dev patch python3 git wget
```

If you also plan to probe or flash over USB FEL, install `sunxi-tools`:

```bash
sudo apt-get install -y sunxi-tools
```

### 2. Fetch Upstream Sources

Download the unmodified upstream files into `downloads/` (these are not stored in this repository):

```bash
mkdir -p downloads

wget -O downloads/Lakka-H3.arm-6.1-orangepi-pc-plus.img.gz \
  https://le.builds.lakka.tv/H3.arm/Lakka-H3.arm-6.1-orangepi-pc-plus.img.gz

wget -O downloads/u-boot-2025.07.tar.gz \
  https://github.com/u-boot/u-boot/archive/refs/tags/v2025.07.tar.gz

git clone https://github.com/nutki/rpi-nintendo-classic-controller.git \
  downloads/rpi-nintendo-classic-controller
```

Tested upstream archive SHA-256 checksums:

- `Lakka-H3.arm-6.1-orangepi-pc-plus.img.gz`: `fb82c69d8b100794bf9fd729dc731eeb60f6b7f2e4ce87c4880625ce2d868c32`
- `u-boot-2025.07.tar.gz`: `23d2c49d328419e792725d9e98f3f1911916f36ff138141c11f683f8e02b356e`

### 3. Build the Image

Run `./build.sh` from the repository root (set `OUT_IMG=/path/to/output.img` if you want a custom output filename):

```bash
./build.sh
```

This produces `Lakka-H3-snes-classic.img` (2.0 GiB) and `u-boot-snes-classic.bin`.

### What `build.sh` Performs

1. **Build custom SD U-Boot (`[0/7]`):** If `u-boot-snes-classic.bin` is absent, runs `./build-uboot.sh --mode sd`, which:
   - Extracts `downloads/u-boot-2025.07.tar.gz` into a temporary directory and applies `src/u-boot-fel-ums.patch`.
   - Configures `orangepi_pc_plus_defconfig` with `CMD_USB_MASS_STORAGE`, `USB_GADGET`, `USB_GADGET_DOWNLOAD`, `USB_MUSB_GADGET`, `CMD_GPIO`, `USE_PREBOOT`, and `PREBOOT="if gpio input PA16; then ums 0 mmc 0; fi"`, while disabling `USB_MUSB_HOST`, `DM_USB_GADGET`, `SY8106A_POWER`, `SPL_I2C`, `SUN8I_EMAC`, USB host/keyboard, and video (`MMC_SUNXI_SLOT_EXTRA=-1`).
   - Builds `spl/sunxi-spl.bin` and `u-boot-dtb.img` with `PYTHON_ENABLE=n` (avoiding `swig` / `pylibfdt` host dependencies).
   - Pads `spl/sunxi-spl.bin` to `0x8000` (32 KiB) with `0xff` and appends `u-boot-dtb.img`.
2. **Patch and cross-compile the I2C controller driver (`[1/7]`):** Copies `downloads/rpi-nintendo-classic-controller/i2c-classic-controller.c` to a temporary directory, applies `src/i2c-classic-controller.patch`, and cross-compiles a static ARMv7 hard-float binary (`arm-linux-gnueabihf-gcc -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -O2 -Wall -Wextra -static`).
3. **Decompress the upstream image (`[2/7]`):** Extracts `downloads/Lakka-H3.arm-6.1-orangepi-pc-plus.img.gz` to a temporary working image and reads MBR partition 1's byte offset (`lba=8192` → `4194304`).
4. **Update the Device Tree (`[3/7]`):** Extracts `::/sun8i-h3-orangepi-pc-plus.dtb` via `mcopy`, decompiles it with `dtc`, appends `src/sun8i-h3-snes-classic.dtsi`, and recompiles the DTB.
5. **Customize the `SYSTEM` SquashFS (`[4/7]`):** Extracts `::/SYSTEM`, unpacks it with `unsquashfs`, switches `etc/retroarch.cfg` to `menu_driver = "rgui"` and `menu_thumbnails = "0"`, removes `multi-user.target.wants` symlinks for unused network/file-sharing/cron services, overlays `src/overlay/*` plus the compiled `i2c-classic-controller` binary, repacks `SYSTEM` with LZ4 (`-comp lz4 -Xhc -b 131072 -all-root -pseudo-override`) while preserving setuid/GID permissions on `usr/bin/busybox` (`4755 0 0`) and `usr/lib/dbus/dbus-daemon-launch-helper` (`4750 0 81`), and writes `SYSTEM.md5`.
6. **Update the FAT boot partition (`[5/7]`):** Appends `cma=48M` to `extlinux/extlinux.conf` and writes `extlinux/extlinux.conf`, `sun8i-h3-orangepi-pc-plus.dtb`, `SYSTEM`, and `SYSTEM.md5` back into partition 1 with `mcopy -o`.
7. **Install custom U-Boot and finalize (`[6/7]`–`[7/7]`):** Verifies `u-boot-snes-classic.bin` fits before partition 1, writes it at byte offset `8192` (`bs=1024 seek=8 conv=notrunc`), and moves the final image to `Lakka-H3-snes-classic.img`.

---

## Flashing and Day-to-Day Usage

### Flashing to microSD

Identify your microSD block device (for example `/dev/sdX` via `lsblk`, or `/dev/disk/by-id/...`), unmount any auto-mounted partitions on it, and write the image:

```bash
sudo dd if=Lakka-H3-snes-classic.img of=/dev/sdX bs=4M conv=fsync status=progress
sync
```

To update **only** U-Boot on an already-flashed microSD card without touching Lakka's boot partition or `/storage`:

```bash
./build-uboot.sh --mode sd
sudo dd if=u-boot-snes-classic.bin of=/dev/sdX bs=1024 seek=8 conv=fsync,notrunc status=progress
sync
```

Insert the microSD card into the board's internal slot and power on normally (without holding `UBOOT` or `RESET`).

### Clean Shutdown (`RESET` Button)

While Lakka is running, press the front-panel **`RESET`** button once to trigger a clean `systemd-logind` poweroff. Once video output stops and shutdown completes, slide `POWER` off.

### Accessing the microSD Card via USB Mass Storage (`RESET` at Power-On)

1. Connect the console's micro-USB OTG port to your host PC.
2. Hold the front-panel **`RESET`** button while sliding `POWER` on, then release `RESET`.
3. U-Boot exports the microSD card (`mmc0`) as a USB Mass Storage device (`1f3a:1010`, `UMS disk 0`), giving read/write access to both Lakka's boot partition and `/storage` (ROMs, BIOS files, logs).
4. When finished, safely unmount/eject on the host (`umount` + `sync`, or `eject`):
   - **Power off:** After unmounting cleanly, sliding `POWER` off is safe because U-Boot has no Linux filesystems mounted.
   - **Boot straight into Lakka:** Triggering a SCSI eject (`sudo eject /dev/sdX` or GUI "Eject") while leaving power on causes `ums 0 mmc 0` to exit cleanly and U-Boot proceeds to boot Lakka.

---

## Optional Steps

### Optional 1: Rebuilding `KERNEL` (`Linux 6.18.7`) with Per-CPU Multi-Core SquashFS Decompression

Upstream Lakka 6.1 (`Linux 6.18.7`) compiles SquashFS with single-threaded decompression (`CONFIG_SQUASHFS_DECOMP_SINGLE=y`) and without runtime `threads=` mount selection (`# CONFIG_SQUASHFS_CHOICE_DECOMP_BY_MOUNT is not set`). Enabling `CONFIG_SQUASHFS_COMPILE_DECOMP_MULTI_PERCPU=y` spreads SquashFS decompression across all 4 Cortex-A7 cores while staying module-compatible with `SYSTEM`'s `/usr/lib/kernel-overlays/base/lib/modules/6.18.7/` (`# CONFIG_MODVERSIONS is not set`, `vermagic: 6.18.7 SMP preempt mod_unload ARMv7 p2v8`).

Install the additional build packages:

```bash
sudo apt-get install -y bc cpio xz-utils
```

1. Ensure `Lakka-H3-snes-classic.img` has been built by `./build.sh`, then extract the upstream `KERNEL` and its embedded `newc` `cpio` initramfs (preserving device nodes such as `dev/console`):

   ```bash
   ROOT_DIR="$PWD"
   WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/lakka-kernel.XXXXXX")"
   mcopy -i "$ROOT_DIR/Lakka-H3-snes-classic.img@@4194304" ::/KERNEL "$WORK_DIR/KERNEL.orig"

   python3 - "$WORK_DIR/KERNEL.orig" "$WORK_DIR/initramfs.cpio" <<'EOF'
   import re, sys, zlib
   data = open(sys.argv[1], "rb").read()
   vmlinux = b""
   pos = 0
   while True:
       g = data.find(b"\x1f\x8b\x08", pos)
       if g == -1:
           break
       try:
           dec = zlib.decompress(data[g:], 16 + zlib.MAX_WBITS)
           if len(dec) > len(vmlinux):
               vmlinux = dec
       except Exception:
           pass
       pos = g + 1
   pos = 0
   while True:
       idx = vmlinux.find(b"070701", pos)
       assert idx != -1, "initramfs cpio not found"
       if re.match(rb"^[0-9a-fA-F]{110}$", vmlinux[idx:idx+110]):
           p = idx
           while True:
               h = vmlinux[p:p+110]
               ns, fs = int(h[94:102], 16), int(h[54:62], 16)
               name = vmlinux[p+110:p+110+ns-1]
               p = ((p + 110 + ns + 3) & ~3) + ((fs + 3) & ~3)
               if name == b"TRAILER!!!":
                   open(sys.argv[2], "wb").write(vmlinux[idx:p])
                   sys.exit(0)
       pos = idx + 1
   EOF
   ```

2. Fetch `linux-6.18.7` from kernel.org and Lakka's exact `BUILD_ID` commit (`ad1a27aac8e37e0cf810b243b2bdf9f798e45dd4` from `/etc/os-release`), extract the kernel from tarball (avoiding a `.git` directory so `CONFIG_LOCALVERSION_AUTO=y` preserves `UTS_RELEASE="6.18.7"`), and apply Lakka's patches:

   ```bash
   LAKKA_REV="ad1a27aac8e37e0cf810b243b2bdf9f798e45dd4"
   git clone --depth 1 https://github.com/libretro/Lakka-LibreELEC.git "$WORK_DIR/Lakka-LibreELEC"
   git -C "$WORK_DIR/Lakka-LibreELEC" fetch --depth 1 origin "$LAKKA_REV"
   git -C "$WORK_DIR/Lakka-LibreELEC" checkout "$LAKKA_REV"

   wget -O "$WORK_DIR/linux-6.18.7.tar.xz" https://www.kernel.org/pub/linux/kernel/v6.x/linux-6.18.7.tar.xz
   tar -xf "$WORK_DIR/linux-6.18.7.tar.xz" -C "$WORK_DIR"
   cd "$WORK_DIR/linux-6.18.7"

   for p in "$WORK_DIR"/Lakka-LibreELEC/packages/linux/patches/default/*.patch \
            "$WORK_DIR"/Lakka-LibreELEC/projects/Allwinner/patches/linux/*.patch; do
     patch -p1 --batch --silent < "$p"
   done
   ```

3. Configure using Lakka's Allwinner `.config`, distro overrides, embedded initramfs, and per-CPU SquashFS decompression, then build `zImage`:

   ```bash
   cp "$WORK_DIR/Lakka-LibreELEC/projects/Allwinner/linux/linux.arm.conf" .config
   ./scripts/config --set-str CONFIG_INITRAMFS_SOURCE "$WORK_DIR/initramfs.cpio"
   ./scripts/config --set-str CONFIG_DEFAULT_HOSTNAME "Lakka"
   ./scripts/config --enable CONFIG_HID_PID

   while IFS= read -r OPTION; do
     [ -z "$OPTION" ] && continue
     case "$OPTION" in \#*) continue ;; esac
     NAME="${OPTION%%=*}"; VAL="${OPTION##*=}"
     CUR="$(./scripts/config --state "$NAME" || true)"
     if [ "$VAL" = "$CUR" ] || { [ "$VAL" = "n" ] && [ "$CUR" = "undef" ]; }; then
       continue
     fi
     case "$VAL" in
       y) ./scripts/config --enable "$NAME" ;;
       m) ./scripts/config --module "$NAME" ;;
       n) ./scripts/config --disable "$NAME" ;;
       *) ./scripts/config --undefine "$NAME" ;;
     esac
   done < "$WORK_DIR/Lakka-LibreELEC/distributions/Lakka/kernel_options_overrides"

   ./scripts/config \
     --disable CONFIG_SQUASHFS_COMPILE_DECOMP_SINGLE \
     --disable CONFIG_SQUASHFS_DECOMP_SINGLE \
     --enable CONFIG_SQUASHFS_COMPILE_DECOMP_MULTI_PERCPU \
     --enable CONFIG_SQUASHFS_DECOMP_MULTI_PERCPU

   make ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- olddefconfig
   make -j"$(nproc)" ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- zImage
   ```

4. Generate `KERNEL.md5`, update `Lakka-H3-snes-classic.img`, and clean up the temporary directory:

   ```bash
   cp arch/arm/boot/zImage "$WORK_DIR/KERNEL"
   md5sum "$WORK_DIR/KERNEL" | awk '{printf "%s  target/KERNEL\n", $1}' > "$WORK_DIR/KERNEL.md5"

   mcopy -o -i "$ROOT_DIR/Lakka-H3-snes-classic.img@@4194304" "$WORK_DIR/KERNEL" ::/KERNEL
   mcopy -o -i "$ROOT_DIR/Lakka-H3-snes-classic.img@@4194304" "$WORK_DIR/KERNEL.md5" ::/KERNEL.md5

   cd "$ROOT_DIR"
   rm -rf "$WORK_DIR"
   ```

   *(If updating an already-flashed microSD card via UMS on `/dev/sdX1` before deleting `$WORK_DIR`, use `MTOOLS_SKIP_CHECK=1 mcopy -o -i /dev/sdX1 "$WORK_DIR/KERNEL" ::/KERNEL` and similarly for `KERNEL.md5`, followed by `sync`.)*

### Optional 2: Standalone FEL USB Mass Storage Bootloader (`u-boot-fel-ums-snes-classic.bin`)

If your microSD card does not yet have the custom U-Boot installed (or you want to flash/recover the card without removing it from the internal slot), you can boot `u-boot-fel-ums-snes-classic.bin` over USB FEL to run `ums 0 mmc 0` unconditionally:

```bash
./build-fel-ums.sh
```

1. With the microSD card inserted, hold the internal **`UBOOT` / FEL** button while powering on via micro-USB connected to your PC (`sunxi-fel version` should report `AWUSBFEX soc=00001680(H3)...`).
2. Load U-Boot into RAM:

   ```bash
   sunxi-fel -v uboot u-boot-fel-ums-snes-classic.bin
   ```

3. After a few seconds, the console re-enumerates as USB Mass Storage (`1f3a:1010`, `UMS disk 0`, e.g., `/dev/sdX`) ready for `dd`, `mcopy`, or filesystem edits. Safely unmount before power-cycling.

### Optional 3: Adapting for 512 MB Boards, USB Network Adapters, or Disabling Boot Diagnostics

- **Disable boot diagnostics:** If you do not want `/storage/logfiles/boot_diag.txt` written on every boot, remove `src/overlay/usr/bin/boot-diag.sh`, `src/overlay/usr/lib/systemd/system/boot-diag.service`, and `src/overlay/usr/lib/systemd/system/retroarch.target.wants/boot-diag.service` before running `./build.sh`.
- **Enable USB Wi-Fi / Ethernet & Samba:** Delete the corresponding `/dev/null` symlinks in `src/overlay/etc/systemd/system/` and remove those services from the `for svc in ...` loop in `build.sh` (for example `connman.service`, `iwd.service`, `smbd.service`, `nmbd.service`, `avahi-daemon.service`, `wsdd2.service`).
- **512 MB DDR3 boards:** You can remove or raise `cma=48M` in `build.sh` and keep RetroArch's default `xmb` menu driver if desired.

---

## Verification and Troubleshooting

- **Checking runtime health:** After booting Lakka once, enter `RESET` UMS mode and read `/storage/logfiles/boot_diag.txt` on the second partition. Confirm:
  - `/proc/cmdline` includes `cma=48M` and `free -m` shows ~186 MB usable RAM.
  - `cpufreq` scales up to `1008000` kHz (`1.008 GHz`).
  - `1c2ac00.i2c` and `1c2b400.i2c` appear under `/sys/bus/i2c/devices/`.
  - Journal logs show `Detected device on /dev/i2c-*: ... A4 20 ... 01` when a controller is plugged in, and `lima` / `Mali400` initialized cleanly.
- **`sunxi-fel` drops connection after ~2 seconds:** Ensure the USB autosuspend udev rule for `1f3a:efe8` is installed and active (`cat /sys/bus/usb/devices/*/power/control`).

---

## Upstream Projects and Credits

- **Lakka / LibreELEC:** <https://github.com/libretro/Lakka-LibreELEC> (upstream image: `https://le.builds.lakka.tv/H3.arm/`)
- **I2C Classic Controller Driver:** `nutki/rpi-nintendo-classic-controller` — <https://github.com/nutki/rpi-nintendo-classic-controller> (MIT License)
- **Das U-Boot:** <https://github.com/u-boot/u-boot> (`v2025.07`)
- **linux-sunxi / sunxi-tools:** <https://linux-sunxi.org/FEL>
