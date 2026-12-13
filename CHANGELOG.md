# Changelog

## 2026-12-14 — real framebuffer address, hardware round 1

- Stock Android's `atag,videolfb` (read over ADB, read-only) reports the LK framebuffer at
  **0x7f2c0000**, 7 MiB VRAM, LCM `gc9503w_wvga_dsi_vdo_ctc` (video mode) - not 0x7f1c0000 as
  the upstream DTS says. Patch 0003 corrects the DTS; patch 0002 draws at the real address.
- Hardware round 1: minimal kernel bisected to `armv8_pmu_driver_init` (level 6 #492), then
  with `CONFIG_ARM_PMU=n` to `inet6_init` (#503); the hang point moves with the config.
  lscorcia's pmOS config and the unpatched 512 MiB DTB hang the same way (no USB, ~63 s
  watchdog). `maxcpus=1` panics instead. USB gadget has never appeared.
- `docs/LSCORCIA_BOOT_COMPARISON.md`: his exact boot recipe and the difference list.
- `scripts/windows/x04g-bisect.ps1` (adaptive checkpoint bisection) and
  `scripts/windows/mk-ckpt-image.ps1` (header v0/v2, self-tested against stock boot.img).

## 2026-12-13 — Phase 1A: panel checkpoint trace, watchdog kick, initcall map in CI

- `patches/kernel/0002`: `reset_at` now defaults to `0xFFFFFFFF`. Checkpoint `0` (first level-0
  initcall) collided with the old "disabled" value, which is why the last CI run failed its QEMU
  smoke test. New `flags` field: draw the checkpoint number on LK's framebuffer
  (`0x7f1c0000`, a8r8g8b8, fbcon rotate:3), kick the MTK watchdog (`0x10007000`), optional 5 s
  hold before the reset.
- CI: `initcall-map.json` is generated from `vmlinux` + `System.map` and uploaded with the
  kernel artifact; artifact upload no longer depends on the QEMU smoke test; the zimage64
  test-image step is removed (LK's native 64N2 path is the one that runs our kernel).
- `scripts/windows/mk-ckpt-image.ps1`: Windows-native checkpoint image builder (no WSL/Python),
  self-tested byte-for-byte against the stock `boot.img` backup.
- `.gitattributes`: keep `*.patch` / `*.sh` LF on Windows checkouts.

## 2026-11-08 — checkpoint batch 1: hang is in initcall level 6/7

- C00…C22 reset in ~3 s (reached); C24/C25 hit the ~62.8 s watchdog. The kernel boots through
  early setup, SMP and initcall levels 0–5, and hangs in device_initcall (6) or late_initcall (7).
- Patch 0002: checkpoint 10000*level + index before every initcall; initcall-map.py maps
  indices to function names. Bisection batch: L6 every 36 initcalls + C23 + L7#48.

## 2026-11-08 — LK path fully proven; kernel boot checkpoints

- P4/P4b (smc 0x82000115) and P5 (LK native 64N2 path, gzip'd stub) all reset in ~2.7 s:
  LK, ATF, 64-bit switch, decompression, DT handling all work. The failure is inside our kernel.
- patches/kernel/0002: debug checkpoints (PSCI reset at checkpoint N, patched per image).
- mk-ckpt-images.sh, C00 real-kernel entry probe, x04g-probe-batch.ps1 (unattended runs, CSV).

## 2026-11-08 — probe results: 32-bit handover works, 64-bit switch is the problem

- P1/P2 reset at 2.8 s (LK runs our image, mainline DT fine); P0 stock reset at 6.5 s;
  P3 (smc 0x82000200, zimage64's call) hung until the ~62 s watchdog.
- lk.bin: LK's 64-bit jump is smc 0x82000115 (r1 entry, r2 DT, r3 0, r4 1).
- New probes P4/P4b (0x82000115 with r3 = 0 / non-zero) and P5 (native 64N2 path, gzip'd
  arm64 reset stub).

## 2026-11-08 — T7 result, LK probes

- T7 (zimage64, CI-built) on hardware: no USB, reset at 62.6 s — identical to native64 runs.
- scripts/linux/lk-probes: P1 (32-bit PSCI-reset stub), P3 (zimage64-style AArch32→AArch64
  switch via smc 0x82000200, then PSCI reset), P0/P2 (stock control / stock DT, local only).
  Encodings checked with objdump; not runnable in QEMU (MediaTek SiP call).

## 2026-11-08 — fix flaky emulated USB self-test (CI run #7)

- CI #7 failed in the QEMU self-test: emulated host side requested DHCP before its NCM link had
  carrier (`ST2 DHCP lease on usb1:` empty, `host 0`). Gadget side and ACM shell were fine.
  Reproduced locally (1/6). Self-test now waits for host carrier and retries udhcpc; it powers the
  VM off when done. Local result: 12/12 passes. Device behaviour unchanged (code only runs with
  `x04g.selftest=1`).

## 2026-11-08 — switch to the zimage64 boot route

- T5/T6 on hardware: no kernel output on screen (photo), no USB, reset at 62.9 s — same as T4.
  Conclusion: LK's native 64-bit path does not start our kernel on this firmware.
- New route (pmaports practice for 32-bit-firmware MTK devices, tested by lscorcia on MT8167):
  32-bit zImage path + zimage64 shim (ATF smc 0x82000200 → AArch64).
- configs/bootimg-x04g.env: measured boot.img parameters + pinned zimage64/udt/uzlib commits.
- scripts/linux/build-zimage64.sh, scripts/linux/mkbootimg-x04g.sh (no stock image needed;
  native64 mode reproduces the stock-derived header exactly).
- CI builds the shim and the T7/T8 RAM-boot images as artifacts (gitlab.com is not reachable
  from the development sandbox, so the shim is built in GitHub Actions).

## 2026-11-08 — T4 result, initcall-debug images

- T4 on hardware: no USB enumeration within 63 s, then reset (timeline from x04g-usb-monitor).
- T5/T6: `initcall_debug` on the panel via simpledrm (mtk_drm_init blacklisted); T5 also
  blacklists OP-TEE, eFuse, HW RNG, thermal, DEVAPC initcalls. QEMU: blacklist honoured, READY.
- LK cmdline buffer measured from lk.bin: 2048 bytes, panics on overflow.

## 2026-11-08 — fix: monitor script aborted on fastboot's stderr

- x04g-usb-monitor.ps1: Windows PowerShell 5.1 turned fastboot's stderr progress lines into a
  terminating error (ErrorActionPreference=Stop), aborting right after "Sending". fastboot now
  runs as a .NET process with both streams captured (tested with a stderr-writing stub).

## 2026-11-08 — USB-only debugging (no UART available)

- Kernel: built-in legacy g_serial + U_SERIAL_CONSOLE (`console=ttyGS0`): kernel log on a Windows
  COM port from the moment the MUSB controller probes; dummy_hcd as module for emulator tests.
- Diagnostic init rewritten: timestamped stages S01–S10 + heartbeat (kmsg/USB console, file,
  panel), unbinds g_serial and binds configfs ACM+NCM (falls back to g_serial), `getty -L`
  shell, DHCP + telnet on 172.16.42.1, NCM interface name from configfs, 8 s UDC wait.
- Emulated self-test (QEMU + dummy_hcd): g_serial bound at kernel stage, switch to composite,
  host-side DHCP lease 172.16.42.2, ACM shell round-trip. Added to CI.
- scripts/windows/x04g-usb-monitor.ps1: fastboot boot + timestamped USB/COM/network timeline,
  pulls stage log and report over serial.
- docs/USB_DEBUGGING.md: channels, expected Windows enumeration, failure reading table.
- New primary test image x04g-T4-usbdiag.img; T1/T2 rebuilt with the new kernel.

## 2026-11-08 — first hardware boot attempt

- `fastboot boot x04g-diag-boot.img`: LK accepted (Booting OKAY), no kernel output on screen,
  reset to Android after ~20 s.
- LK `cmd_boot` analysed: address checks pass, kernel inflated from the download buffer,
  dconfig overlay check is a stub that always succeeds.
- Timing canary initramfs (`canary-init`) and three RAM-boot test images (T1–T3) to locate the
  hang without UART; diagnostic init now feeds /dev/watchdog0.

## 2026-11-08 — first boot image (RAM boot), LK analysed

- backup-x04g-adb.ps1: the user's run showed every LF expanded to CRLF (su behind a tty). Script
  now undoes this when the raw hash mismatches and accepts only a device-hash match. The user's
  six images were repaired the same way; all match the device SHA-256.
- Static analysis of the stock LK: bootopt parsing, 512 KiB kernel alignment rule for 64-bit,
  gzip-only decompress, v2 DTB / appended DTB, `/memory` rewrite, fastboot `boot` command exists
  (BOOT_ARCHITECTURE.md).
- Stock boot.img measured: header v2, page 2048, ramdisk 0x55000000, tags/DTB 0x54000000.
- rootfs/test-initramfs: read-only diagnostic init (screen status, report, USB ACM shell + NCM
  network/telnet). scripts/linux/build-busybox.sh (busybox 1.36.1, static aarch64).
- CI: builds busybox + diagnostic initramfs and smoke-boots kernel + initramfs in QEMU virt.
- QEMU (emulated): init runs, modules load, report written, PID 1 stays alive.
- First image `x04g-diag-boot.img` built from the user's stock header; payloads verified.
- Fix: mkbootimg-from-stock.sh and verify_backup.py were committed without the executable bit.

## 2026-11-08 — facts from the user's unit (stock Android over ADB)

- Unit is already bootloader-unlocked (orange); stock kernel is 32-bit (`bootopt=64S3,32N2,32N2`).
- mkbootimg-from-stock.sh: force `bootopt=…,64N2`, load arm64 kernel at 0x40080000, default
  payload Image.gz-dtb, refuse ramdisk/DTB placement on firmware RAM.
- patches/kernel/0001: X04G DT declares 1 GiB, reserves persistent_ram (as ramoops) and the
  LK/framebuffer area 0x7f000000 +16 MiB. Built; DTB checked with fdtget. Not booted.
- configs: PSTORE / PSTORE_RAM / PSTORE_CONSOLE / PSTORE_PMSG.
- scripts/windows/backup-x04g-adb.ps1: read-only ADB backup with device-side SHA-256 check
  (syntax-checked with pwsh 7.4; binary capture tested with a fake adb).

## 2026-11-08 — first successful kernel build

- First green GitHub Actions run (#2, run id 42495456144); artifact uploaded.
- kernel-build.yml: concurrency group now includes the event, so a manual dispatch no longer cancels the push run.

- First kernel build `7.3.0-x04g` succeeded (cloud session, gcc 13.3.0). Built only, not booted.
- build-kernel.sh: fixed a silent exit (gzip SIGPIPE under pipefail) in the Image magic check;
  empty LOCALVERSION so the release has no `+`; stale module tarballs are removed.
- mkbootimg-from-stock.sh: stub for Ubuntu 24.04's missing `gki` module, keeps empty args
  (`--board ''`), preserves the MTK `bootopt=` token from the stock cmdline. Tested against a
  synthetic header-v2 image: payloads and offsets round-trip.

## 2026-11-08 — Milestone 1/2 bootstrap

- Repository structure, docs (hardware, boot chain, recovery, kernel, build, distro, status, issues).
- Pinned kernel: lscorcia/linux `x04g-7.3` @ `2fb2bc1fd01c` (mainline v7.3 + X04G patches).
- `configs/x04g.config`: device options from lscorcia's pmOS config; non-MediaTek platforms,
  PCI/ACPI/KVM/media etc. disabled to shorten builds.
- `scripts/linux/fetch-kernel.sh`, `build-kernel.sh` (fragment check + output verification + metadata),
  `mkbootimg-from-stock.sh` (clones the stock boot.img header).
- `scripts/windows/setup-mtkclient.ps1`, `backup-x04g.ps1` (read-only, `--noreconnect`),
  `scripts/verify_backup.py` (tested on a synthetic GPT image).
- GitHub Actions `kernel-build.yml` (ubuntu-24.04, ccache, artifacts).
