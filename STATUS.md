# STATUS

Updated: 2026-12-13

- **Last result:** Phase 1A artifacts ready. Full-config kernel artifact + initcall map
  (level 6 = 575 entries, level 7 = 97) and a minimal bring-up kernel artifact
  (`x04g.config` + `x04g-bringup.config`: OPTEE/TEE/DRM/MMC/audio/thermal off, USB gadget
  serial + pwrap/PMIC/clocks/pinctrl kept). The CI runs are red only because the emulated
  USB self-test cannot run in the minimal config (dummy_hcd disabled) - the kernel build
  and artifact upload succeeded.
- **Also found:** two identical stock `boot.img` backups (SHA-256 `CADD9BC1…`, matching the
  hash recorded in the docs) at
  `E:\X04G_clock_linux\X04G_LINUX\backups\adb-20261108-1730\partitions\boot.bin` and
  `E:\MIsmartclock_Rombuilder\dump\boot.bin`; the pmOS config gist and the two pmaports MRs
  (initramfs fixes, project moved to `gitlab.nura.eco/nura/pmaports`).
- **Next step:** connect the clock (ADB authorized) and run the early framebuffer test
  (`build\hw\x04g-E05-fbtest.img`), then the trace image. Nothing has been booted yet.
- **Hardware:** not touched this session. Nothing written to the clock.
