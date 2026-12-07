# Device Notes: Allwinner H3 SNES Classic Clone Board

## 1. Host USB FEL Communication Fix
- USB ID in FEL mode: `1f3a:efe8` (`Allwinner Technology sunxi SoC OTG connector in FEL/flashing mode`).
- On Linux hosts, USB autosuspend (`power/control=auto`, `autosuspend_delay_ms=2000`) can put the FEL BootROM into `suspended` state, causing `sunxi-fel` to time out and the device to disconnect/re-enumerate (`ERROR: Allwinner USB FEL device not found!`).
- Create `/etc/udev/rules.d/sunxi.rules` (then reload udev rules with `sudo udevadm control --reload-rules`):
  ```udev
  SUBSYSTEMS=="usb", ATTR{idVendor}=="1f3a", ATTR{idProduct}=="efe8", GROUP="plugdev", TEST=="power/control", ATTR{power/control}="on"
  ```

## 2. SoC, RAM, and Power Management
- **SoC:** Allwinner **H3** (`AWUSBFEX soc=00001680(H3) 00000001 ver=0001 44 08 scratchpad=00007e00 00000000 00000000`).
- **RAM:** **256 MB DDR3** (`Memory: 186588K/262144K available` with `cma=48M`), verified via Linux `dmesg` (`[mem 0x40000000-0x4fffffff]`). *(Note: Visually similar Allwinner H3 SNES Classic clone PCBs exist in both 256 MB and 512 MB DDR3 variants; these instructions target the 256 MB variant.)*
- **CPU Voltage Regulator (PMIC):** No `SY8106A` I2C regulator is present on `R_I2C` (`PL0`/`PL1` read low with no pull-ups, `3-0065` failed to bind, leaving `vdd-cpux` unregistered, `cpufreq-dt` permanently deferred, and `cpux` stuck at **408 MHz**). Replacing `sy8106a@65` with a `regulator-fixed` `vdd-cpux` (`1.20 V`) and disabling `r_i2c` allows `cpufreq-dt` to probe and scale CPU clocks up to **1.008 GHz** (`CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y`).
- **Power & Reset Switches (`PA16`):** The physical `POWER` slide switch cuts the 5 V input directly and cannot be intercepted in software. Live FEL GPIO probing showed the front-panel `RESET` switch is wired to `PA16` (active-low with external PCB pull-up: `pd=1 float=1 pu=1`, transitioning `1 -> 0` when pressed), rather than the SoC's hardware reset pin. In `sun8i-h3-orangepi-pc-plus.dtb` (patched via `src/sun8i-h3-snes-classic.dtsi`), the unused Orange Pi `gpio-keys/switch-4` (`PL3`) was replaced with `reset-power` on `PA16` (`KEY_POWER`, `linux,code = <0x74>`, `debounce-interval = <20>`) so `systemd-logind` (`HandlePowerKey=poweroff`) performs a clean Linux shutdown when `RESET` is pressed.

## 3. Flash Storage (Raw NAND vs. eMMC / microSD)
- Probing Allwinner `NFC` (`0x01C03000`) via FEL returned:
  - `NAND_ID: 4b44442c 000000a9` (`2C 44 44 4B A9` — Micron/SpecTek 4 GB raw TSOP-48 NAND flash, `ONFI` signature `b'ONFI'` at `0x90 @ 0x20`).
  - `NAND_STATUS` (`0x70`): `0xe0` (`WP#` bit 7 = `1`, `RDY` bit 6 = `1`, `ARDY` bit 5 = `1`, `FAIL` bit 0 = `0`), confirming the raw NAND flash is **not** hardware write-protected.
- Probing `PC` pin pull-ups showed external pull-ups on `PC6`/`PC7` (NAND `R/B#`) and no external pull-ups on `PC8..PC15` (confirming raw NAND rather than eMMC).
- Lakka's `Lakka-v6.x` H3 kernel config (`projects/Allwinner/linux/linux.arm.conf`) has `# CONFIG_MTD is not set`, so raw NAND is not supported by Lakka.
- **Boot medium:** The board has an onboard microSD slot (`SDC0` / `mmc0` on `PF0..PF5`, `cd-gpios` on `PF6`). Allwinner H3 BROM checks `SDC0` before NAND, so Lakka boots directly from the microSD card without touching NAND.

## 4. I2C Game Controller Ports
- GPIO pull-up scanning across `PA`, `PC`, `PD`, `PE`, `PG`, `PL` identified external 3.3V pull-ups on:
  - **`TWI0` (`PA11` = SCL, `PA12` = SDA)** (`i2c@1c2ac00`)
  - **`TWI2` (`PE12` = SCL, `PE13` = SDA)** (`i2c@1c2b400`)
  - (`TWI1` `PA18`/`PA19` read low on both lines and has no pull-ups.)
- Probing `TWI0` (`PA11`/`PA12`) at I2C address `0x52` with a controller attached:
  - Initialization (`0xF0=0x55`, `0xFB=0x00`) succeeded.
  - Device ID (`0xFA`, 6 bytes): `00 00 a4 20 01 01` (Classic / SNES Classic Controller).
  - Standard readout (`0xFE=0x01`): `a0 20 10 00 ff ff 00 00`
  - High-resolution 8-bit readout (`0xFE=0x03`, `-h` flag): `80 80 80 80 00 00 ff ff`
- Because Nintendo I2C controllers share static address `0x52`, each port uses a dedicated I2C bus (`1c2ac00.i2c` for Port 1 and `1c2b400.i2c` for Port 2), and `i2c-classic-controller` is launched once per bus.

## 5. Lakka `Lakka-v6.x` Kernel & Rootfs Findings
- `Lakka-H3.arm-6.1-orangepi-pc-plus.img.gz` uses `GLIBC_2.38`, `Linux 6.18.7` (`Lakka-LibreELEC` `BUILD_ID=ad1a27aac8e37e0cf810b243b2bdf9f798e45dd4`), and ZSTD-compressed SquashFS (`SYSTEM`, block size `1048576`, level `19`).
- Upstream `KERNEL` sets `CONFIG_SQUASHFS_DECOMP_SINGLE=y` (`# CONFIG_SQUASHFS_CHOICE_DECOMP_BY_MOUNT is not set`) and `# CONFIG_MODVERSIONS is not set` (`vermagic: 6.18.7 SMP preempt mod_unload ARMv7 p2v8`). Rebuilding `linux-6.18.7` with the Lakka patches, `linux.arm.conf` + `kernel_options_overrides`, the extracted initramfs `cpio`, and `CONFIG_SQUASHFS_COMPILE_DECOMP_MULTI_PERCPU=y` enables per-CPU SquashFS decompression across all 4 H3 cores while remaining module-compatible with `SYSTEM`'s `/usr/lib/kernel-overlays/base/lib/modules/6.18.7/`.
- Kernel config already enables:
  - `CONFIG_I2C_MV64XXX=y` (Allwinner H3 `TWI` controller)
  - `CONFIG_I2C_CHARDEV=y` (`/dev/i2c-*`)
  - `CONFIG_INPUT_UINPUT=y` (`/dev/uinput`)
  - `CONFIG_INPUT_JOYDEV=y`, `CONFIG_INPUT_EVDEV=y`
- Both `i2c@1c2ac00` and `i2c@1c2b400` were `status = "disabled"` in the stock `sun8i-h3-orangepi-pc-plus.dtb` and were enabled for this board.
- `SYSTEM` contains two special-permission binaries that must retain their permissions/GID when repacking:
  - `usr/bin/busybox` (`4755`, `root:root`)
  - `usr/lib/dbus/dbus-daemon-launch-helper` (`4750`, `root:81`)

## 6. Boot Time, CMA Memory & RetroArch Startup Crash Notes
- Inspecting `/storage/.cache/cores/core.!usr!bin!retroarch.*` from the SD card showed `retroarch` was repeatedly crashing on boot with `SIGSEGV` (`si_signo=11`, `fault_addr=0x20` inside `libgbm.so.1` called from `retroarch`), accompanied by:
  - `DRM_IOCTL_MODE_CREATE_DUMB failed: Cannot allocate memory`
  - `eglSwapBuffers: no front buffer`
- Root cause: Lakka's H3 kernel (`linux.arm.conf`) compiles `CONFIG_CMA_SIZE_MBYTES=320` (intended for 1 GB boards). On this **256 MB** board, a 320 MB CMA default starves normal RAM / fails contiguous allocation during boot, triggering repeated RetroArch crashes and 32–151 MB SD card core dumps via `kernel.core_pattern=/storage/.cache/cores/core.%E.%t.%p`.
- `CONFIG_DRM_SUN4I=y` is built in (`/sys/class/drm/card0`, `DRIVER=sun4i-drm`), while `CONFIG_DRM_LIMA=m` (Mali-400 GPU, `OpenGL ES 2.0 Mesa 25.1.9`) is a loadable kernel module (`DRIVER=lima` on `/sys/class/drm/card1` and `/sys/class/drm/renderD128`) and is not listed in Lakka's stock `modules-load.d`.
- Boot diagnostics (`boot-diag.service`, placed in `retroarch.target.wants` to avoid a `multi-user.target` ordering cycle and run synchronously as `Type=simple` so systemd does not kill backgrounded subshells) confirmed `Detected device on /dev/i2c-1: 00 00 A4 20 03 01`, `Mali400`, and `cma=48M` (`49152K cma-reserved`, `186588K/262144K` available).
- Fixes applied:
  1. Added `cma=48M` to `extlinux/extlinux.conf` (leaving ~186 MB kernel-available RAM + 48 MB CMA for `sun4i-drm` + `lima`).
  2. Loaded `lima` early via `usr/lib/modules-load.d/lima.conf`, added `ExecStartPre` `retroarch-wait-drm.sh` (checking `DRIVER=sun4i-drm` on `card*` and `DRIVER=lima` on `renderD*`) to wait for DRM/GPU readiness, and set `LimitCORE=0` in `retroarch.service.d/wait-drm.conf`.
  3. Disabled absent peripherals in the DTB (`mmc1` SDIO WiFi, `mmc2` eMMC, `emac` Ethernet, `r_i2c`), and added `regulator-fixed` `vdd-cpux` (`1.20 V`) so `cpufreq-dt` scales `cpux` up to `1.008 GHz` instead of staying stuck at `408 MHz`.

## 7. USB Capabilities & Emulation Performance Scope
- **USB OTG vs. Host Ports:** Stock Lakka H3 kernel disables USB gadget drivers (`# CONFIG_USB_ETH is not set`, `# CONFIG_USB_CONFIGFS is not set`, `# CONFIG_USB_G_SERIAL is not set`, `# CONFIG_USB_G_MULTI is not set`), and stock U-Boot lacks `ums`/`fastboot`, so files cannot be copied directly over the micro-USB OTG cable while Lakka is running. However, booting `u-boot-fel-ums-snes-classic.bin` via `sunxi-fel uboot` exports the inserted microSD card (`mmc0`) over USB OTG using U-Boot's `ums 0 mmc 0` gadget (`1f3a:1010`). All four host USB controllers (`ehci0`–`ehci3` / `ohci0`–`ohci3`) are enabled in Lakka for USB storage, USB Wi-Fi/Ethernet, and USB optical drives (`CONFIG_BLK_DEV_SR=y`, `CONFIG_ISO9660_FS=y`, `CONFIG_UDF_FS=y`).
- **Emulation Limits:** Quad-core `ARMv7` Cortex-A7 (up to `1.008 GHz`), Mali-400 MP2 (OpenGL ES 2.0), and 256 MB RAM are suited for 8-bit/16-bit consoles (NES, SNES via `Snes9x 2010` / `Snes9x 2005 Plus` / `Snes9x`, Genesis, GBA), 2D arcade, and most PS1 titles (`pcsx_rearmed`), but cannot run PS2 (`lrps2` is `x86_64`-only and `play` requires far more CPU/GPU/RAM).
